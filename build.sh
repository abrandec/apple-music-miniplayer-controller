#!/bin/bash
set -e

# ==============================================================================
# BUILD SCRIPT: Compiles AppleScript → .scpt → base64 → embedded in shell script
# ==============================================================================

MUSIC_URL="music.apple.com/us/album/un-verano-sin-ti/1622045624"
START_TIMESTAMP=""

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

# 3. Base64 Encode Raw AppleScript Source
# By encoding the raw text rather than a compiled binary, we can pipe it directly into
# the osascript interpreter at runtime without ANY disk I/O or temporary files!
echo "▶ Base64 encoding AppleScript text..."
EMBEDDED_APPLESCRIPT_B64=$(base64 -i "$APPLESCRIPT_SRC")

# 4. Parse Title
echo "▶ Parsing Apple Music URL to get exact title..."
PARSED_TITLE=$(curl -s -A "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)" --max-time 10 "https://${CLEAN_MUSIC_URL}" | \
  rg -o -r '$1' '<h1[^>]*data-testid="non-editable-product-title"[^>]*>(.*?)</h1>' | \
  head -n 1 | \
  sed 's/<[^>]*>//g; s/^[[:space:]]*//; s/[[:space:]]*$//')

if [ -z "$PARSED_TITLE" ]; then
    echo "❌ ERROR: Could not parse title from URL. Please check the URL."
    exit 1
fi
echo "▶ Parsed Title: $PARSED_TITLE"

# 5. Generate the runtime script
OUTPUT_SCRIPT="music_launcher.sh"
echo "▶ Generating $(pwd)/$OUTPUT_SCRIPT ..."

cat << RUNTIME_EOF > "$OUTPUT_SCRIPT"
#!/bin/bash
# ==============================================================================
# MUSIC.APP STEALTH LAUNCHER (Auto-Generated)
# ==============================================================================
MUSIC_URL="$MUSIC_URL"
START_TIMESTAMP="$START_TIMESTAMP"
PARSED_TITLE="$PARSED_TITLE"
# ==============================================================================

# [EMBEDDED APPLESCRIPT TEXT — DO NOT EDIT]
EMBEDDED_APPLESCRIPT_B64="$EMBEDDED_APPLESCRIPT_B64"

FORCE_RESET="false"
for arg in "\$@"; do
    if [ "\$arg" = "--reset" ]; then
        FORCE_RESET="true"
    fi
done

# Execute the raw AppleScript strictly in RAM via STDIN pipe
printf '%s' "\$EMBEDDED_APPLESCRIPT_B64" | base64 -d | osascript - "\$PARSED_TITLE" "\$START_TIMESTAMP" "\$FORCE_RESET"
RUNTIME_EOF

chmod +x "$OUTPUT_SCRIPT"
echo "✅ SUCCESS: Built $OUTPUT_SCRIPT"