#!/bin/bash
set -e

# ==============================================================================
# PERSISTENT RAM DISK MANAGER
# ==============================================================================

RAM_SIZE="5G"
RAM_NAME="RAMDisk"
RAM_MOUNT_PATH="/Volumes/$RAM_NAME"

# ==============================================================================

calculate_sectors() {
    local size_str="$1"
    local num="${size_str//[KkMmGg]/}"
    local unit="${size_str##[0-9]}"
    local bytes=0

    case "$unit" in
        K|k) bytes=$((num * 1024)) ;;
        M|m) bytes=$((num * 1024 * 1024)) ;;
        G|g) bytes=$((num * 1024 * 1024 * 1024)) ;;
        *) echo "ERROR: Invalid size format '$size_str'. Use K, M, or G (e.g., 5G, 512M)."; exit 1 ;;
    esac

    echo $((bytes / 512))
}

create() {
    local size_str="${1:-$RAM_SIZE}"

    if [ -d "$RAM_MOUNT_PATH" ]; then
        local saved_size=$(cat "$RAM_MOUNT_PATH/.ramdisk_size" 2>/dev/null)
        
        if [ "$saved_size" == "$size_str" ]; then
            echo "✅ RAM Disk already mounted at $RAM_MOUNT_PATH with correct size ($size_str)."
            exit 0
        fi
        
        echo "⚠️ RAM Disk exists but size differs (Current: $saved_size, Target: $size_str). Resizing..."
        resize "$size_str"
        return $?
    fi

    echo "▶ Creating ${size_str} RAM Disk..."
    local target_sectors=$(calculate_sectors "$size_str")
    
    # FIX: Trim whitespace/newlines from hdiutil output so diskutil doesn't choke
    DISK_DEV=$(hdiutil attach -nomount ram://$target_sectors | head -n 1 | xargs)
    
    # FIX: Intentionally NOT suppressing diskutil output so you can see any macOS mount errors
    if ! diskutil erasevolume HFS+ "$RAM_NAME" "$DISK_DEV"; then
        echo "❌ ERROR: Failed to format and mount RAM disk at $DISK_DEV"
        exit 1
    fi
    
    # Verify mount actually happened
    if [ ! -d "$RAM_MOUNT_PATH" ]; then
        echo "❌ ERROR: Formatting succeeded, but mount point $RAM_MOUNT_PATH not found."
        exit 1
    fi

    echo "$size_str" > "$RAM_MOUNT_PATH/.ramdisk_size"
    echo "✅ SUCCESS: ${size_str} RAM Disk created at $RAM_MOUNT_PATH"
}

resize() {
    local size_str="$1"
    if [ -z "$size_str" ]; then
        echo "ERROR: Provide a new size (e.g., ./ramdisk.sh resize 10G)"
        exit 1
    fi

    if [ ! -d "$RAM_MOUNT_PATH" ]; then
        echo "⚠️ RAM Disk not found. Creating instead..."
        create "$size_str"
        return $?
    fi

    local saved_size=$(cat "$RAM_MOUNT_PATH/.ramdisk_size" 2>/dev/null)
    if [ "$saved_size" == "$size_str" ]; then
        echo "✅ RAM Disk is already the requested size ($size_str)."
        exit 0
    fi

    local target_sectors=$(calculate_sectors "$size_str")
    local target_bytes=$((target_sectors * 512))
    local used_bytes=$(df -k "$RAM_MOUNT_PATH" | awk 'NR==2 {print $3 * 1024}')

    if [ "$target_bytes" -lt "$used_bytes" ]; then
        echo "❌ ERROR: Cannot resize to $size_str. Current data is $((used_bytes / 1024))KB, which exceeds the new size."
        exit 1
    fi

    echo "▶ Resizing RAM Disk to $size_str (Live Transplant)..."

    local backup_dir=$(mktemp -d /tmp/ramdisk_backup_XXXXXX)
    cp -Rp "$RAM_MOUNT_PATH/"* "$backup_dir/" 2>/dev/null || true
    
    diskutil eject "$RAM_MOUNT_PATH" > /dev/null 2>&1
    
    DISK_DEV=$(hdiutil attach -nomount ram://$target_sectors | head -n 1 | xargs)
    diskutil erasevolume HFS+ "$RAM_NAME" "$DISK_DEV" > /dev/null 2>&1
    
    cp -Rp "$backup_dir/"* "$RAM_MOUNT_PATH/" 2>/dev/null || true
    rm -rf "$backup_dir"
    
    echo "$size_str" > "$RAM_MOUNT_PATH/.ramdisk_size"
    echo "✅ SUCCESS: RAM Disk resized to $size_str and files restored."
}

destroy() {
    if [ ! -d "$RAM_MOUNT_PATH" ]; then
        echo "⚠️ RAM Disk not found at $RAM_MOUNT_PATH"
        exit 0
    fi
    echo "▶ Ejecting RAM Disk at $RAM_MOUNT_PATH..."
    diskutil eject "$RAM_MOUNT_PATH" > /dev/null 2>&1
    echo "✅ SUCCESS: RAM Disk destroyed and memory freed."
}

status() {
    if [ ! -d "$RAM_MOUNT_PATH" ]; then
        echo "⚠️ RAM Disk is NOT mounted."
        exit 1
    fi
    echo "✅ RAM Disk is mounted at $RAM_MOUNT_PATH"
    df -h "$RAM_MOUNT_PATH"
}

help() {
    echo "Usage: $0 {create [size]|resize [size]|destroy|status}"
    echo "Size format: K, M, G (e.g., 5G, 512M). Default create size: $RAM_SIZE"
}

case "$1" in
    create)  create "$2"  ;;
    resize)  resize "$2"  ;;
    destroy) destroy ;;
    status)  status  ;;
    *)       help    ;;
esac