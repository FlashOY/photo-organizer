# Photo Collection Organizer

Windows utility for organizing a photo archive safely.

## Files

- `RUN_ME.bat` - double-click launcher.
- `organize_photos.ps1` - main PowerShell script.
- `README.md` - this guide.

## Before Running

Open `organize_photos.ps1` and change the first three paths:

```powershell
$SourceFolder = "D:\CHANGE_ME_SOURCE_PHOTOS"
$DestinationFolder = "D:\CHANGE_ME_SORTED_PHOTOS"
$LogFolder = "D:\CHANGE_ME_PHOTO_LOGS"
```

Use a destination folder that is separate from the source folder. The script first copies photos into `00_flat_all`, then moves only those copied files.

## Run

Double-click:

```text
RUN_ME.bat
```

Or run directly from PowerShell:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\organize_photos.ps1
```

Before every major step the script prints the plan and waits for `OK`.

## What It Does

1. Finds `JPG`, `JPEG`, `PNG`, `HEIC`, `RAW`, `CR2`, `NEF`, `TIFF`, `TIF`, and `WEBP` recursively.
2. Copies them into `00_flat_all`.
3. Moves exact MD5 duplicates into `00_duplicates`.
4. Moves smaller duplicate candidates into `00_small_duplicates`.
5. Sorts remaining photos by EXIF date, file modified date, screenshots, or unknown date.
6. Writes logs:
   - `full_action_log.txt`
   - `duplicates_report.txt`
   - `small_files_report.txt`
   - `summary.txt`
   - `flat_manifest.csv`

## Safety Rules

- The script does not delete files.
- The original source folder is not modified.
- Quarantine folders live inside the destination folder.
- Name conflicts are resolved with `_001`, `_002`, and so on.

Note: EXIF and resolution reading uses Windows PowerShell/.NET image codecs. Some RAW, HEIC, or WEBP files may fall back to file modified date if Windows cannot decode their metadata.
