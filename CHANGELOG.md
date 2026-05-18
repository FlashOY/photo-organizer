# Changelog

## 2026-05-18

- Added smarter source-folder analysis:
  - extracts dates from file and folder names
  - extracts event-like folder names when names are not just dates/camera numbers
  - writes `analysis_report.csv`
  - uses original source names for small-copy matching even after flat-folder conflict suffixes
  - quarantines likely thumbnail/cache/small copies
- Created the Windows photo organizer project.
- Added `RUN_ME.bat` launcher for double-click startup.
- Added `Organize-Photos.ps1` for recursive extraction, duplicate quarantine, small-copy quarantine, date sorting, screenshots sorting, and logs.
- Added safety checks so destination and log folders cannot be inside the source folder.
- Delayed working-folder and log creation until after the first user confirmation.
- Fixed MD5 duplicate hashing to use `ComputeHash`.
- Fixed `_no_exif` folder suffix placement on the day folder.
- Added safer progress calculation for empty folders.
- Added `.gitignore` and `.gitattributes` for clean publishing and Windows line endings.
