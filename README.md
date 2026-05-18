# Photo Collection Organizer

Windows utility for organizing a photo archive safely.

## Files

- `RUN_ME.bat` - double-click launcher.
- `Organize-Photos.ps1` - main PowerShell script.
- `README.md` - this guide.

## Before Running

Open `Organize-Photos.ps1` and change the first three paths:

```powershell
$SOURCE = "D:\CHANGE_ME_SOURCE_PHOTOS"
$DEST   = "D:\CHANGE_ME_SORTED_PHOTOS"
$LOGS   = "D:\CHANGE_ME_PHOTO_LOGS"
```

Use a destination folder that is separate from the source folder. The script first copies photos into `00_flat_all`, then moves only those copied files.

## Run

Double-click:

```text
RUN_ME.bat
```

Or run directly from PowerShell:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Organize-Photos.ps1
```

Before every major step the script prints the plan and waits for `OK`.

## What It Does

1. Finds `JPG`, `JPEG`, `PNG`, `HEIC`, `RAW`, `CR2`, `NEF`, `TIFF`, `TIF`, and `WEBP` recursively.
2. Copies them into `00_flat_all`.
3. Analyzes original source paths and names before sorting:
   - date-like names such as `2020-05-10`, `20200510`, `10-05-2020`
   - folder or file words that look like an event name
   - thumbnail/cache/small-copy markers such as `thumb`, `thumbnail`, `small`, `preview`, `cache`, `mini`
4. Moves exact MD5 duplicates into `00_duplicates`.
5. Moves smaller duplicate candidates into `00_small_duplicates`.
6. Sorts remaining photos by EXIF date, date from name/path, file modified date, screenshots, or unknown date.
7. If an event-like name is found, appends it to the day folder, for example:

```text
2020\2020-05\2020-05-10_birthday
2021\2021-08\2021-08-15_no_exif_vacation
```

8. Writes logs:
   - `full_action_log.txt`
   - `duplicates_report.txt`
   - `small_files_report.txt`
   - `summary.txt`
   - `analysis_report.csv`

## Safety Rules

- The script does not delete files.
- The original source folder is not modified.
- Quarantine folders live inside the destination folder.
- Name conflicts are resolved with `_001`, `_002`, and so on.
- Destination and log folders must not be inside the source folder.

Note: EXIF and resolution reading uses Windows PowerShell/.NET image codecs. Some RAW, HEIC, or WEBP files may fall back to file modified date if Windows cannot decode their metadata.
