# 電腦中繼設定：由 Kevin 自己執行，輸入密碼、GitHub 金鑰與 Gist ID。
# 這些內容只用 Windows DPAPI 加密存在 <HubDir>\hub_secrets.dat（只有這個 Windows 帳號解得開），不顯示在畫面、不寫進任何記錄。
# 手機 App 要輸入「同一組密碼」與「同一個 Gist ID」。GitHub 金鑰只放電腦（手機讀 Gist 不需要金鑰）。
# 用法：powershell -ExecutionPolicy Bypass -File hub_setup.ps1
param([string]$HubDir = "C:\Users\Kevin\Resmed呼吸器\cpap_ble\hub")

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Security
Add-Type -AssemblyName System.Web.Extensions

function Read-Secret([string]$prompt) {
    $s = Read-Host -AsSecureString $prompt
    $p = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($p) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($p) }
}

"電腦中繼設定（輸入的內容不會顯示）"
while ($true) {
    $pw = Read-Secret "設定密碼（至少 10 個字，手機要輸入同一組）"
    if ($pw.Length -lt 10) { "太短，請至少 10 個字。"; continue }
    $pw2 = Read-Secret "再輸入一次密碼"
    if ($pw -ne $pw2) { "兩次不一樣，請重來。"; continue }
    break
}
$token = Read-Secret "GitHub 金鑰（只要 gist 權限；不使用外網可直接按 Enter）"
$gist = (Read-Host "Gist ID（網址最後那串英數字；不使用外網可直接按 Enter）").Trim()

if (-not (Test-Path $HubDir)) { New-Item -ItemType Directory -Force $HubDir | Out-Null }
$json = (New-Object Web.Script.Serialization.JavaScriptSerializer).Serialize(@{ password = $pw; token = $token.Trim(); gist = $gist })
$enc = [Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($json), $null, 'CurrentUser')
[IO.File]::WriteAllBytes((Join-Path $HubDir 'hub_secrets.dat'), $enc)
$pw = $null; $pw2 = $null; $token = $null; $json = $null
"已加密儲存。接著執行 start_hub.ps1（或等看門狗帶起）。"
