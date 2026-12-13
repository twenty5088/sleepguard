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

Write-Host "VECTOR password=test-pass iv=000102030405060708090a0b0c0d0e0f json=$json box=$box"
if ($fail -eq 0) { Write-Host '全部通過' } else { Write-Host "失敗 $fail 項"; exit 1 }
