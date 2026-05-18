# ============================================================
#  Organize-Photos.ps1
#  Сортировка, дедупликация и организация фотографий
#  Использование: .\Organize-Photos.ps1
# ============================================================

# ── НАСТРОЙКИ — измени пути под себя ──────────────────────
$SOURCE      = "C:\Photos\Sandbox"        # Исходная папка с фото
$DEST        = "C:\Photos\Sorted"         # Папка назначения
$LOGS        = "C:\Photos\Logs"           # Папка для логов
$MIN_SIZE_KB = 500                        # Порог "маленького" файла (КБ)
$MIN_WIDTH   = 800                        # Минимальная ширина (пикселей)
$MIN_HEIGHT  = 600                        # Минимальная высота (пикселей)
$USE_EVENT_FOLDERS = $true                # Добавлять название события из папок/имён, если оно найдено
# ──────────────────────────────────────────────────────────

$EXTENSIONS = @("*.jpg","*.jpeg","*.png","*.heic","*.raw",
                "*.cr2","*.nef","*.tiff","*.tif","*.bmp","*.webp")

# ── Служебные папки
$FLAT          = Join-Path $DEST "00_flat_all"
$DUPES         = Join-Path $DEST "00_duplicates"
$SMALL_DUPES   = Join-Path $DEST "00_small_duplicates"
$UNKNOWN_DATE  = Join-Path $DEST "00_unknown_date"

# ── Лог-файлы
$LOG_FULL      = Join-Path $LOGS "full_action_log.txt"
$LOG_DUPES     = Join-Path $LOGS "duplicates_report.txt"
$LOG_SMALL     = Join-Path $LOGS "small_files_report.txt"
$LOG_SUMMARY   = Join-Path $LOGS "summary.txt"
$LOG_ANALYSIS  = Join-Path $LOGS "analysis_report.csv"

# ── Счётчики
$cnt = @{
    found=0; extracted=0; exact_dupes=0
    small_dupes=0; sorted=0; unknown=0; named_events=0; filename_dates=0; errors=0
}

# ============================================================
#  ФУНКЦИИ
# ============================================================

function Write-Log {
    param($msg, $file=$LOG_FULL)
    $line = "$(Get-Date -f 'yyyy-MM-dd HH:mm:ss') | $msg"
    Add-Content -Path $file -Value $line -Encoding UTF8
}

function Get-UniqueDestPath {
    param($folder, $filename)
    $dest = Join-Path $folder $filename
    if (-not (Test-Path $dest)) { return $dest }
    $base = [System.IO.Path]::GetFileNameWithoutExtension($filename)
    $ext  = [System.IO.Path]::GetExtension($filename)
    $i = 1
    do {
        $dest = Join-Path $folder ("{0}_{1:D3}{2}" -f $base, $i, $ext)
        $i++
    } while (Test-Path $dest)
    return $dest
}

function Get-MD5 {
    param($path)
    $stream = $null
    $md5 = $null
    try {
        $md5 = [System.Security.Cryptography.MD5]::Create()
        $stream = [System.IO.File]::OpenRead($path)
        $hash = [System.BitConverter]::ToString($md5.ComputeHash($stream)) -replace "-",""
        return $hash
    } catch {
        return $null
    } finally {
        if ($stream) { $stream.Dispose() }
        if ($md5) { $md5.Dispose() }
    }
}

function Get-ExifDate {
    param($path)
    try {
        Add-Type -AssemblyName System.Drawing
        $img = [System.Drawing.Image]::FromFile($path)
        # EXIF tag 0x9003 = DateTimeOriginal
        $prop = $img.PropertyItems | Where-Object { $_.Id -eq 0x9003 }
        $img.Dispose()
        if ($prop) {
            $raw = [System.Text.Encoding]::ASCII.GetString($prop.Value).TrimEnd([char]0)
            # Формат EXIF: "2023:07:15 14:32:00"
            if ($raw -match '(\d{4}):(\d{2}):(\d{2})') {
                return [datetime]"$($Matches[1])-$($Matches[2])-$($Matches[3])"
            }
        }
    } catch {}
    return $null
}

function Get-ImageDimensions {
    param($path)
    try {
        Add-Type -AssemblyName System.Drawing
        $img = [System.Drawing.Image]::FromFile($path)
        $w = $img.Width; $h = $img.Height
        $img.Dispose()
        return @{W=$w; H=$h}
    } catch { return @{W=0; H=0} }
}

function Convert-ToSafeFolderName {
    param($name)
    if ([string]::IsNullOrWhiteSpace($name)) { return $null }

    $safe = $name -replace '[<>:"/\\|?*]', '_'
    $safe = $safe -replace '\s+', '_'
    $safe = $safe -replace '_+', '_'
    $safe = $safe.Trim(' ', '.', '_')

    if ($safe.Length -gt 70) {
        $safe = $safe.Substring(0, 70).Trim(' ', '.', '_')
    }

    if ([string]::IsNullOrWhiteSpace($safe)) { return $null }
    return $safe
}

function Get-DateFromText {
    param($text)
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }

    $patterns = @(
        '(?<!\d)(?<y>19\d{2}|20\d{2})[-_. ]?(?<m>0[1-9]|1[0-2])[-_. ]?(?<d>0[1-9]|[12]\d|3[01])(?!\d)',
        '(?<!\d)(?<d>0[1-9]|[12]\d|3[01])[-_. ](?<m>0[1-9]|1[0-2])[-_. ](?<y>19\d{2}|20\d{2})(?!\d)'
    )

    foreach ($pattern in $patterns) {
        $match = [regex]::Match($text, $pattern)
        if ($match.Success) {
            try {
                return [datetime]::new(
                    [int]$match.Groups['y'].Value,
                    [int]$match.Groups['m'].Value,
                    [int]$match.Groups['d'].Value
                )
            } catch {}
        }
    }

    return $null
}

function Get-EventNameFromText {
    param($text)
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }

    $clean = $text.ToLowerInvariant()
    $clean = $clean -replace '\.[a-z0-9]+$', ' '
    $clean = $clean -replace '(?<!\d)(19\d{2}|20\d{2})[-_. ]?(0[1-9]|1[0-2])[-_. ]?(0[1-9]|[12]\d|3[01])(?!\d)', ' '
    $clean = $clean -replace '(?<!\d)(0[1-9]|[12]\d|3[01])[-_. ](0[1-9]|1[0-2])[-_. ](19\d{2}|20\d{2})(?!\d)', ' '
    $clean = $clean -replace '(?<!\d)([01]\d|2[0-3])[-_. ]?([0-5]\d)[-_. ]?([0-5]\d)?(?!\d)', ' '
    $clean = $clean -replace '[^0-9\p{L}]+', ' '

    $stopWords = @(
        'img','image','photo','photos','picture','pictures','dsc','dscn','dcim','camera',
        'cam','vid','video','mov','wa','whatsapp','telegram','viber','copy','копия',
        'thumb','thumbnail','small','preview','cache','mini','temp','tmp','edited',
        'скрин','screenshot','screen','снимок','экрана','nokia','iphone','samsung'
    )

    $tokens = @()
    foreach ($token in ($clean -split '\s+')) {
        if ([string]::IsNullOrWhiteSpace($token)) { continue }
        if ($token -match '^\d+$') { continue }
        if ($token.Length -lt 3) { continue }
        if ($stopWords -contains $token) { continue }
        $tokens += $token
    }

    if ($tokens.Count -eq 0) { return $null }

    $unique = New-Object System.Collections.Generic.List[string]
    foreach ($token in $tokens) {
        if (-not $unique.Contains($token)) { $unique.Add($token) }
        if ($unique.Count -ge 6) { break }
    }

    return Convert-ToSafeFolderName ($unique -join '_')
}

function Get-RelativeSourcePath {
    param($path)
    $sourceFull = (Get-FullSafePath $SOURCE) + [System.IO.Path]::DirectorySeparatorChar
    $fileFull = Get-FullSafePath $path
    if ($fileFull.StartsWith($sourceFull, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $fileFull.Substring($sourceFull.Length)
    }
    return [System.IO.Path]::GetFileName($path)
}

function Get-PhotoAnalysis {
    param($file)

    $relativePath = Get-RelativeSourcePath $file.FullName
    $sourceFolderText = [System.IO.Path]::GetDirectoryName($relativePath)
    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($file.Name)
    $analysisText = "$sourceFolderText $baseName"
    $dateFromName = Get-DateFromText $analysisText
    $eventName = Get-EventNameFromText $analysisText
    $isThumbLike = ($analysisText -match '(?i)(thumb|thumbnail|small|preview|cache|mini|\.tn|@eadir|копия)')

    return [pscustomobject]@{
        SourcePath = $file.FullName
        RelativePath = $relativePath
        OriginalName = $file.Name
        OriginalBase = $baseName.ToLowerInvariant()
        SizeBytes = $file.Length
        DateFromName = if ($dateFromName) { $dateFromName.ToString('yyyy-MM-dd') } else { '' }
        EventName = $eventName
        IsThumbLike = $isThumbLike
    }
}

function Confirm-Step {
    param($title, $details)
    Write-Host "`n" -NoNewline
    Write-Host "═══════════════════════════════════════" -ForegroundColor Cyan
    Write-Host " $title" -ForegroundColor Yellow
    Write-Host "═══════════════════════════════════════" -ForegroundColor Cyan
    Write-Host $details
    Write-Host ""
    $ans = Read-Host "▶  Продолжить? (ОК / нет)"
    return ($ans -match '^(ок|ok|да|yes|y|д)$')
}

function Get-FullSafePath {
    param($path)
    return [System.IO.Path]::GetFullPath($path).TrimEnd('\', '/')
}

function Test-IsInsidePath {
    param($childPath, $parentPath)
    $child = (Get-FullSafePath $childPath).ToLowerInvariant()
    $parent = (Get-FullSafePath $parentPath).ToLowerInvariant()
    return ($child -eq $parent -or $child.StartsWith($parent + [System.IO.Path]::DirectorySeparatorChar))
}

function Get-ProgressPercent {
    param($current, $total)
    if ($total -le 0) { return 0 }
    return [math]::Min(100, [math]::Round(($current / $total) * 100, 0))
}

# ============================================================
#  СТАРТ
# ============================================================

Clear-Host
Write-Host @"

  ╔═══════════════════════════════════════════╗
  ║        ORGANIZE-PHOTOS  v1.0              ║
  ║   Сортировка и дедупликация фотографий    ║
  ╚═══════════════════════════════════════════╝

  Источник  : $SOURCE
  Назначение: $DEST
  Логи      : $LOGS

"@ -ForegroundColor Cyan

# ============================================================
#  ШАГ 1 — СКАНИРОВАНИЕ И ПЛАН
# ============================================================

if (-not (Test-Path $SOURCE)) {
    Write-Host "  [ОШИБКА] Исходная папка не найдена: $SOURCE" -ForegroundColor Red
    exit 1
}

if (Test-IsInsidePath $DEST $SOURCE) {
    Write-Host "  [ОШИБКА] Папка назначения не должна лежать внутри исходной папки." -ForegroundColor Red
    Write-Host "  Иначе повторный запуск может снова обработать уже отсортированные копии." -ForegroundColor Yellow
    exit 1
}

if (Test-IsInsidePath $LOGS $SOURCE) {
    Write-Host "  [ОШИБКА] Папка логов не должна лежать внутри исходной папки." -ForegroundColor Red
    exit 1
}

Write-Host "  Сканирование исходной папки..." -ForegroundColor Gray

$allFiles = @()
foreach ($ext in $EXTENSIONS) {
    $allFiles += Get-ChildItem -Path $SOURCE -Filter $ext -Recurse -File -ErrorAction SilentlyContinue
}
$cnt.found = $allFiles.Count

$plan = @"
  Найдено файлов : $($cnt.found)
  Подпапок       : $((Get-ChildItem $SOURCE -Directory -Recurse).Count)
  Расширения     : JPG/JPEG/PNG/HEIC/RAW/CR2/NEF/TIFF/BMP/WEBP

  Что будет сделано:
  1. Все файлы скопируются в: $FLAT
  2. Точные дубли (MD5) → $DUPES
  3. Мелкие копии (<${MIN_SIZE_KB}КБ / <${MIN_WIDTH}x${MIN_HEIGHT}px) → $SMALL_DUPES
  4. Анализ имён и исходных папок: даты, события, thumb/cache/small-копии
  5. Сортировка по EXIF, дате из имени или дате файла → YYYY\YYYY-MM\YYYY-MM-DD[_event]
  6. Создание логов и analysis_report.csv в: $LOGS
"@

if (-not (Confirm-Step "ШАГ 1 — ПЛАН" $plan)) {
    Write-Host "  Отменено пользователем." -ForegroundColor Red; exit
}

# Создаём рабочие папки только после подтверждения плана
foreach ($d in @($FLAT,$DUPES,$SMALL_DUPES,$UNKNOWN_DATE,$LOGS)) {
    if (-not (Test-Path $d)) { New-Item $d -ItemType Directory -Force | Out-Null }
}

# Инициализация лог-файлов
foreach ($f in @($LOG_FULL,$LOG_DUPES,$LOG_SMALL,$LOG_SUMMARY)) {
    Set-Content $f "" -Encoding UTF8
}

Write-Log "=== СЕССИЯ НАЧАТА ==="
Write-Log "PLAN_OK | source=$SOURCE | destination=$DEST | logs=$LOGS | found=$($cnt.found)"

# ============================================================
#  ШАГ 2 — ИЗВЛЕЧЕНИЕ В ПЛОСКУЮ ПАПКУ
# ============================================================

if (-not (Confirm-Step "ШАГ 2 — ИЗВЛЕЧЕНИЕ ФАЙЛОВ" "  Копирование $($cnt.found) файлов в $FLAT")) {
    Write-Host "  Пропуск шага 2." -ForegroundColor Yellow
} else {
    $i = 0
    $analysisRows = New-Object System.Collections.Generic.List[object]
    foreach ($f in $allFiles) {
        $i++
        Write-Progress -Activity "Извлечение файлов" -Status "$i / $($cnt.found)" `
                       -PercentComplete (Get-ProgressPercent $i $cnt.found)
        try {
            $dst = Get-UniqueDestPath $FLAT $f.Name
            Copy-Item $f.FullName $dst -Force
            $analysis = Get-PhotoAnalysis $f
            $analysis | Add-Member -NotePropertyName FlatPath -NotePropertyValue $dst
            $analysisRows.Add($analysis)
            if ($analysis.EventName) { $cnt.named_events++ }
            if ($analysis.DateFromName) { $cnt.filename_dates++ }
            Write-Log "EXTRACT | $($f.FullName) → $dst | name_date=$($analysis.DateFromName) | event=$($analysis.EventName)"
            $cnt.extracted++
        } catch {
            Write-Log "ERROR   | EXTRACT | $($f.FullName) | $($_.Exception.Message)"
            $cnt.errors++
        }
    }
    Write-Progress -Activity "Извлечение файлов" -Completed
    $analysisRows | Export-Csv -Path $LOG_ANALYSIS -NoTypeInformation -Encoding UTF8
    Write-Host "  ✓ Извлечено: $($cnt.extracted) файлов" -ForegroundColor Green
    Write-Host "  ✓ Дат из имён   : $($cnt.filename_dates)" -ForegroundColor Green
    Write-Host "  ✓ Событий найдено: $($cnt.named_events)" -ForegroundColor Green
}

# ============================================================
#  ШАГ 3 — ПОИСК ДУБЛЕЙ
# ============================================================

if (-not (Confirm-Step "ШАГ 3 — ДЕДУПЛИКАЦИЯ" "  Анализ файлов в $FLAT`n  Поиск точных дублей по MD5 и мелких копий")) {
    Write-Host "  Пропуск шага 3." -ForegroundColor Yellow
} else {
    $flatFiles = Get-ChildItem $FLAT -File
    $total3 = $flatFiles.Count
    $hashMap  = @{}   # MD5 → первый файл
    $nameMap  = @{}   # BaseName → все файлы (для поиска мини-копий)
    $analysisMap = @{}
    $i = 0

    Add-Content $LOG_DUPES "=== ОТЧЁТ О ДУБЛЯХ ===" -Encoding UTF8

    if (Test-Path $LOG_ANALYSIS) {
        foreach ($row in (Import-Csv -Path $LOG_ANALYSIS)) {
            $analysisMap[$row.FlatPath] = $row
        }
    }

    # Группируем по имени для поиска мини-копий
    foreach ($f in $flatFiles) {
        $base = [System.IO.Path]::GetFileNameWithoutExtension($f.Name).ToLower()
        if ($analysisMap.ContainsKey($f.FullName) -and $analysisMap[$f.FullName].OriginalBase) {
            $base = $analysisMap[$f.FullName].OriginalBase
        }
        if (-not $nameMap.ContainsKey($base)) { $nameMap[$base] = @() }
        $nameMap[$base] += $f
    }

    foreach ($f in $flatFiles) {
        $i++
        Write-Progress -Activity "Дедупликация" -Status "$i / $total3 — $($f.Name)" `
                       -PercentComplete (Get-ProgressPercent $i $total3)

        # Пропускаем уже перемещённые
        if (-not (Test-Path $f.FullName)) { continue }

        # ── Точные дубли по MD5
        $hash = Get-MD5 $f.FullName
        if ($hash) {
            if ($hashMap.ContainsKey($hash)) {
                $original = $hashMap[$hash]
                $dst = Get-UniqueDestPath $DUPES $f.Name
                Move-Item $f.FullName $dst -Force
                $cnt.exact_dupes++
                Write-Log "DUPE_EXACT | $($f.FullName) → $dst | оригинал: $original"
                Add-Content $LOG_DUPES "  ОСТАВЛЕН : $original`n  ДУБЛЬ    : $($f.FullName) → $dst`n" -Encoding UTF8
                continue
            } else {
                $hashMap[$hash] = $f.FullName
            }
        }

        # ── Мелкие копии по размеру
        $sizeKB = $f.Length / 1KB
        if ($sizeKB -lt $MIN_SIZE_KB) {
            $base = [System.IO.Path]::GetFileNameWithoutExtension($f.Name).ToLower()
            if ($analysisMap.ContainsKey($f.FullName) -and $analysisMap[$f.FullName].OriginalBase) {
                $base = $analysisMap[$f.FullName].OriginalBase
            }
            $hasBigger = $nameMap[$base] | Where-Object {
                $_.FullName -ne $f.FullName -and ($_.Length / 1KB) -ge $MIN_SIZE_KB
            }
            if ($hasBigger) {
                $dst = Get-UniqueDestPath $SMALL_DUPES $f.Name
                Move-Item $f.FullName $dst -Force
                $cnt.small_dupes++
                Write-Log "DUPE_SMALL | $($f.FullName) → $dst | размер: $([math]::Round($sizeKB,1))КБ"
                Add-Content $LOG_SMALL "$($f.Name) | $([math]::Round($sizeKB,1)) КБ | мелкая копия при наличии крупной" -Encoding UTF8
                continue
            }
        }

        # ── Thumb/cache/small-копии по имени исходной папки или файла
        if ($analysisMap.ContainsKey($f.FullName) -and $analysisMap[$f.FullName].IsThumbLike -eq 'True') {
            $base = [System.IO.Path]::GetFileNameWithoutExtension($f.Name).ToLower()
            if ($analysisMap[$f.FullName].OriginalBase) {
                $base = $analysisMap[$f.FullName].OriginalBase
            }
            $hasRealVersion = $nameMap[$base] | Where-Object {
                $_.FullName -ne $f.FullName -and ($_.Length / 1KB) -ge $MIN_SIZE_KB
            }
            if ($hasRealVersion -or $sizeKB -lt $MIN_SIZE_KB) {
                $dst = Get-UniqueDestPath $SMALL_DUPES $f.Name
                Move-Item $f.FullName $dst -Force
                $cnt.small_dupes++
                Write-Log "DUPE_SMALL | $($f.FullName) → $dst | thumb/cache/small marker in source path"
                Add-Content $LOG_SMALL "$($f.Name) | $([math]::Round($sizeKB,1)) КБ | thumb/cache/small marker in source path" -Encoding UTF8
                continue
            }
        }

        # ── Мелкие копии по разрешению
        $ext = $f.Extension.ToLower()
        if ($ext -in @(".jpg",".jpeg",".png",".bmp",".tiff",".tif")) {
            $dim = Get-ImageDimensions $f.FullName
            if ($dim.W -gt 0 -and ($dim.W -lt $MIN_WIDTH -or $dim.H -lt $MIN_HEIGHT)) {
                $base = [System.IO.Path]::GetFileNameWithoutExtension($f.Name).ToLower()
                if ($analysisMap.ContainsKey($f.FullName) -and $analysisMap[$f.FullName].OriginalBase) {
                    $base = $analysisMap[$f.FullName].OriginalBase
                }
                $hasBigger = $nameMap[$base] | Where-Object {
                    if ($_.FullName -eq $f.FullName) { return $false }
                    $otherDim = Get-ImageDimensions $_.FullName
                    return ($otherDim.W -ge $MIN_WIDTH -and $otherDim.H -ge $MIN_HEIGHT)
                }
                if ($hasBigger) {
                    $dst = Get-UniqueDestPath $SMALL_DUPES $f.Name
                    Move-Item $f.FullName $dst -Force
                    $cnt.small_dupes++
                    Write-Log "DUPE_SMALL | $($f.FullName) → $dst | разрешение: $($dim.W)x$($dim.H)"
                    Add-Content $LOG_SMALL "$($f.Name) | $($dim.W)x$($dim.H) | разрешение ниже порога" -Encoding UTF8
                    continue
                }
            }
        }
    }
    Write-Progress -Activity "Дедупликация" -Completed
    Write-Host "  ✓ Точных дублей  : $($cnt.exact_dupes)" -ForegroundColor Green
    Write-Host "  ✓ Мелких копий   : $($cnt.small_dupes)" -ForegroundColor Green
}

# ============================================================
#  ШАГ 4 — СОРТИРОВКА ПО ДАТАМ
# ============================================================

if (-not (Confirm-Step "ШАГ 4 — СОРТИРОВКА" "  Распределение по папкам YYYY\YYYY-MM\YYYY-MM-DD\")) {
    Write-Host "  Пропуск шага 4." -ForegroundColor Yellow
} else {
    $toSort = Get-ChildItem $FLAT -File
    $total4 = $toSort.Count
    $analysisMap = @{}
    if (Test-Path $LOG_ANALYSIS) {
        foreach ($row in (Import-Csv -Path $LOG_ANALYSIS)) {
            $analysisMap[$row.FlatPath] = $row
        }
    }
    $i = 0

    foreach ($f in $toSort) {
        $i++
        Write-Progress -Activity "Сортировка" -Status "$i / $total4 — $($f.Name)" `
                       -PercentComplete (Get-ProgressPercent $i $total4)

        # Определяем имя папки
        $isScreenshot = $f.Name -match '(?i)(screenshot|screen|скрин|снимок.экрана)'
        $date = $null
        $noExif = $false
        $dateSource = "UNKNOWN"
        $eventName = $null

        if ($analysisMap.ContainsKey($f.FullName)) {
            $eventName = $analysisMap[$f.FullName].EventName
        }

        # Пробуем EXIF
        $ext = $f.Extension.ToLower()
        if ($ext -in @(".jpg",".jpeg",".tiff",".tif")) {
            $date = Get-ExifDate $f.FullName
            if ($date) { $dateSource = "EXIF" }
        }

        # Если EXIF нет, пробуем дату из имени файла или исходной папки
        if (-not $date -and $analysisMap.ContainsKey($f.FullName) -and $analysisMap[$f.FullName].DateFromName) {
            try {
                $date = [datetime]::ParseExact($analysisMap[$f.FullName].DateFromName, 'yyyy-MM-dd', $null)
                $noExif = $true
                $dateSource = "FILENAME_DATE"
            } catch {}
        }

        # Fallback на дату файла
        if (-not $date) {
            $date = $f.LastWriteTime
            $noExif = $true
            $dateSource = "FILE_DATE"
        }

        try {
            if ($isScreenshot) {
                $targetDir = Join-Path $DEST "Screenshots\$($date.Year)"
            } elseif ($date) {
                $yyyy = $date.ToString("yyyy")
                $yyyymm = $date.ToString("yyyy-MM")
                $yyyymmdd = $date.ToString("yyyy-MM-dd") + $(if ($noExif) {"_no_exif"} else {""})
                if ($USE_EVENT_FOLDERS -and $eventName) {
                    $yyyymmdd = "${yyyymmdd}_$eventName"
                }
                $targetDir = Join-Path $DEST "$yyyy\$yyyymm\$yyyymmdd"
            } else {
                $targetDir = $UNKNOWN_DATE
                $cnt.unknown++
            }

            if (-not (Test-Path $targetDir)) {
                New-Item $targetDir -ItemType Directory -Force | Out-Null
            }

            $dst = Get-UniqueDestPath $targetDir $f.Name
            Move-Item $f.FullName $dst -Force
            $cnt.sorted++
            Write-Log "SORT | $($f.FullName) → $dst | $dateSource | $($date.ToString('yyyy-MM-dd')) | event=$eventName"
        } catch {
            Write-Log "ERROR | SORT | $($f.FullName) | $($_.Exception.Message)"
            $cnt.errors++
        }
    }
    Write-Progress -Activity "Сортировка" -Completed
    Write-Host "  ✓ Отсортировано  : $($cnt.sorted) файлов" -ForegroundColor Green
    Write-Host "  ✓ Без даты       : $($cnt.unknown) файлов" -ForegroundColor Yellow
}

# ============================================================
#  ШАГ 5 — ИТОГОВЫЙ ОТЧЁТ
# ============================================================

$summary = @"
════════════════════════════════════════
  ИТОГОВАЯ СВОДКА — $(Get-Date -f 'yyyy-MM-dd HH:mm')
════════════════════════════════════════
  Источник          : $SOURCE
  Назначение        : $DEST

  Найдено файлов    : $($cnt.found)
  Извлечено         : $($cnt.extracted)
  Точных дублей     : $($cnt.exact_dupes)
  Мелких копий      : $($cnt.small_dupes)
  Дат из имён       : $($cnt.filename_dates)
  Событий найдено   : $($cnt.named_events)
  Отсортировано     : $($cnt.sorted)
  Без даты          : $($cnt.unknown)
  Ошибок            : $($cnt.errors)
════════════════════════════════════════
"@

Set-Content $LOG_SUMMARY $summary -Encoding UTF8
Write-Log "=== СЕССИЯ ЗАВЕРШЕНА ===" 

Write-Host "`n$summary" -ForegroundColor Cyan
Write-Host "  Логи сохранены в: $LOGS`n" -ForegroundColor Gray

Write-Host "  Нажмите любую клавишу для выхода..." -ForegroundColor DarkGray
$null = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
