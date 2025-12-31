# External Drive & Removable Media Inventory Script - Usage Guide

## Overview

The `external-drive-inventory-apfs.sh` script performs a comprehensive inventory of all external disks and internal removable media (such as SD cards) connected to a macOS system. It collects detailed information about drives, volumes, encryption status, and USB connection details, outputting the results in multiple formats (CSV, JSON, and debug logs).

## Purpose

This script is designed to:
- Identify all external physical disks connected to your Mac
- Detect internal removable media (SD cards in built-in SD card readers)
- Detect encryption status (FileVault/APFS encryption)
- Capture USB vendor information and connection speeds
- Distinguish between SSDs and HDDs
- Track APFS containers and their volumes
- Generate detailed reports for compliance, auditing, or inventory purposes

## Requirements

- macOS operating system
- Bash shell
- **Sudo privileges recommended** for full encryption detection (BitLocker, VeraCrypt, LUKS)
  - Script works without sudo but may miss third-party encrypted volumes
- Required commands: `diskutil`, `ioreg`, `dd`, `strings`

## Installation

1. Download the script to your preferred location
2. Make it executable:
   ```bash
   chmod +x external-drive-inventory-apfs.sh
   ```

## Usage

### Basic Usage

Run the script in quiet mode (default):

```bash
./external-drive-inventory-apfs.sh
```

### Verbose Mode

Run with detailed encryption status output to terminal:

```bash
./external-drive-inventory-apfs.sh -v
```

### Help

Display usage information:

```bash
./external-drive-inventory-apfs.sh -h
```

### Output

**Quiet Mode (default):**
- Prints only the encryption status to console: `Yes`, `No`, `Yes and No`, or `No APFS volumes found`
- Creates timestamped output files in `/Users/Shared/DiskInventory/`

**Verbose Mode (`-v`):**
- Prints detailed encryption status report
- Lists all encrypted volumes with checkmarks (✓)
- Lists all unencrypted volumes with X marks (✗)
  - **Includes mount status** for unencrypted volumes: Read-Only, Read-Write, or Not Mounted
- Shows summary statistics
- Lists output file locations

### Output Files

All files are saved to `/Users/Shared/DiskInventory/` with timestamps in the format `YYYYMMDD_HHMMSS`:

#### Primary Output Files

1. **CSV File**: `DiskInventory_YYYYMMDD_HHMMSS.csv`
   - Structured data suitable for spreadsheet applications
   - Contains all disk and volume information in tabular format

2. **JSON File**: `DiskInventory_YYYYMMDD_HHMMSS.json`
   - Machine-readable format for programmatic processing
   - Same data as CSV but in JSON array format

3. **Log File**: `DiskInventory_YYYYMMDD_HHMMSS.log`
   - Script execution log with start/end times
   - Lists all output file locations
   - Reports APFS encryption summary

#### Debug Files

These raw data dumps can help troubleshoot issues:

1. **DiskUtilAPFS_YYYYMMDD_HHMMSS.txt**: Output of `diskutil apfs list`
2. **DiskUtilListExternal_YYYYMMDD_HHMMSS.txt**: Output of `diskutil list external` (includes both external drives and internal SD cards)
3. **IORegUSB_YYYYMMDD_HHMMSS.txt**: Output of `ioreg -p IOUSB -l`

## Data Collected

For each external disk, internal removable media, and volume, the script collects:

| Field | Description |
|-------|-------------|
| Device Node | Base disk identifier (e.g., disk2) |
| Volume Node | Volume identifier (e.g., disk2s1) |
| Volume Name | Human-readable volume name |
| File System | Type (APFS, HFS+, ExFAT, etc.) |
| Encrypted | Yes/No/Unknown |
| FileVault State | Detailed encryption state |
| Connection | Protocol (USB, Thunderbolt, etc.) |
| Model | Drive manufacturer/model name |
| Serial Number | Drive serial number |
| Size (GB) | Volume size in gigabytes |
| Removable | Whether drive is removable |
| Bus Speed | USB connection speed |
| SSD_or_HDD | Drive type |
| USB_Vendor_Name | USB vendor name (if USB connection) |

## Examples

### Example Console Output

#### Quiet Mode (Default)

```
Yes
```
All APFS volumes are encrypted.

```
No
```
No APFS volumes are encrypted.

```
Yes and No
```
Some APFS volumes are encrypted, others are not.

#### Verbose Mode (`-v`)

```
========================================
Disk Encryption Status Report
========================================

========================================
ENCRYPTED Volumes (2)
========================================
  ✓ disk2s1       "BackupDrive"        [apfs] Yes (Unlocked)
  ✓ disk3s1       "SecureData"         [apfs] Yes

========================================
UNENCRYPTED Volumes (3)
========================================
  ✗ disk4s1       "CameraCard"         [exfat  ] No           (Read-Write)
  ✗ disk5s1       "OldBackup"          [hfs+   ] No           (Read-Only)
  ✗ disk6s1       "USBStick"           [msdos  ] No           (Not Mounted)

========================================
Summary
========================================
Total volumes scanned: 5
Encrypted volumes: 2
Unencrypted volumes: 3

APFS Encryption Status: Yes and No

Output files saved to: /Users/Shared/DiskInventory
  - CSV:  DiskInventory_20251221_143022.csv
  - JSON: DiskInventory_20251221_143022.json
  - Log:  DiskInventory_20251221_143022.log
========================================
```

**Mount Status Indicators:**
- **(Read-Write)** - Volume is mounted with write access - **highest risk**
- **(Read-Only)** - Volume is mounted read-only - safer, prevents accidental writes
- **(Not Mounted)** - Volume is not currently mounted

### Example CSV Output

```csv
Device Node,Volume Node,Volume Name,File System,Encrypted,FileVault State,Connection,Model,Serial Number,Size (GB),Removable,Bus Speed,SSD_or_HDD,USB_Vendor_Name
"disk2","disk2s1","Backup Drive","apfs","Yes","Yes (Unlocked)","USB","Samsung T7","ABC123456","1000.00","Removable","10 Gbps (SuperSpeed+)","SSD","Samsung"
```

### Example JSON Output

```json
[
{
  "disk": "disk2",
  "volume": "disk2s1",
  "volume_name": "Backup Drive",
  "filesystem": "apfs",
  "encrypted": "Yes",
  "filevault_state": "Yes (Unlocked)",
  "connection": "USB",
  "model": "Samsung T7",
  "serial": "ABC123456",
  "size_gb": "1000.00",
  "removable": "Removable",
  "bus_speed": "10 Gbps (SuperSpeed+)",
  "ssd_or_hdd": "SSD",
  "usb_vendor_name": "Samsung"
}
]
```

## USB Speed Values

The script translates numeric USB speed codes to human-readable formats:

- `0` → 1.5 Mbps (Low Speed)
- `1` → 12 Mbps (Full Speed)
- `2` → 480 Mbps (High Speed)
- `3` → 5 Gbps (SuperSpeed)
- `4` → 10 Gbps (SuperSpeed+)
- `5` → 20 Gbps (SuperSpeed+ Gen 2x2)

## APFS Container Handling

The script intelligently handles APFS containers:
- Detects APFS Physical Store disks
- Finds associated containers
- Enumerates all volumes within each container
- Reports encryption status for each volume

## Encryption Detection

The script uses multiple methods to detect encryption across different filesystem types:

### Native macOS Encryption

1. **APFS with FileVault** - Full support via `diskutil info` and `diskutil apfs list`
2. **CoreStorage with FileVault** - Legacy HFS+ encryption via `diskutil cs list`

### Third-Party and Cross-Platform Encryption

3. **BitLocker (Windows)** - Detection via:
   - Volume name containing "BitLocker"
   - NTFS volumes that are unmounted with no readable metadata
   - BitLocker signature detection (FVE-FS-) in raw disk data

4. **VeraCrypt/TrueCrypt** - Detection via signature scanning:
   - "VERA" or "TRUE" signatures in volume header

5. **LUKS (Linux)** - Detection via signature scanning:
   - "LUKS" signature in volume header

### Unencrypted Volumes

6. **Plain filesystems** - Explicitly marked as unencrypted:
   - ExFAT, FAT32, FAT16, MS-DOS (no encryption detected)
   - HFS+ without CoreStorage (no FileVault)
   - NTFS without BitLocker

### Detection Limitations

- **Signature-based detection** (BitLocker, VeraCrypt, LUKS) requires **sudo privileges** to read raw disk data
- If run without sudo, these encryption types may show as "No (no encryption detected)" instead of "Yes"
- **Hardware-encrypted drives** (self-encrypting drives/SEDs) cannot be detected as their encryption is transparent to the OS
- **Custom encryption tools** not listed above will show as "Unknown" or "No"

### Running with Enhanced Detection

For full encryption detection capabilities, run with sudo:

```bash
sudo ./external-drive-inventory-apfs.sh -v
```

Without sudo, the script will still work but may miss BitLocker, VeraCrypt, and LUKS encrypted volumes.

## Internal SD Card Detection

The script now scans for internal removable media in addition to external drives:

### How It Works
1. Scans all internal physical drives using `diskutil list internal physical`
2. Filters to only include removable media by checking:
   - Device is marked as "Removable Media: Removable"
   - Device description contains "SD Card"
3. Automatically excludes system boot disks and non-removable internal drives
4. Combines internal removable media with external drives for comprehensive scanning

### Supported Devices
- Built-in SD card readers (common on MacBook Pros and iMacs)
- Internal card readers for CF, microSD (via adapter), and other formats
- Any internal device marked as removable media

### Log Output
The log file will show:
```
Scanning for removable disks (external and internal SD cards)
External drives found: 2
Internal removable drives found (SD cards): 1
```

This helps distinguish between external USB/Thunderbolt drives and internal SD card slots.

## Common Use Cases

### Security Audit
Run the script to verify all external drives are properly encrypted:

**Quick check:**
```bash
./external-drive-inventory-apfs.sh
```

**Detailed report:**
```bash
./external-drive-inventory-apfs.sh -v
```

The verbose mode will immediately show you which volumes are encrypted and which are not, making it easy to identify unencrypted drives that need attention. For unencrypted volumes, the mount status helps you assess risk level - volumes mounted as Read-Write pose the highest risk for data exposure.

### Inventory Management
Import the CSV file into Excel/Numbers/Google Sheets for tracking:

1. Run the script
2. Navigate to `/Users/Shared/DiskInventory/`
3. Open the latest CSV file in your spreadsheet application

### Automated Monitoring
Add to a cron job or LaunchAgent for periodic scanning:

```bash
0 9 * * 1 /path/to/external-drive-inventory-apfs.sh
```

This runs every Monday at 9 AM.

### Camera Card Audit
Check encryption status of SD cards used for photography/videography:

1. Insert SD card into built-in SD card reader or external USB reader
2. Run the script
3. Check if the card is encrypted (most camera cards will show as "No" for ExFAT/FAT32 formats)
4. Review log file to see both external drives and internal SD cards separately

## Troubleshooting

### No drives detected
- Ensure external drives and/or SD cards are connected
- Check that drives are properly mounted
- Verify drives appear in Disk Utility
- For internal SD cards, make sure the card is fully inserted into the SD card slot

### Missing USB vendor information
- USB vendor data comes from IORegistry
- Some drives may not report vendor information
- Check the debug file `IORegUSB_*.txt` for raw data

### Unknown encryption status
- Some volume types don't support encryption detection
- Non-APFS volumes may show "Unknown"
- Manually verify encryption status in Disk Utility

### Permission errors
- Some operations may require elevated privileges
- Try running with `sudo` if needed:
  ```bash
  sudo ./external-drive-inventory-apfs.sh
  ```

## Output Directory

All output files are saved to:
```
/Users/Shared/DiskInventory/
```

This location is accessible to all users on the system and persists across reboots.

## Notes

- The script scans **external** physical disks AND **internal removable media** (SD cards)
- Internal system drives (boot disks) are automatically excluded
- Only removable internal media is scanned (devices marked as "Removable" or identified as "SD Card")
- **EFI partitions are automatically excluded** using multi-criteria detection:
  - Partition Type = "EFI"
  - Small size (< 500MB) + FAT filesystem + EFI/ESP name
  - Cannot be bypassed by simply naming a volume "EFI"
- Encryption status applies to APFS and CoreStorage volumes
- The script is read-only and does not modify any disk or volume
- Timestamps ensure each run creates unique output files

## Version Information

Script: `external-drive-inventory-apfs.sh`
