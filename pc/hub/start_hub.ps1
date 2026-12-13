# 帶起電腦中繼：每台呼吸器一個 worker ＋ 一個 server。已在跑的不重複開（看門狗可每幾分鐘呼叫一次）。
# 機器清單在 <HubDir>\machines.txt，每行「序號尾數,名字,配對檔完整路徑」（這個檔只在本機，不進 git）。
# 用法：powershell -ExecutionPolicy Bypass -File start_hub.ps1
param([string]$HubDir = "C:\Users\Kevin\Resmed呼吸器\cpap_ble\hub", [string]$NightDir = "C:\Users\Kevin\OneDrive\睡眠守護")

$ErrorActionPreference = 'Stop'
$state = Join-Path $HubDir 'state'
$logs = Join-Path $HubDir 'logs'
foreach ($d in @($HubDir, $state, $logs)) { if (-not (Test-Path $d)) { New-Item -ItemType Directory -Force $d | Out-Null } }

$list = Join-Path $HubDir 'machines.txt'
if (-not (Test-Path $list)) { "找不到 $list（每行：序號尾數,名字,配對檔完整路徑）"; exit 1 }

# 用命令列找已在跑的程式（含 -Match <序號> 才算同一台）。
$running = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" | ForEach-Object { $_.CommandLine })
function Test-Running([string]$needle) { @($running | Where-Object { $_ -and $_.Contains($needle) }).Count -gt 0 }

function Start-Hidden([string]$script, [string[]]$argList, [string]$log) {
    $all = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PSScriptRoot $script)) + $argList
    $quoted = $all | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }
    Start-Process powershell.exe -ArgumentList $quoted -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError ($log + '.err') | Out-Null
}

foreach ($line in (Get-Content -Encoding UTF8 $list)) {
    if (-not $line.Trim() -or $line.Trim().StartsWith('#')) { continue }
    $f = $line.Split(',')
    if ($f.Count -lt 3) { "略過格式不對的一行：$line"; continue }
    $tag = $f[0].Trim(); $name = $f[1].Trim(); $pair = $f[2].Trim()
    if (Test-Running "cpap_hub_worker.ps1 -Match $tag") { "worker $tag 已在跑"; continue }
    Start-Hidden 'cpap_hub_worker.ps1' @('-Match', $tag, '-PairFile', $pair, '-Name', $name, '-StateDir', $state, '-NightDir', $NightDir) (Join-Path $logs "worker_$tag.log")
    "已啟動 worker $tag"
}
if (Test-Running 'cpap_hub_server.ps1') { "server 已在跑" }
else {
    Start-Hidden 'cpap_hub_server.ps1' @('-HubDir', $HubDir) (Join-Path $logs 'server.log')
    "已啟動 server"
}
