<#
.SYNOPSIS
Подготовка сервера RockArea на Android-телефоне (например, Galaxy S10) по USB-кабелю.

.DESCRIPTION
Скрипт работает через adb и рассчитан на телефон с разбитым экраном:
  * находит adb и подключённое устройство;
  * при -InstallTools скачивает scrcpy (управление экраном телефона с ПК) и APK Termux;
  * при -InstallTermux устанавливает Termux (если ещё не установлен);
  * копирует server/rockarea_server.py на телефон в /sdcard/Download/rockarea-server;
  * при -ConfigurePhone отключает «убийцу фоновых процессов» Android 12 для Termux,
    разрешает работу в фоне и оставляет экран включённым на зарядке;
  * при -ForwardPort делает adb forward tcp:8080 tcp:8080 (доступ к серверу с ПК по кабелю)
    и проверяет /api/health;
  * при -LaunchScrcpy открывает окно телефона на ПК.

.EXAMPLE
  # Первый запуск: скачать инструменты, установить Termux, залить сервер, настроить и пробросить порт
  powershell -ExecutionPolicy Bypass -File tools\phone\setup_phone_server.ps1 -InstallTools -InstallTermux -ConfigurePhone -ForwardPort

.EXAMPLE
  # Телефон уже настроен, нужно только перезалить обновлённый сервер и проверить
  powershell -ExecutionPolicy Bypass -File tools\phone\setup_phone_server.ps1 -ForwardPort

.NOTES
Для работы нужна включённая отладка по USB (Параметры -> О системе -> 7 раз по «Номер сборки»
-> Для разработчиков -> Отладка по USB). При первом подключении на экране телефона нужно
подтвердить «Разрешить отладку с этого компьютера». С разбитым экраном это удобно сделать
через scrcpy (-InstallTools -LaunchScrcpy) или через adb, если доступ уже был разрешён.
#>

[CmdletBinding()]
param(
    [int]$Port = 8080,
    [int]$WaitSeconds = 0,
    [string]$AdbPath = "",
    [switch]$InstallTools,
    [switch]$InstallTermux,
    [switch]$ConfigurePhone,
    [switch]$ForwardPort,
    [switch]$LaunchScrcpy,
    [switch]$NoPushServer
)

$ErrorActionPreference = "Stop"

$PhoneDir = $PSScriptRoot
$ProjectRoot = Split-Path -Parent (Split-Path -Parent $PhoneDir)
$ServerDir = Join-Path $ProjectRoot "server"
$DownloadsDir = Join-Path $PhoneDir "downloads"
$TermuxApkPath = Join-Path $DownloadsDir "termux-arm64-v8a.apk"
$ScrcpyDir = Join-Path $PhoneDir "scrcpy"
$ServerRemoteDir = "/sdcard/Download/rockarea-server"

$TermuxApkUrl = "https://github.com/termux/termux-app/releases/download/v0.118.3/termux-app_v0.118.3%2Bgithub-debug_arm64-v8a.apk"
$ScrcpyZipUrl = "https://github.com/Genymobile/scrcpy/releases/download/v5.1/scrcpy-win64-v5.1.zip"

function Write-Step([string]$Text) {
    Write-Host ""
    Write-Host "==> $Text" -ForegroundColor Cyan
}

function Write-Ok([string]$Text) {
    Write-Host "    [OK] $Text" -ForegroundColor Green
}

function Write-Warn([string]$Text) {
    Write-Host "    [!] $Text" -ForegroundColor Yellow
}

function Find-Adb {
    $candidates = @()
    if ($AdbPath) { $candidates += $AdbPath }
    $candidates += "D:\platform-tools\adb.exe"
    $candidates += "D:\sdk\platform-tools\adb.exe"
    $candidates += (Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools\adb.exe")
    foreach ($c in $candidates) {
        if ($c -and (Test-Path $c)) { return $c }
    }
    $cmd = Get-Command adb.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Invoke-Adb {
    $output = & $script:Adb @args
    return $output
}

function Get-ConnectedDevice {
    $lines = Invoke-Adb devices
    $online = @()
    $unauthorized = @()
    foreach ($line in $lines) {
        if ($line -match "^(\S+)\s+device\s*$") { $online += $Matches[1] }
        elseif ($line -match "^(\S+)\s+unauthorized") { $unauthorized += $Matches[1] }
    }
    return @{ Online = $online; Unauthorized = $unauthorized }
}

function Install-Tools {
    Write-Step "Скачивание инструментов (scrcpy и Termux APK)"
    if (-not (Test-Path $DownloadsDir)) { New-Item -ItemType Directory -Path $DownloadsDir | Out-Null }

    if (-not (Test-Path $TermuxApkPath)) {
        Write-Host "    Скачиваю Termux APK..."
        Invoke-WebRequest -Uri $TermuxApkUrl -OutFile $TermuxApkPath -UseBasicParsing
        Write-Ok "Termux APK: $TermuxApkPath"
    } else {
        Write-Ok "Termux APK уже скачан: $TermuxApkPath"
    }

    $scrcpyExe = Get-ChildItem -Path $ScrcpyDir -Recurse -Filter "scrcpy.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $scrcpyExe) {
        $zipPath = Join-Path $DownloadsDir "scrcpy-win64.zip"
        Write-Host "    Скачиваю scrcpy..."
        Invoke-WebRequest -Uri $ScrcpyZipUrl -OutFile $zipPath -UseBasicParsing
        if (Test-Path $ScrcpyDir) { Remove-Item -Recurse -Force $ScrcpyDir }
        Expand-Archive -Path $zipPath -DestinationPath $ScrcpyDir
        Write-Ok "scrcpy распакован: $ScrcpyDir"
    } else {
        Write-Ok "scrcpy уже есть: $($scrcpyExe.FullName)"
    }
}

# --- 1. adb и устройство ---

Write-Step "Поиск adb"
$Adb = Find-Adb
if (-not $Adb) {
    Write-Host "adb.exe не найден. Установите Android platform-tools или укажите -AdbPath." -ForegroundColor Red
    exit 1
}
Write-Ok "adb: $Adb"

if ($InstallTools) {
    Install-Tools
}

Write-Step "Ожидание подключённого телефона (USB-кабель, отладка по USB)"
$deadline = (Get-Date).AddSeconds($WaitSeconds)
while ($true) {
    $dev = Get-ConnectedDevice
    if ($dev.Online.Count -gt 0) { break }
    if ($dev.Unauthorized.Count -gt 0) {
        Write-Warn "Телефон подключён, но не авторизован. Подтвердите на экране телефона «Разрешить отладку с этого компьютера»."
        if ($WaitSeconds -eq 0) { exit 2 }
    } else {
        Write-Host "    Телефон не найден. Подключите кабель и включите отладку по USB."
    }
    if ((Get-Date) -ge $deadline) {
        Write-Host ""
        Write-Host "Устройство не найдено. Что проверить:" -ForegroundColor Yellow
        Write-Host "  1. Кабель подключён с режимом передачи файлов (MTP), а не только зарядка."
        Write-Host "  2. В телефоне включена «Отладка по USB» (Для разработчиков)."
        Write-Host "  3. На экране подтверждено «Разрешить отладку с этого компьютера»."
        Write-Host "  4. Драйвер Samsung USB установлен (Samsung Smart Switch / USB Driver)."
        Write-Host "  Подробнее: docs\PHONE_SERVER.md"
        exit 3
    }
    Start-Sleep -Seconds 2
}

$deviceId = $dev.Online[0]
$model = (Invoke-Adb -s $deviceId shell getprop ro.product.model) -join ""
$androidVersion = (Invoke-Adb -s $deviceId shell getprop ro.build.version.release) -join ""
$abi = (Invoke-Adb -s $deviceId shell getprop ro.product.cpu.abi) -join ""
Write-Ok "Устройство: $deviceId ($model, Android $androidVersion, $abi)"

# --- 2. Termux ---

if ($InstallTermux) {
    Write-Step "Проверка/установка Termux"
    $packages = Invoke-Adb -s $deviceId shell pm list packages com.termux
    $installed = ($packages -join "`n") -match "package:com\.termux"
    if (-not $installed) {
        if (-not (Test-Path $TermuxApkPath)) {
            Write-Step "Termux APK не найден — скачиваю"
            Install-Tools
        }
        Write-Host "    Устанавливаю Termux..."
        $installOutput = Invoke-Adb -s $deviceId install -r -g $TermuxApkPath
        Write-Host ($installOutput -join "`n")
        if (($installOutput -join "`n") -notmatch "Success") {
            Write-Warn "Не удалось установить Termux автоматически. Установите APK вручную: $TermuxApkPath"
        } else {
            Write-Ok "Termux установлен"
            Write-Host "    Запускаю Termux один раз, чтобы установился bootstrap (нужен интернет на телефоне)..."
            Invoke-Adb -s $deviceId shell monkey -p com.termux -c android.intent.category.LAUNCHER 1 | Out-Null
            Start-Sleep -Seconds 6
        }
    } else {
        Write-Ok "Termux уже установлен"
    }
}

# --- 3. Настройки телефона для стабильной работы сервера ---

if ($ConfigurePhone) {
    Write-Step "Настройка телефона (фон, батарея, стабильность Termux)"
    $settings = @(
        @("shell", "settings", "put", "global", "stay_on_while_plugged_in", "7"),
        @("shell", "dumpsys", "deviceidle", "whitelist", "+com.termux"),
        @("shell", "cmd", "appops", "set", "com.termux", "RUN_ANY_IN_BACKGROUND", "allow"),
        @("shell", "settings", "put", "global", "settings_enable_monitor_phantom_procs", "false"),
        @("shell", "pm", "grant", "com.termux", "android.permission.READ_EXTERNAL_STORAGE"),
        @("shell", "pm", "grant", "com.termux", "android.permission.WRITE_EXTERNAL_STORAGE")
    )
    foreach ($s in $settings) {
        $out = Invoke-Adb -s $deviceId @s
        if ($LASTEXITCODE -eq 0) { Write-Ok "$($s -join ' ')" }
        else { Write-Warn "Пропущено (не критично): $($s -join ' ') $($out -join ' ')" }
    }
    # Android 12+: ослабить убийцу фантомных процессов (может быть недоступно на Samsung)
    $phantomOut = Invoke-Adb -s $deviceId shell "device_config put activity_manager max_phantom_processes 2147483647"
    if ($LASTEXITCODE -eq 0) { Write-Ok "max_phantom_processes = max" }
    # Опционально: отключить оптимизацию батареи для Termux через настройки приложения
    Invoke-Adb -s $deviceId shell cmd deviceidle whitelist +com.termux | Out-Null
}

# --- 4. Копирование сервера на телефон ---

if (-not $NoPushServer) {
    Write-Step "Копирование сервера на телефон ($ServerRemoteDir)"
    $serverFile = Join-Path $ServerDir "rockarea_server.py"
    $startScript = Join-Path $PhoneDir "start_rockarea_server.sh"
    if (-not (Test-Path $serverFile)) {
        Write-Host "Не найден $serverFile" -ForegroundColor Red
        exit 1
    }
    Invoke-Adb -s $deviceId shell mkdir -p $ServerRemoteDir | Out-Null
    $pushOut = Invoke-Adb -s $deviceId push $serverFile "$ServerRemoteDir/rockarea_server.py"
    Write-Host ($pushOut -join "`n")
    if (Test-Path $startScript) {
        $pushOut2 = Invoke-Adb -s $deviceId push $startScript "$ServerRemoteDir/start_rockarea_server.sh"
        Write-Host ($pushOut2 -join "`n")
    }
    Write-Ok "Файлы сервера скопированы на телефон"
}

# --- 5. Проброс порта через USB ---

if ($ForwardPort) {
    Write-Step "Проброс порта tcp:$Port через USB (adb forward)"
    $forwardOut = Invoke-Adb -s $deviceId forward "tcp:$Port" "tcp:$Port"
    Write-Host ($forwardOut -join "`n")
    Write-Ok "http://127.0.0.1:$Port на ПК ведёт на порт $Port телефона"

    try {
        $health = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/api/health" -TimeoutSec 4
        Write-Ok "Сервер отвечает: $($health.name) $($health.version), пользователей: $($health.usersCount)"
    } catch {
        Write-Warn "Сервер пока не отвечает на http://127.0.0.1:$Port/api/health — его нужно впервые запустить в Termux (см. ниже)."
    }
}

if ($LaunchScrcpy) {
    Write-Step "Запуск scrcpy (окно экрана телефона на ПК)"
    $scrcpyExe = Get-ChildItem -Path $ScrcpyDir -Recurse -Filter "scrcpy.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($scrcpyExe) {
        Start-Process -FilePath $scrcpyExe.FullName
        Write-Ok "scrcpy запущен"
    } elseif (Get-Command scrcpy.exe -ErrorAction SilentlyContinue) {
        Start-Process -FilePath "scrcpy.exe"
        Write-Ok "scrcpy запущен"
    } else {
        Write-Warn "scrcpy не найден. Запустите скрипт с -InstallTools."
    }
}

# --- 6. Что сделать один раз в Termux ---

Write-Host ""
Write-Host "================ Что сделать один раз в Termux на телефоне ================" -ForegroundColor Cyan
Write-Host "Откройте Termux (через scrcpy или экран телефона) и выполните:"
Write-Host ""
Write-Host "  pkg update -y" -ForegroundColor White
Write-Host "  pkg install -y python" -ForegroundColor White
Write-Host "  cp -r $ServerRemoteDir ~/rockarea-server" -ForegroundColor White
Write-Host "  cd ~/rockarea-server" -ForegroundColor White
Write-Host "  python rockarea_server.py --host 0.0.0.0 --port $Port --db ~/rockarea-server/rockarea.db" -ForegroundColor White
Write-Host ""
Write-Host "Если Termux не видит /sdcard, выполните в Termux: termux-setup-storage (и разрешите доступ)."
Write-Host "После запуска проверьте с ПК: http://127.0.0.1:$Port/api/health"
Write-Host "Автозапуск: скопируйте start_rockarea_server.sh в ~/.termux/boot/start_rockarea.sh (нужно приложение Termux:Boot)."
Write-Host "Адрес сервера в приложении RockArea на телефоне: http://127.0.0.1:$Port"
Write-Host "Адрес сервера в приложении RockArea на ПК (кабель):   http://127.0.0.1:$Port"
Write-Host "Адрес сервера для других устройств по Wi-Fi:          http://<IP_телефона>:$Port"
Write-Host "==========================================================================" -ForegroundColor Cyan
