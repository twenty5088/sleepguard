# 電腦中繼 server：合併 worker 狀態檔 → 加密 HTTP（埠 8765）＋ Cloudflare 臨時通道 ＋ 把位址加密寫進 Gist。
# 設定（密碼、GitHub 金鑰、Gist ID）由 hub_setup.ps1 用 DPAPI 加密存放，只有這個 Windows 帳號解得開。
# 用法（由 start_hub.ps1 帶起）：
#   powershell -ExecutionPolicy Bypass -File cpap_hub_server.ps1 -HubDir <資料夾>
param([string]$HubDir = "C:\Users\Kevin\Resmed呼吸器\cpap_ble\hub")

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$cs = @('HubCrypto.cs', 'HubServer.cs') | ForEach-Object { Join-Path $PSScriptRoot $_ }
Add-Type -Path $cs -ReferencedAssemblies 'System.Web.Extensions', 'System.Security'

$secrets = Join-Path $HubDir 'hub_secrets.dat'
if (-not (Test-Path $secrets)) { "找不到設定，請先執行 hub_setup.ps1"; exit 1 }
[HubServer]::Run($secrets, (Join-Path $HubDir 'state'), (Join-Path $HubDir 'cloudflared-sleep.exe'))
