# 電腦中繼自我檢查（離線、不連呼吸器、不連網路）
# 用法：powershell -ExecutionPolicy Bypass -File hub_selftest.ps1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $here 'HubCrypto.cs'))) -Language CSharp
$fail = 0
function Check([string]$name, [bool]$ok) { if ($ok) { Write-Host "OK  $name" } else { Write-Host "NG  $name"; $script:fail++ } }
function Hex([byte[]]$b) { ($b | ForEach-Object { $_.ToString('x2') }) -join '' }

# PBKDF2-HMAC-SHA256 RFC 7914 向量
Check 'pbkdf2 c=1' ((Hex ([HubCrypto]::Pbkdf2('password', 'salt', 1, 32))) -eq '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b')
Check 'pbkdf2 c=2' ((Hex ([HubCrypto]::Pbkdf2('password', 'salt', 2, 32))) -eq 'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43')

$keys = [HubCrypto]::DeriveKeys('test-pass')
Check 'keys 64 bytes' ($keys.Length -eq 64)
$iv = [byte[]](0..15)
$json = '{"v":1,"now":1.5}'
$box = [HubCrypto]::Seal($keys, $json, $iv)
Check 'round trip' ([HubCrypto]::Open($keys, $box) -eq $json)
Check 'random iv differs' ([HubCrypto]::Seal($keys, $json, $null) -ne $box)
$raw = [Convert]::FromBase64String($box); $raw[25] = $raw[25] -bxor 1
$tampered = [Convert]::ToBase64String($raw)
$authFail = $false; try { [void][HubCrypto]::Open($keys, $tampered) } catch { $authFail = $_.Exception.InnerException -is [HubAuthException] -or $_.Exception -is [HubAuthException] }
Check 'tamper is auth failure' $authFail
$wrong = $false; try { [void][HubCrypto]::Open([HubCrypto]::DeriveKeys('other'), $box) } catch { $wrong = $_.Exception.InnerException -is [HubAuthException] -or $_.Exception -is [HubAuthException] }
Check 'wrong password is auth failure' $wrong
$utf = [HubCrypto]::Seal($keys, '{"name":"太太"}', $iv)
Check 'utf8 round trip' ([HubCrypto]::Open($keys, $utf) -eq '{"name":"太太"}')

# ===== 夜間 CSV（Task 7）=====
if (Test-Path (Join-Path $here 'NightCsv.cs')) { Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $here 'NightCsv.cs'))) -Language CSharp }
$hasCsv = ([System.Management.Automation.PSTypeName]'NightCsv').Type -ne $null
Check 'NightCsv loaded' $hasCsv
if ($hasCsv) {
    Check 'csv header' ([NightCsv]::Header -eq 'time,spo2,hr,motion,state,watts,event,pressure,leak,rr,tv,mv')
    $t = New-Object DateTime 2026, 12, 13, 23, 0, 4
    $row = [NightCsv]::Row($t, 8.2, 0.123456, $null, 0.5, 14.0)
    Check 'csv row' ($row -eq '2026-12-13T23:00:04+08:00,,,,,,,8.2,0.123,,0.5,14')
    Check 'trim3 rounding' ([NightCsv]::Trim3(-0.0005) -eq '-0.001' -and [NightCsv]::Trim3(8.46) -eq '8.46' -and [NightCsv]::Trim3(0.125) -eq '0.125')
    $cur = $null
    Check 'standby opens nothing' ($null -eq [NightCsv]::FileFor((New-Object DateTime 2026, 12, 13, 22, 50, 0), '100001', 0.2, [ref]$cur))
    Check 'therapy opens file' ([NightCsv]::FileFor((New-Object DateTime 2026, 12, 13, 23, 0, 0), '100001', 8.0, [ref]$cur) -eq '20261213-2300-100001')
    Check 'mask off same night' ([NightCsv]::FileFor((New-Object DateTime 2026, 12, 14, 1, 30, 0), '100001', 0.0, [ref]$cur) -eq '20261213-2300-100001')
    Check 'mask on again same night' ([NightCsv]::FileFor((New-Object DateTime 2026, 12, 14, 1, 40, 0), '100001', 9.0, [ref]$cur) -eq '20261213-2300-100001')
    Check 'next noon standby closes' ($null -eq [NightCsv]::FileFor((New-Object DateTime 2026, 12, 14, 12, 0, 1), '100001', 0.2, [ref]$cur))
    Check 'next night new file' ([NightCsv]::FileFor((New-Object DateTime 2026, 12, 14, 22, 10, 0), '100001', 7.0, [ref]$cur) -eq '20261214-2210-100001')
    $cur = $null
    Check 'after midnight start belongs to previous night' ([NightCsv]::FileFor((New-Object DateTime 2026, 12, 15, 0, 40, 0), '100002', 6.0, [ref]$cur) -eq '20261215-0040-100002')
    Check 'same night after 0040' ([NightCsv]::FileFor((New-Object DateTime 2026, 12, 15, 11, 59, 0), '100002', 0.0, [ref]$cur) -eq '20261215-0040-100002')
    Check 'below 3 cmH2O does not open' ($null -eq [NightCsv]::FileFor((New-Object DateTime 2026, 12, 15, 13, 0, 0), '100002', 2.9, [ref]$cur))
}

# ===== worker 能編譯、白名單不含配對（Task 7）=====
$wk = Join-Path $here 'cpap_hub_worker.ps1'
if (Test-Path $wk) {
    $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $wk -CompileOnly 2>&1 | Out-String
    Check 'worker compiles' ($LASTEXITCODE -eq 0)
    $wsrc = [IO.File]::ReadAllText($wk)
    Check 'worker cannot pair' (-not ($wsrc -match '\{ "StartKeyExchange"') -and -not ($wsrc -match '\{ "Set"'))
} else { Check 'worker exists' $false }

Write-Host "VECTOR password=test-pass iv=000102030405060708090a0b0c0d0e0f json=$json box=$box"
if ($fail -eq 0) { Write-Host '全部通過' } else { Write-Host "失敗 $fail 項"; exit 1 }
