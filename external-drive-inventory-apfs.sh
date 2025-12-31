#!/bin/bash
# external-drive-inventory.sh
# Complete macOS external disk inventory with encryption, FileVault state,
# USB vendor/product, APFS/CoreStorage detection, CSV + JSON + debug files.
# Updated to scan both external drives AND internal removable media (SD cards)
#
# Encryption Detection Support:
# - APFS with FileVault (native macOS)
# - CoreStorage with FileVault (legacy macOS)
# - BitLocker on NTFS/FAT volumes (Windows)
# - VeraCrypt/TrueCrypt encrypted volumes
# - LUKS encrypted volumes (Linux)
# - Plain ExFAT/FAT32/NTFS/HFS+ (unencrypted)
#
# Performance Optimizations:
# - Cache diskutil info results to avoid redundant calls
# - Use arrays instead of string concatenation for better performance
# - Extract multiple fields in single awk pass
# - Use grep -q for boolean checks (faster than grep with output)
# - Replace bc with awk for calculations (faster)
# - Use printf instead of cat heredoc for JSON output
# - Early exit when no disks found
#
# Note: For full encryption detection on non-Apple filesystems (BitLocker,
# VeraCrypt, LUKS), this script may require sudo privileges to read raw disk data.

# Parse command-line arguments
VERBOSE=false
while getopts "vh" opt; do
    case $opt in
        v)
            VERBOSE=true
            ;;
        h)
            cat << EOF
Usage: $(basename "$0") [OPTIONS]

Options:
    -v          Verbose mode - print detailed encryption status to terminal
    -h          Show this help message

Examples:
    $(basename "$0")           # Run silently, output to files only
    $(basename "$0") -v        # Run with verbose output to terminal

EOF
            exit 0
            ;;
        *)
            echo "Invalid option: -$OPTARG" >&2
            echo "Use -h for help" >&2
            exit 1
            ;;
    esac
done

output_dir="/Users/Shared/DiskInventory"
mkdir -p "$output_dir"

timestamp=$(date +"%Y%m%d_%H%M%S")
start_time=$(date +"%Y-%m-%d %H:%M:%S")
csv_file="$output_dir/DiskInventory_$timestamp.csv"
json_file="$output_dir/DiskInventory_$timestamp.json"
log_file="$output_dir/DiskInventory_$timestamp.log"

debug_apfs="$output_dir/DiskUtilAPFS_$timestamp.txt"
debug_list="$output_dir/DiskUtilListExternal_$timestamp.txt"
debug_ioreg="$output_dir/IORegUSB_$timestamp.txt"

# Log start time
echo "Script started: $start_time" >> "$log_file"
echo >> "$log_file"

# Dump debug files
diskutil apfs list > "$debug_apfs" 2>/dev/null
diskutil list external > "$debug_list" 2>/dev/null
ioreg -p IOUSB -l > "$debug_ioreg" 2>/dev/null

echo "Wrote debug files:" >> "$log_file"
echo "$debug_apfs" >> "$log_file"
echo "$debug_list" >> "$log_file"
echo "$debug_ioreg" >> "$log_file"
echo >> "$log_file"

# CSV header
echo "Device Node,Volume Node,Volume Name,File System,Encrypted,FileVault State,Connection,Model,Serial Number,Size (GB),Removable,Bus Speed,SSD_or_HDD,USB_Vendor_Name" > "$csv_file"

# JSON start
echo "[" > "$json_file"
first_entry=true

# =====================================================================
# Helper: Parse FileVault encryption + state
# =====================================================================
get_encryption_info() {
    local vol="$1"
    local vinfo="$2"  # Accept pre-fetched volume info as optional parameter
    vol=$(basename "$vol")

    local dinfo
    # Use provided info if available, otherwise fetch it
    if [[ -n "$vinfo" ]]; then
        dinfo="$vinfo"
    else
        dinfo=$(diskutil info "$vol" 2>/dev/null || true)
    fi

    # 1. Primary: diskutil info (best source)
    local fv_line
    fv_line=$(awk -F: '/FileVault|Encrypted/ {print $2; exit}' <<< "$dinfo" | xargs)

    if [[ -n "$fv_line" ]]; then
        # Normalize strings
        if echo "$fv_line" | grep -qi "yes"; then
            echo "Yes|$fv_line"
            return
        elif echo "$fv_line" | grep -qi "no"; then
            echo "No|No"
            return
        fi
    fi

    # 2. APFS listing — look for FileVault: line in APFS volume block
    local apfs_block
    apfs_block=$(awk -v id="$vol" 'BEGIN{RS="\n\n"; IGNORECASE=1} index($0,id){print; exit}' < "$debug_apfs")

    if [[ -n "$apfs_block" ]]; then
        local apfs_fv
        apfs_fv=$(echo "$apfs_block" | awk -F: '/FileVault/ {print $2; exit}' | xargs)

        if [[ -n "$apfs_fv" ]]; then
            if echo "$apfs_fv" | grep -qi "yes"; then
                echo "Yes|$apfs_fv"
                return
            elif echo "$apfs_fv" | grep -qi "no"; then
                echo "No|No"
                return
            fi
        fi
    fi

    # 3. CoreStorage fallback
    local cs_list cs_block
    cs_list=$(diskutil cs list 2>/dev/null || true)
    if [[ -n "$cs_list" ]]; then
        cs_block=$(awk -v id="$vol" 'BEGIN{RS="\n\n"; IGNORECASE=1} index($0,id){print; exit}' <<<"$cs_list")
        local cs_fv
        cs_fv=$(echo "$cs_block" | grep -i "Encrypted" | awk -F: '{print $2}' | xargs)
        if [[ -n "$cs_fv" ]]; then
            echo "Yes|$cs_fv"
            return
        fi
    fi

    # 4. Enhanced detection for non-Apple filesystems (ExFAT, FAT, NTFS, etc.)
    # Extract filesystem type from cached info
    local fs_type
    fs_type=$(echo "$dinfo" | awk -F: '/Type \(Bundle\)/ {print $2}' | xargs | tr '[:upper:]' '[:lower:]')

    # Check for common non-Apple filesystems
    if [[ "$fs_type" =~ ^(exfat|msdos|fat|fat32|fat16|ntfs|hfs)$ ]]; then

        # Check for BitLocker (Windows encryption) on NTFS/FAT volumes
        if [[ "$fs_type" =~ ^(ntfs|msdos|fat|fat32|fat16|exfat)$ ]]; then
            # BitLocker detection: Check volume name for BitLocker indicators
            local vol_name_check
            vol_name_check=$(echo "$dinfo" | grep "Volume Name:" | awk -F: '{print $2}' | xargs)

            # BitLocker volumes often have specific characteristics:
            # - May appear as unmounted or with "BitLocker" in name
            # - May show as locked/inaccessible
            if echo "$vol_name_check" | grep -qi "bitlocker"; then
                echo "Yes|BitLocker (Locked)"
                return
            fi

            # Check if volume is locked/inaccessible (possible BitLocker)
            local mount_status
            mount_status=$(echo "$dinfo" | grep "Mounted:" | awk -F: '{print $2}' | xargs)
            local volume_used
            volume_used=$(echo "$dinfo" | grep "Volume Used Space:" | awk -F: '{print $2}' | xargs)

            # If NTFS volume is not mounted and shows no readable filesystem info, might be BitLocker
            if [[ "$fs_type" == "ntfs" ]] && [[ "$mount_status" =~ ^No ]] && [[ -z "$volume_used" ]]; then
                # Try to detect BitLocker signature by checking for encryption metadata
                local dev_node
                dev_node=$(echo "$dinfo" | grep "Device Node:" | awk '{print $3}')
                if [[ -n "$dev_node" ]]; then
                    # Check for BitLocker signature (FVE-FS-) in first 512 bytes
                    local bitlocker_sig
                    bitlocker_sig=$(sudo dd if="$dev_node" bs=512 count=1 2>/dev/null | strings | grep -c "FVE-FS-" || echo "0")
                    if [[ "$bitlocker_sig" -gt 0 ]]; then
                        echo "Yes|BitLocker (Locked)"
                        return
                    fi
                fi
            fi
        fi

        # Check for VeraCrypt/TrueCrypt volumes
        # These may appear as unformatted or with specific signatures
        local dev_node
        dev_node=$(echo "$dinfo" | grep "Device Node:" | awk '{print $3}')
        if [[ -n "$dev_node" ]]; then
            # VeraCrypt detection: Look for VeraCrypt header signature
            # VeraCrypt uses "VERA" signature at specific offsets
            local veracrypt_sig
            veracrypt_sig=$(sudo dd if="$dev_node" bs=512 count=1 2>/dev/null | strings | grep -c "VERA\|TRUE" || echo "0")
            if [[ "$veracrypt_sig" -gt 0 ]]; then
                echo "Yes|VeraCrypt/TrueCrypt"
                return
            fi
        fi

        # Check for LUKS (Linux encryption)
        if [[ -n "$dev_node" ]]; then
            local luks_sig
            luks_sig=$(sudo dd if="$dev_node" bs=512 count=1 2>/dev/null | strings | grep -c "LUKS" || echo "0")
            if [[ "$luks_sig" -gt 0 ]]; then
                echo "Yes|LUKS (Linux)"
                return
            fi
        fi

        # For plain HFS+ (non-CoreStorage), it's unencrypted
        if [[ "$fs_type" == "hfs" ]]; then
            echo "No|HFS+ (No FileVault)"
            return
        fi

        # For FAT/ExFAT/NTFS with no encryption detected, mark as unencrypted
        echo "No|$fs_type (No encryption detected)"
        return
    fi

    echo "Unknown|Unknown"
}

# =====================================================================
# Helper: USB Vendor, Serial Number, and bus speed
# =====================================================================
get_usb_vendor_serial_bus() {
    local serial="$1"
    local model="$2"

    USB_VENDOR="Unknown"
    USB_SERIAL="Unknown"
    BUS_SPEED="Unknown"

    # Use a line-oriented approach: look for kUSBProductString matching model,
    # then extract vendor/serial/speed from nearby lines (within +/- 20 lines)
    if [[ -n "$model" ]]; then
        local match_line
        match_line=$(grep -n "kUSBProductString.*$model" "$debug_ioreg" | head -1 | cut -d: -f1)

        if [[ -n "$match_line" ]]; then
            # Extract lines around the match (20 lines before and after)
            local start=$((match_line - 20))
            local end=$((match_line + 20))
            [[ $start -lt 1 ]] && start=1

            local context
            context=$(sed -n "${start},${end}p" "$debug_ioreg")

            USB_VENDOR=$(echo "$context" | awk -F'"' '/"USB Vendor Name"/{print $4; exit}')
            USB_SERIAL=$(echo "$context" | awk -F'"' '/"USB Serial Number"/{print $4; exit}')
            BUS_SPEED=$(echo "$context" | awk -F'= ' '/Device Speed/{print $2; exit}' | xargs)
        fi
    fi

    [[ -z "$USB_VENDOR" ]] && USB_VENDOR="Unknown"
    [[ -z "$USB_SERIAL" ]] && USB_SERIAL="Unknown"
    [[ -z "$BUS_SPEED" ]] && BUS_SPEED="Unknown"
}

# =====================================================================
# USB Speed Translation
# =====================================================================
translate_usb_speed() {
    local speed="$1"
    case "$speed" in
        0) echo "1.5 Mbps (Low Speed)" ;;
        1) echo "12 Mbps (Full Speed)" ;;
        2) echo "480 Mbps (High Speed)" ;;
        3) echo "5 Gbps (SuperSpeed)" ;;
        4) echo "10 Gbps (SuperSpeed+)" ;;
        5) echo "20 Gbps (SuperSpeed+ Gen 2x2)" ;;
        *) echo "$speed" ;;
    esac
}

# =====================================================================
# SSD vs HDD
# =====================================================================
get_ssd_or_hdd() {
    local info="$1"  # Changed to accept pre-fetched info

    if grep -qi "Solid State" <<< "$info"; then
        echo "SSD"
    elif grep -qi "Rotation Rate" <<< "$info"; then
        echo "HDD"
    else
        echo "Unknown"
    fi
}

# =====================================================================
# Main processing
# =====================================================================

# Get external physical drives
ExternalDisks=$(diskutil list external physical | grep "/dev/disk" | awk '{print $1}')

# Get internal physical drives (for SD card slots)
InternalDisks=$(diskutil list internal physical | grep "/dev/disk" | awk '{print $1}')

# Filter internal disks to only include removable media (SD cards, etc.)
# Exclude the main system disk by checking if it's the boot disk
declare -a RemovableInternalDisksArray=()
if [[ -n "$InternalDisks" ]]; then
    while IFS= read -r disk; do
        [[ -z "$disk" ]] && continue

        # Check if this is removable media (not the system disk)
        diskInfo=$(diskutil info "$disk" 2>/dev/null)

        # Use grep -q for better performance (doesn't need to output)
        if grep -q "Removable Media:[[:space:]]*Removable" <<< "$diskInfo" || \
           grep -q "SD Card" <<< "$diskInfo"; then
            RemovableInternalDisksArray+=("$disk")
        fi
    done <<< "$InternalDisks"
fi

# Convert array to newline-separated string
RemovableInternalDisks=""
if [[ ${#RemovableInternalDisksArray[@]} -gt 0 ]]; then
    printf -v RemovableInternalDisks "%s\n" "${RemovableInternalDisksArray[@]}"
    RemovableInternalDisks="${RemovableInternalDisks%$'\n'}"  # Remove trailing newline
fi

# Combine external and removable internal disks
if [[ -n "$ExternalDisks" ]] && [[ -n "$RemovableInternalDisks" ]]; then
    AllRemovableDisks="$ExternalDisks"$'\n'"$RemovableInternalDisks"
elif [[ -n "$ExternalDisks" ]]; then
    AllRemovableDisks="$ExternalDisks"
elif [[ -n "$RemovableInternalDisks" ]]; then
    AllRemovableDisks="$RemovableInternalDisks"
else
    AllRemovableDisks=""
fi

# Convert to array format for efficient iteration
declare -a disks_array=()
if [[ -n "$AllRemovableDisks" ]]; then
    while IFS= read -r disk; do
        [[ -n "$disk" ]] && disks_array+=("$(basename "$disk")")
    done <<< "$AllRemovableDisks"
fi

# Log what we're scanning
{
    echo "Scanning for removable disks (external and internal SD cards)"
    [[ -n "$ExternalDisks" ]] && echo "External drives found: $(wc -l <<< "$ExternalDisks" | xargs)"
    [[ -n "$RemovableInternalDisks" ]] && echo "Internal removable drives found (SD cards): $(wc -l <<< "$RemovableInternalDisks" | xargs)"
    echo
} >> "$log_file"

# Early exit if no disks found
if [[ ${#disks_array[@]} -eq 0 ]]; then
    echo "No removable disks found" >> "$log_file"
    echo "]" >> "$json_file"
    if [[ "$VERBOSE" == true ]]; then
        echo "No removable disks found"
    else
        echo "No APFS volumes found"
    fi
    exit 0
fi

# Verbose mode: Print header
if [[ "$VERBOSE" == true ]]; then
    echo "========================================"
    echo "Disk Encryption Status Report"
    echo "========================================"
    echo
fi

# Arrays to track volumes for verbose output
declare -a ENCRYPTED_VOLUMES=()
declare -a UNENCRYPTED_VOLUMES=()

for disk in "${disks_array[@]}"; do
    # Cache diskutil info to avoid multiple calls
    base_info=$(diskutil info "$disk" 2>/dev/null)
    [[ -z "$base_info" ]] && continue

    # Extract all fields in one pass with awk for better performance
    read -r model serial removable connection <<< "$(echo "$base_info" | awk -F: '
        /Device \/ Media Name/ {model = $2}
        /Serial Number/ {serial = $2}
        /Removable Media/ {removable = $2}
        /Protocol/ {connection = $2}
        END {
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", model)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", serial)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", removable)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", connection)
            print model, serial, removable, connection
        }')"

    [[ -z "$serial" ]] && serial="Unknown"
    [[ -z "$removable" ]] && removable="Unknown"
    [[ -z "$connection" ]] && connection="Unknown"

    # USB detection
    USB_VENDOR="N/A"
    USB_SERIAL="Unknown"
    BUS_SPEED="Unknown"

    if grep -qi "USB" <<< "$connection"; then
        get_usb_vendor_serial_bus "$serial" "$model"
        # Use USB serial if diskutil serial is Unknown
        if [[ "$serial" == "Unknown" && "$USB_SERIAL" != "Unknown" ]]; then
            serial="$USB_SERIAL"
        fi
    fi

    # Pass cached info instead of disk name to avoid redundant call
    ssd_hdd=$(get_ssd_or_hdd "$base_info")

    # Find volumes - includes partitions on this disk and APFS volumes in containers
    volumes=""

    # Get direct partitions/volumes on this disk
    direct_vols=$(diskutil list "$disk" | awk '/^[[:space:]]+[0-9]:/ {print $NF}' | xargs -n1)
    volumes="$direct_vols"

    # Check if any partition is an APFS Container and find its volumes
    for part in $direct_vols; do
        # Check if this partition is a Physical Store for an APFS container
        # Use the "+-- Container" line as record separator
        container_ref=$(awk -v store="$part" '
            BEGIN { RS="\\+-- Container"; FS="\n" }
            NR > 1 {
                container = ""
                # First line of record has the container name (e.g., " disk9 UUID...")
                if ($1 ~ /disk[0-9]+/) {
                    # Extract first token that matches disk pattern
                    match($1, /disk[0-9]+/)
                    container = substr($1, RSTART, RLENGTH)
                }
                # Check if this container block has our physical store
                for (i=1; i<=NF; i++) {
                    if ($i ~ /APFS Physical Store Disk:/) {
                        split($i, store_parts, ":")
                        gsub(/^[ \t]+|[ \t]+$/, "", store_parts[2])
                        if (store_parts[2] == store) {
                            print container
                            exit
                        }
                    }
                }
            }
        ' "$debug_apfs")

        if [[ -n "$container_ref" ]]; then
            # Get all APFS volumes in this container
            apfs_vols=$(awk -v container="$container_ref" '
                BEGIN { RS="\\+-- Container"; FS="\n" }
                NR > 1 {
                    # Check if this is the container we want
                    if ($1 ~ container) {
                        # Extract all volume disks from this container block
                        for (i=1; i<=NF; i++) {
                            if ($i ~ /APFS Volume Disk.*:/) {
                                split($i, a, ":")
                                split(a[2], b, " ")
                                gsub(/^[ \t]+|[ \t]+$/, "", b[1])
                                print b[1]
                            }
                        }
                        exit
                    }
                }
            ' "$debug_apfs")
            volumes="$volumes $apfs_vols"
        fi
    done

    for vol in $volumes; do
        # Cache volume info to avoid redundant calls
        vinfo=$(diskutil info "$vol" 2>/dev/null)
        [[ -z "$vinfo" ]] && continue

        # Extract volume name, filesystem, and partition type
        read -r vol_name fs partition_type <<< "$(echo "$vinfo" | awk -F: '
            /Volume Name/ {volname = $2}
            /Type \(Bundle\)/ {fstype = $2}
            /Partition Type/ {parttype = $2}
            END {
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", volname)
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", fstype)
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", parttype)
                print volname, fstype, parttype
            }')"

        # Extract size bytes separately (BSD awk compatible)
        size_bytes=$(echo "$vinfo" | awk -F: '/Total Size/ {print $2; exit}' | sed -n 's/.*(\([0-9]*\) Bytes.*/\1/p')
        if [[ -z "$size_bytes" ]]; then
            size_bytes=$(echo "$vinfo" | awk -F: '/Disk Size/ {print $2; exit}' | sed -n 's/.*(\([0-9]*\) Bytes.*/\1/p')
        fi

        [[ -z "$fs" ]] && fs="Unknown"

        # Skip EFI partitions using multiple criteria for robustness
        # Check: partition type, filesystem, AND size (EFI partitions are typically < 500MB)
        if [[ "$partition_type" == "EFI" ]] || \
           [[ "$fs" =~ ^(msdos|fat32|fat16|fat)$ ]] && [[ -n "$size_bytes" ]] && [[ "$size_bytes" -lt 524288000 ]]; then
            # Additional check: EFI partitions are usually named "EFI" or "ESP" AND are small
            if [[ "$vol_name" =~ ^(EFI|ESP)$ ]] || [[ "$partition_type" == "EFI" ]]; then
                continue  # Skip this volume
            fi
        fi

        # Calculate size in GB
        if [[ -n "$size_bytes" && "$size_bytes" -gt 0 ]]; then
            size_gb=$(awk "BEGIN {printf \"%.2f\", $size_bytes/1024/1024/1024}")
        else
            size_gb="Unknown"
        fi

        # Encryption - pass cached vinfo to avoid redundant diskutil call
        enc_info=$(get_encryption_info "$vol" "$vinfo")
        encrypted=$(cut -d"|" -f1 <<< "$enc_info")
        fv_state=$(cut -d"|" -f2 <<< "$enc_info")

        # Track for verbose output
        if [[ "$VERBOSE" == true ]]; then
            if [[ "$encrypted" == "Yes" ]]; then
                ENCRYPTED_VOLUMES+=("$vol|$vol_name|$fs|$fv_state")
            else
                # Get mount status for unencrypted volumes
                mount_status=$(echo "$vinfo" | grep "Mounted:" | sed 's/.*Mounted:[[:space:]]*//')
                read_only_status=$(echo "$vinfo" | grep "Volume Read-Only:" | sed 's/.*Volume Read-Only:[[:space:]]*//')

                # Determine mount state
                if [[ "$mount_status" =~ ^No ]]; then
                    mount_state="Not Mounted"
                elif [[ "$read_only_status" =~ ^Yes ]]; then
                    mount_state="Read-Only"
                else
                    mount_state="Read-Write"
                fi

                UNENCRYPTED_VOLUMES+=("$vol|$vol_name|$fs|$encrypted|$mount_state")
            fi
        fi

        # Translate USB speed
        if [[ "$BUS_SPEED" != "Unknown" && "$BUS_SPEED" != "N/A" ]]; then
            BUS_SPEED_TRANSLATED=$(translate_usb_speed "$BUS_SPEED")
        else
            BUS_SPEED_TRANSLATED="$BUS_SPEED"
        fi

        # CSV
        echo "\"$disk\",\"$vol\",\"$vol_name\",\"$fs\",\"$encrypted\",\"$fv_state\",\"$connection\",\"$model\",\"$serial\",\"$size_gb\",\"$removable\",\"$BUS_SPEED_TRANSLATED\",\"$ssd_hdd\",\"$USB_VENDOR\"" >> "$csv_file"

        # JSON - use printf for better performance
        if [ "$first_entry" = false ]; then
            printf ",\n" >> "$json_file"
        fi
        first_entry=false

        printf '{\n  "disk": "%s",\n  "volume": "%s",\n  "volume_name": "%s",\n  "filesystem": "%s",\n  "encrypted": "%s",\n  "filevault_state": "%s",\n  "connection": "%s",\n  "model": "%s",\n  "serial": "%s",\n  "size_gb": "%s",\n  "removable": "%s",\n  "bus_speed": "%s",\n  "ssd_or_hdd": "%s",\n  "usb_vendor_name": "%s"\n}' \
            "$disk" "$vol" "$vol_name" "$fs" "$encrypted" "$fv_state" "$connection" "$model" "$serial" "$size_gb" "$removable" "$BUS_SPEED_TRANSLATED" "$ssd_hdd" "$USB_VENDOR" >> "$json_file"

    done
done

echo "]" >> "$json_file"

# Verbose mode: Print detailed encryption status
if [[ "$VERBOSE" == true ]]; then
    echo
    echo "========================================"
    echo "ENCRYPTED Volumes (${#ENCRYPTED_VOLUMES[@]})"
    echo "========================================"
    if [[ ${#ENCRYPTED_VOLUMES[@]} -eq 0 ]]; then
        echo "  (none)"
    else
        for entry in "${ENCRYPTED_VOLUMES[@]}"; do
            IFS='|' read -r vol_id vol_name fs_type fv_status <<< "$entry"
            printf "  ✓ %-12s %-20s [%s] %s\n" "$vol_id" "\"$vol_name\"" "$fs_type" "$fv_status"
        done
    fi
    echo

    echo "========================================"
    echo "UNENCRYPTED Volumes (${#UNENCRYPTED_VOLUMES[@]})"
    echo "========================================"
    if [[ ${#UNENCRYPTED_VOLUMES[@]} -eq 0 ]]; then
        echo "  (none)"
    else
        for entry in "${UNENCRYPTED_VOLUMES[@]}"; do
            IFS='|' read -r vol_id vol_name fs_type enc_status mount_state <<< "$entry"
            printf "  ✗ %-12s %-20s [%-8s] %-12s %s\n" "$vol_id" "\"$vol_name\"" "$fs_type" "$enc_status" "($mount_state)"
        done
    fi
    echo
fi

# Analyze APFS volume encryption status
encrypted_count=0
unencrypted_count=0
total_apfs_count=0

while IFS=',' read -r device_node volume_node volume_name filesystem encrypted rest; do
    # Skip header and non-APFS volumes
    if [[ "$filesystem" == "\"apfs\"" ]]; then
        total_apfs_count=$((total_apfs_count + 1))
        if [[ "$encrypted" == "\"Yes\"" ]]; then
            encrypted_count=$((encrypted_count + 1))
        else
            unencrypted_count=$((unencrypted_count + 1))
        fi
    fi
done < <(tail -n +2 "$csv_file")

# Determine encryption status message
if [[ $total_apfs_count -eq 0 ]]; then
    encryption_status="No APFS volumes found"
elif [[ $encrypted_count -eq $total_apfs_count ]]; then
    encryption_status="Yes"
elif [[ $unencrypted_count -eq $total_apfs_count ]]; then
    encryption_status="No"
else
    encryption_status="Yes and No"
fi

# Write to log file
echo >> "$log_file"
echo "CSV saved:  $csv_file" >> "$log_file"
echo "JSON saved: $json_file" >> "$log_file"
echo "Log saved:  $log_file" >> "$log_file"
echo >> "$log_file"
echo "APFS Volumes Encryption Status: $encryption_status" >> "$log_file"

# Log completion time
end_time=$(date +"%Y-%m-%d %H:%M:%S")
echo >> "$log_file"
echo "Script completed: $end_time" >> "$log_file"

# Verbose mode: Print summary
if [[ "$VERBOSE" == true ]]; then
    echo "========================================"
    echo "Summary"
    echo "========================================"
    echo "Total volumes scanned: $((${#ENCRYPTED_VOLUMES[@]} + ${#UNENCRYPTED_VOLUMES[@]}))"
    echo "Encrypted volumes: ${#ENCRYPTED_VOLUMES[@]}"
    echo "Unencrypted volumes: ${#UNENCRYPTED_VOLUMES[@]}"
    echo
    echo "APFS Encryption Status: $encryption_status"
    echo
    echo "Output files saved to: $output_dir"
    echo "  - CSV:  $(basename "$csv_file")"
    echo "  - JSON: $(basename "$json_file")"
    echo "  - Log:  $(basename "$log_file")"
    echo "========================================"
else
    # Only show encryption status on screen (quiet mode)
    echo "$encryption_status"
fi