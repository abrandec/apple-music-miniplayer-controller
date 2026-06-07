#!/usr/bin/env bash
set -e

# ==============================================================================
# BUILD SCRIPT: Compiles AppleScript → .scpt → base64 → embedded in shell script
# ==============================================================================

MUSIC_URL="music.apple.com/us/album/un-verano-sin-ti/1622045624"
START_TIMESTAMP=""
RAM_DISK_PATH="/Volumes/RAMDisk"

# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APPLESCRIPT_SRC="$SCRIPT_DIR/generate_music_launcher.applescript"
OUTPUT_SCRIPT="$SCRIPT_DIR/music_launcher.sh"

if [ ! -f "$APPLESCRIPT_SRC" ]; then
    echo "ERROR: AppleScript source not found at $APPLESCRIPT_SRC"
    exit 1
fi

CLEAN_MUSIC_URL="${MUSIC_URL#https://}"
CLEAN_MUSIC_URL="${CLEAN_MUSIC_URL#http://}"

ensure_ramdisk() {
    local incoming_bytes=$1
    local required_free_bytes=$((incoming_bytes * 2))
    local min_create_bytes=16777216 
    local create_bytes=$((incoming_bytes * 2))
    if [ "$create_bytes" -lt "$min_create_bytes" ]; then
        create_bytes=$min_create_bytes
    fi

    if [ ! -d "$RAM_DISK_PATH" ]; then
        echo "▶ RAM Disk not found. Creating ($((create_bytes / 1024))KB)..."
        local sectors=$((create_bytes / 512))
        local disk_dev=$(hdiutil attach -nomount ram://$sectors | head -n 1 | xargs)
        diskutil erasevolume HFS+ RAMDisk "$disk_dev" > /dev/null 2>&1
        echo "AUTO" > "$RAM_DISK_PATH/.ramdisk_size"
    else
        local available_bytes=$(df -k "$RAM_DISK_PATH" | awk 'NR==2 {print $4 * 1024}')
        if [ "$available_bytes" -lt "$required_free_bytes" ]; then
            echo "▶ RAM Disk too small. Resizing to accommodate + ($((required_free_bytes / 1024))KB needed)..."
            local used_bytes=$(df -k "$RAM_DISK_PATH" | awk 'NR==2 {print $3 * 1024}')
            local new_total_bytes=$((used_bytes + required_free_bytes))
            if [ "$new_total_bytes" -lt "$min_create_bytes" ]; then new_total_bytes=$min_create_bytes; fi
            
            local new_sectors=$((new_total_bytes / 512))
            local backup_dir=$(mktemp -d /tmp/ramdisk_backup_XXXXXX)
            cp -Rp "$RAM_DISK_PATH/"* "$backup_dir/" 2>/dev/null || true
            diskutil eject "$RAM_DISK_PATH" > /dev/null 2>&1
            
            disk_dev=$(hdiutil attach -nomount ram://$new_sectors | head -n 1 | xargs)
            diskutil erasevolume HFS+ RAMDisk "$disk_dev" > /dev/null 2>&1
            
            cp -Rp "$backup_dir/"* "$RAM_DISK_PATH/" 2>/dev/null || true
            rm -rf "$backup_dir"
            echo "AUTO" > "$RAM_DISK_PATH/.ramdisk_size"
            echo "✅ RAM Disk resized."
        fi
    fi
}

INCOMING_SIZE=$(wc -c < "$APPLESCRIPT_SRC" | tr -d ' ')
ensure_ramdisk "$INCOMING_SIZE"

echo "▶ Compiling AppleScript to RAM Disk..."
COMPILED_SCPT="$RAM_DISK_PATH/temp_build.scpt"
osacompile -o "$COMPILED_SCPT" "$APPLESCRIPT_SRC"

echo "▶ Base64 encoding compiled script..."
COMPILED_B64=$(base64 -i "$COMPILED_SCPT")
rm -f "$COMPILED_SCPT"

echo "▶ Generating $OUTPUT_SCRIPT ..."

# ------------------------------------------------------------------------------
# BUILD-TIME OPTIMIZATION: Parse title once during build rather than every runtime
# ------------------------------------------------------------------------------
echo "▶ Parsing Apple Music URL to get exact title..."
PARSED_TITLE=$(curl -s -A "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)" --max-time 10 "https://${CLEAN_MUSIC_URL}" | \
  rg -o -r '$1' '<h1[^>]*data-testid="non-editable-product-title"[^>]*>(.*?)</h1>' | \
  head -n 1 | \
  sed 's/<[^>]*>//g; s/^[[:space:]]*//; s/[[:space:]]*$//')

if [ -z "$PARSED_TITLE" ]; then
    echo "ERROR: Could not parse title from webpage. Exiting."
    exit 1
fi
echo "▶ Parsed Title: $PARSED_TITLE"

cat > "$OUTPUT_SCRIPT" << HEADER_EOF
#!/usr/bin/env bash
# ==============================================================================
# MUSIC.APP STEALTH LAUNCHER (Auto-Generated)
# ==============================================================================
MUSIC_URL="musics://${CLEAN_MUSIC_URL}"
START_TIMESTAMP="${START_TIMESTAMP}"
PARSED_TITLE="${PARSED_TITLE}"
# ==============================================================================
HEADER_EOF

cat >> "$OUTPUT_SCRIPT" << B64_EOF
# [EMBEDDED COMPILED APPLESCRIPT — DO NOT EDIT]
EMBEDDED_APPLESCRIPT_B64="$COMPILED_B64"
B64_EOF

cat >> "$OUTPUT_SCRIPT" << 'RUNTIME_EOF'

# 3. Wait for Apple Music URL title to be parsed (Handled above)

# 4. RAM Disk Manager for Runtime
RAM_DISK_PATH="/Volumes/RAMDisk"

ensure_ramdisk() {
    if [ ! -d "$RAM_DISK_PATH" ]; then
        echo "▶ RAM Disk not found. Creating..."
        # Create a standard 16MB ram disk (32768 sectors) which is way more than enough for a tiny script
        local disk_dev=$(hdiutil attach -nomount ram://32768 | head -n 1 | xargs)
        diskutil erasevolume HFS+ RAMDisk "$disk_dev" > /dev/null 2>&1
    fi
}

ensure_ramdisk

# 5. Bash-Level Cache Tracking (Ultra-Fast)
CACHE_FILE="/tmp/.music_launcher_cache"
USE_CACHE="false"
if [ -f "$CACHE_FILE" ]; then
    if [ "$(cat "$CACHE_FILE")" = "$PARSED_TITLE" ]; then
        USE_CACHE="true"
    fi
fi
echo "$PARSED_TITLE" > "$CACHE_FILE"

FORCE_RESET="false"
for arg in "$@"; do
    if [ "$arg" = "--reset" ]; then
        FORCE_RESET="true"
    fi
done

# 6. Execute the embedded compiled AppleScript from the RAM Disk
TMP_SCPT=$(mktemp "$RAM_DISK_PATH/music_XXXXXX.scpt")
trap 'rm -f "$TMP_SCPT"' EXIT

printf '%s' "$EMBEDDED_APPLESCRIPT_B64" | base64 -d > "$TMP_SCPT"

# AppleScript handles setting Repeat All, forcing MiniPlayer, closing the main window, and seeking.
osascript "$TMP_SCPT" "$PARSED_TITLE" "$START_TIMESTAMP" "$USE_CACHE" "$FORCE_RESET"
RUNTIME_EOF

chmod +x "$OUTPUT_SCRIPT"
echo "✅ SUCCESS: Built $OUTPUT_SCRIPT"