<#
.SYNOPSIS
    Автоматическая настройка split tunneling для hidemy.name VPN 3.0:
    через VPN идёт только Telegram, остальной трафик — напрямую.

.DESCRIPTION
    Выполняет шаги из инструкции docs/telegram-vpn-split-tunnel-guide.md:
      1. находит user.config и правит его (Autoconnect, MinimizeOnConnect,
         OpenVpnConfigFileNamesJson без ведущего пробела, CIDR-списки Telegram);
      2. патчит шаблон OpenVPN (убирает redirect-gateway def1, добавляет маршруты
         только для подсетей Telegram, берёт ca/cert/key в кавычки);
      3. создаёт копии сертификатов с пробелом в имени (обход бага приложения);
      4. регистрирует задачу автозапуска при входе в систему от имени администратора.

    Запускать от имени администратора (при необходимости скрипт перезапустится сам).

.PARAMETER Code
    Код сертификата (например 1234567890123). Если не задан — определяется
    автоматически из user.config / рабочего каталога.

.PARAMETER User
    Логин для задачи автозапуска. По умолчанию — текущий пользователь.

.PARAMETER Uninstall
    Откатить настройку: удалить задачу автозапуска, восстановить шаблон OpenVPN
    и user.config из резервных копий (VPN 3.0 снова перекрывает весь интернет).

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\telegram-vpn-split-tunnel-setup.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\telegram-vpn-split-tunnel-setup.ps1 -Uninstall
#>
[CmdletBinding()]
param(
    [string]$Code = '',
    [string]$User = $env:USERNAME,
    [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'

# --- права администратора -------------------------------------------------
$identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$isAdmin   = (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host 'Требуются права администратора. Перезапуск от имени администратора...' -ForegroundColor Yellow
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    if ($Code)     { $argList += @('-Code', $Code) }
    if ($User)     { $argList += @('-User', $User) }
    if ($Uninstall){ $argList += '-Uninstall' }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    exit
}

# --- пути -----------------------------------------------------------------
$appExe   = 'C:\Program Files\hidemy.name VPN 3.0\hidemy.name VPN 3.0.exe'
$appDir   = 'C:\Program Files\hidemy.name VPN 3.0'
$taskName = 'hidemy.name VPN 3.0 AutoStart'

# подсети Telegram (IPv4)
$telegramCidrs = @(
    '91.108.4.0/22','91.108.8.0/22','91.108.12.0/22','91.108.16.0/22',
    '91.108.20.0/22','91.108.56.0/22','91.105.192.0/23','149.154.160.0/20','185.76.151.0/24'
)
# CIDR -> маска для route
$cidrMask = @{
    '91.108.4.0/22'    = '255.255.252.0'; '91.108.8.0/22'   = '255.255.252.0'
    '91.108.12.0/22'   = '255.255.252.0'; '91.108.16.0/22'  = '255.255.252.0'
    '91.108.20.0/22'   = '255.255.252.0'; '91.108.56.0/22'  = '255.255.252.0'
    '91.105.192.0/23'  = '255.255.254.0'; '149.154.160.0/20'= '255.255.240.0'
    '185.76.151.0/24'  = '255.255.255.0'
}

# --- поиск user.config -----------------------------------------------------
$userConfig = Get-ChildItem "$env:LOCALAPPDATA\hidemy.name_VPN_3.0" -Recurse -Filter 'user.config' -ErrorAction SilentlyContinue |
    Select-Object -First 1
if (-not $userConfig) {
    Write-Host 'ERROR: не найден user.config. Сначала запустите VPN 3.0 и авторизуйтесь.' -ForegroundColor Red
    exit 1
}
Write-Host "user.config: $($userConfig.FullName)"

# --- поиск рабочего каталога и кода ---------------------------------------
$workDir = Get-ChildItem 'C:\ProgramData\hidemy.name VPN 3.0' -Directory -ErrorAction SilentlyContinue |
    Where-Object { Test-Path (Join-Path $_.FullName 'in_ca.crt') } |
    Sort-Object Name -Descending | Select-Object -First 1
if (-not $workDir) {
    Write-Host 'ERROR: не найден рабочий каталог VPN 3.0 (C:\ProgramData\hidemy.name VPN 3.0\v*). Сначала подключитесь один раз.' -ForegroundColor Red
    exit 1
}
Write-Host "рабочий каталог: $($workDir.FullName)"

if (-not $Code) {
    # код из user.config (ключ OpenVpnConfigFileNamesJson) или из имени файла in_<КОД>.crt
    $cfgText = Get-Content -LiteralPath $userConfig.FullName -Raw
    if ($cfgText -match '"\s*(\d{6,})"\s*:') { $Code = $Matches[1] }
    if (-not $Code) {
        $certFile = Get-ChildItem $workDir.FullName -Filter 'in_*.crt' -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notmatch '^in_ca' } | Select-Object -First 1
        if ($certFile -and $certFile.Name -match '^in_?\s*(\d{6,})\.crt$') { $Code = $Matches[1] }
    }
}
if (-not $Code) {
    Write-Host 'ERROR: не удалось определить код сертификата. Укажите его: -Code <КОД>' -ForegroundColor Red
    exit 1
}
Write-Host "код сертификата: $Code"

# --- остановка VPN 3.0 -----------------------------------------------------
Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'hidemy\.name VPN 3\.0' } | ForEach-Object {
    try { Stop-Process -Id $_.Id -Force -ErrorAction Stop; Write-Host "остановлен VPN 3.0 (PID=$($_.Id))" } catch { Write-Host "не удалось остановить: $($_.Exception.Message)" }
}
Start-Sleep -Seconds 3

# --- откат -----------------------------------------------------------------
if ($Uninstall) {
    Write-Host '=== ОТКАТ НАСТРОЙКИ ===' -ForegroundColor Yellow
    # задача автозапуска
    if (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
        Write-Host "задача '$taskName' удалена"
    }
    # шаблон OpenVPN
    $tpl = Join-Path $appDir 'OpenVPN\template_config.ovpn'
    $tplBak = Join-Path $appDir 'OpenVPN\template_config.ovpn.bak'
    if ((Test-Path -LiteralPath $tplBak) -and (Test-Path -LiteralPath $tpl)) {
        Copy-Item -LiteralPath $tplBak -Destination $tpl -Force
        Write-Host 'шаблон OpenVPN восстановлен из копии'
    }
    # user.config
    $cfgBak = "$($userConfig.FullName).bak"
    if (Test-Path -LiteralPath $cfgBak) {
        Copy-Item -LiteralPath $cfgBak -Destination $userConfig.FullName -Force
        Write-Host 'user.config восстановлен из копии'
    }
    Write-Host 'Готово. VPN 3.0 снова перекрывает весь интернет (нужно убрать redirect-gateway из шаблона, если копии нет).' -ForegroundColor Green
    exit 0
}

# --- правка user.config ----------------------------------------------------
$cfgPath = $userConfig.FullName
$cfgText = Get-Content -LiteralPath $cfgPath -Raw

# резервная копия (один раз)
$cfgBak = "$cfgPath.bak"
if (-not (Test-Path -LiteralPath $cfgBak)) {
    Copy-Item -LiteralPath $cfgPath -Destination $cfgBak -Force
    Write-Host 'создана копия user.config'
}

# Autoconnect = 1
$cfgText = $cfgText -replace '(<setting name="Autoconnect"[^>]*>\s*<value>)[^<]*(</value>)', '$1 1 $2'

# MinimizeOnConnect = True (добавить, если нет)
if ($cfgText -notmatch 'name="MinimizeOnConnect"') {
    $block = "            <setting name=""MinimizeOnConnect"" serializeAs=""String"">`r`n                <value>True</value>`r`n            </setting>`r`n"
    $cfgText = $cfgText -replace '(?m)^(    </hidemy\.name_VPN\.Properties\.Settings>)', ($block + '$1')
}

# OpenVpnConfigFileNamesJson: убрать ведущий пробел в ключе
$cfgText = $cfgText -replace '(?<=<setting name="OpenVpnConfigFileNamesJson"[^>]*>\s*<value>)\{\s+"', '{"'

# SplitTunnelIpAddressesJson / SplitTunnelIpIncludeMode / SplitTunnelAppPathsJson
$jsonList = ($telegramCidrs | ForEach-Object { "`"$_`"" }) -join ','
if ($cfgText -notmatch 'name="SplitTunnelIpAddressesJson"') {
    $block = @"
            <setting name="SplitTunnelIpAddressesJson" serializeAs="String">
                <value>[$jsonList]</value>
            </setting>
            <setting name="SplitTunnelIpIncludeMode" serializeAs="String">
                <value>True</value>
            </setting>
            <setting name="SplitTunnelAppPathsJson" serializeAs="String">
                <value>[]</value>
            </setting>
"@
    $cfgText = $cfgText -replace '(?m)^(    </hidemy\.name_VPN\.Properties\.Settings>)', ($block + "`r`n" + '$1')
}

Set-Content -LiteralPath $cfgPath -Value $cfgText -Encoding UTF8 -NoNewline
Write-Host 'user.config обновлён'

# --- патч шаблона OpenVPN --------------------------------------------------
$tpl = Join-Path $appDir 'OpenVPN\template_config.ovpn'
if (-not (Test-Path -LiteralPath $tpl)) {
    Write-Host "ERROR: шаблон не найден: $tpl" -ForegroundColor Red
    exit 1
}
$tplBak = "$tpl.bak"
if (-not (Test-Path -LiteralPath $tplBak)) {
    Copy-Item -LiteralPath $tpl -Destination $tplBak -Force
    Write-Host 'создана копия шаблона OpenVPN'
}

$tplText = Get-Content -LiteralPath $tpl -Raw

$routeBlock = @"
#split tunneling: do not redirect the default gateway, route only Telegram CIDRs through VPN
pull-filter ignore "redirect-gateway"
"@
foreach ($cidr in $telegramCidrs) {
    $routeBlock += "`r`nroute $cidr $($cidrMask[$cidr]) vpn_gateway"
}

# заменяем блок redirect-gateway на маршруты Telegram
if ($tplText -match "(?m)^#remove to use your ISP's gateway\r?\nredirect-gateway def1\r?\n") {
    $tplText = $tplText -replace "(?m)^#remove to use your ISP's gateway\r?\nredirect-gateway def1\r?\n", $routeBlock + "`r`n"
} elseif ($tplText -match '(?m)^redirect-gateway def1\r?\n') {
    $tplText = $tplText -replace '(?m)^redirect-gateway def1\r?\n', $routeBlock + "`r`n"
} else {
    Write-Host 'WARN: блок redirect-gateway в шаблоне не найден (возможно, уже удалён)' -ForegroundColor Yellow
}

# кавычки для ca/cert/key
$tplText = $tplText -replace '(?m)^ca in_ca\.crt\s*$', 'ca "in_ca.crt"'
$tplText = $tplText -replace '(?m)^cert in_%CODE%\.crt\s*$', 'cert "in_%CODE%.crt"'
$tplText = $tplText -replace '(?m)^key in_%CODE%\.key\s*$', 'key "in_%CODE%.key"'

Set-Content -LiteralPath $tpl -Value $tplText -Encoding UTF8 -NoNewline
Write-Host 'шаблон OpenVPN обновлён'

# --- копии сертификатов с пробелом -----------------------------------------
$srcCrt = Join-Path $workDir.FullName "in_$Code.crt"
$srcKey = Join-Path $workDir.FullName "in_$Code.key"
if (Test-Path -LiteralPath $srcCrt) {
    Copy-Item -LiteralPath $srcCrt -Destination (Join-Path $workDir.FullName "in_ $Code.crt") -Force
    Write-Host 'создана копия сертификата с пробелом (crt)'
}
if (Test-Path -LiteralPath $srcKey) {
    Copy-Item -LiteralPath $srcKey -Destination (Join-Path $workDir.FullName "in_ $Code.key") -Force
    Write-Host 'создана копия сертификата с пробелом (key)'
}

# --- задача автозапуска ----------------------------------------------------
$action    = New-ScheduledTaskAction -Execute $appExe -WorkingDirectory $appDir
$trigger   = New-ScheduledTaskTrigger -AtLogOn -User $User
$principal = New-ScheduledTaskPrincipal -UserId $User -LogonType Interactive -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 0)
Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
Write-Host "задача автоза '$taskName' зарегистрирована"

# --- запуск и проверка -----------------------------------------------------
Write-Host '=== запуск VPN 3.0 ===' -ForegroundColor Cyan
Start-Process -FilePath $appExe -WorkingDirectory $appDir
Start-Sleep -Seconds 35

Write-Host '=== маршруты ===' -ForegroundColor Cyan
& route.exe print -4 | Select-String '0\.0\.0\.0|128\.0\.0\.0|91\.108|91\.105|149\.154|185\.76' | ForEach-Object { Write-Host ("  " + $_.Line.Trim()) }

Write-Host '=== проверка маршрутов ===' -ForegroundColor Cyan
foreach ($ip in @('8.8.8.8', '149.154.167.50', '91.108.4.1')) {
    $r = Find-NetRoute -RemoteIPAddress $ip -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($r) { Write-Host ("  $ip -> " + $r.InterfaceAlias + " (src " + $r.IPAddress + ")") } else { Write-Host ("  $ip -> нет маршрута") }
}

Write-Host '=== внешний IP ===' -ForegroundColor Cyan
try {
    $ip = Invoke-RestMethod -Uri 'https://api.ipify.org?format=json' -TimeoutSec 15
    Write-Host ("  внешний IP: " + $ip.ip + " (должен быть реальным, не VPN)")
} catch {
    Write-Host "  проверка IP не удалась: $($_.Exception.Message)" -ForegroundColor Yellow
}

Write-Host 'Готово. Telegram пойдёт через VPN, остальной трафик — напрямую.' -ForegroundColor Green
