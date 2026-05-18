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

# ── Счётчики
$cnt = @{
    found=0; extracted=0; exact_dupes=0
    small_dupes=0; sorted=0; unknown=0; errors=0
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
  4. Сортировка по дате EXIF → YYYY\YYYY-MM\YYYY-MM-DD\
  5. Создание 4 лог-файлов в: $LOGS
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
    foreach ($f in $allFiles) {
        $i++
        Write-Progress -Activity "Извлечение файлов" -Status "$i / $($cnt.found)" `
                       -PercentComplete (Get-ProgressPercent $i $cnt.found)
        try {
            $dst = Get-UniqueDestPath $FLAT $f.Name
            Copy-Item $f.FullName $dst -Force
            Write-Log "EXTRACT | $($f.FullName) → $dst"
            $cnt.extracted++
        } catch {
            Write-Log "ERROR   | EXTRACT | $($f.FullName) | $($_.Exception.Message)"
            $cnt.errors++
        }
    }
    Write-Progress -Activity "Извлечение файлов" -Completed
    Write-Host "  ✓ Извлечено: $($cnt.extracted) файлов" -ForegroundColor Green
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
    $i = 0

    Add-Content $LOG_DUPES "=== ОТЧЁТ О ДУБЛЯХ ===" -Encoding UTF8

    # Группируем по имени для поиска мини-копий
    foreach ($f in $flatFiles) {
        $base = [System.IO.Path]::GetFileNameWithoutExtension($f.Name).ToLower()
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

        # ── Мелкие копии по разрешению
        $ext = $f.Extension.ToLower()
        if ($ext -in @(".jpg",".jpeg",".png",".bmp",".tiff",".tif")) {
            $dim = Get-ImageDimensions $f.FullName
            if ($dim.W -gt 0 -and ($dim.W -lt $MIN_WIDTH -or $dim.H -lt $MIN_HEIGHT)) {
                $base = [System.IO.Path]::GetFileNameWithoutExtension($f.Name).ToLower()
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
    $i = 0

    foreach ($f in $toSort) {
        $i++
        Write-Progress -Activity "Сортировка" -Status "$i / $total4 — $($f.Name)" `
                       -PercentComplete (Get-ProgressPercent $i $total4)

        # Определяем имя папки
        $isScreenshot = $f.Name -match '(?i)(screenshot|screen|скрин|снимок.экрана)'
        $date = $null
        $noExif = $false

        # Пробуем EXIF
        $ext = $f.Extension.ToLower()
        if ($ext -in @(".jpg",".jpeg",".tiff",".tif")) {
            $date = Get-ExifDate $f.FullName
        }

        # Fallback на дату файла
        if (-not $date) {
            $date = $f.LastWriteTime
            $noExif = $true
        }

        try {
            if ($isScreenshot) {
                $targetDir = Join-Path $DEST "Screenshots\$($date.Year)"
            } elseif ($date) {
                $yyyy = $date.ToString("yyyy")
                $yyyymm = $date.ToString("yyyy-MM")
                $yyyymmdd = $date.ToString("yyyy-MM-dd") + $(if ($noExif) {"_no_exif"} else {""})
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
            $exifTag = if ($noExif) {"FILE_DATE"} else {"EXIF"}
            Write-Log "SORT | $($f.FullName) → $dst | $exifTag | $($date.ToString('yyyy-MM-dd'))"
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
