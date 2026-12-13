# 電腦中繼自我檢查（離線、不連呼吸器、不連網路）
# 用法：powershell -ExecutionPolicy Bypass -File hub_selftest.ps1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$cs = @('HubCrypto.cs', 'HubServer.cs') | ForEach-Object { Join-Path $here $_ } | Where-Object { Test-Path $_ }
Add-Type -Path $cs -ReferencedAssemblies 'System.Web.Extensions', 'System.Security'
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
    Check 'canon: machine long names map to stream ids' ([NightCsv]::Canon('MaskPressure-TwoSecond') -eq '_MKF' -and [NightCsv]::Canon('Leak') -eq '_LKF' -and [NightCsv]::Canon('_RR2') -eq '_RR2' -and [NightCsv]::Canon('TidalVolume') -eq '_TD2' -and [NightCsv]::Canon('MinVent.2s') -eq '_MV2' -and [NightCsv]::Canon('Other') -eq 'Other')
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
    $names = @('20261213-2310-100001.csv', '20261213-2300-100001.csv', '20261212-2300-100001.csv', '20261213-2305-100002.csv', 'x.csv')
    Check 'restart resumes same night file' ([NightCsv]::Resume($names, (New-Object DateTime 2026, 12, 14, 2, 0, 0), '100001') -eq '20261213-2300-100001')
    Check 'restart next night starts fresh' ($null -eq [NightCsv]::Resume($names, (New-Object DateTime 2026, 12, 14, 22, 0, 0), '100001'))
}

# ===== worker 能編譯、白名單不含配對（Task 7）=====
$wk = Join-Path $here 'cpap_hub_worker.ps1'
if (Test-Path $wk) {
    $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $wk -CompileOnly 2>&1 | Out-String
    Check 'worker compiles' ($LASTEXITCODE -eq 0)
    $wsrc = [IO.File]::ReadAllText($wk)
    Check 'worker cannot pair' (-not ($wsrc -match '\{ "StartKeyExchange"') -and -not ($wsrc -match '\{ "Set"'))
} else { Check 'worker exists' $false }

# ===== server（Task 8）：虛構序號 100001／100002、虛構數值 =====
$hasSrv = ([System.Management.Automation.PSTypeName]'HubServer').Type -ne $null
Check 'HubServer loaded' $hasSrv
if ($hasSrv) {
    $k = [HubCrypto]::DeriveKeys('test-pass')
    $dir = Join-Path ([IO.Path]::GetTempPath()) ('hubtest_' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory $dir | Out-Null
    $now = 1765600000.0
    $p = '{"data":[{"_MKF":[8.0]}],"intervalMs":2000}'
    [IO.File]::WriteAllText((Join-Path $dir 'state_100001.json'), ('{"tag":"100001","name":"A","status":"streaming","statusText":"ok","updated":' + ($now - 1) + ',"batches":[{"t":' + ($now - 30) + ',"params":' + $p + '},{"t":' + ($now - 2) + ',"params":' + $p + '}],"report":{"result":{"_OUD":372},"readAt":' + ($now - 600) + '}}'))
    [IO.File]::WriteAllText((Join-Path $dir 'state_100002.json'), ('{"tag":"100002","name":"B","status":"streaming","statusText":"ok","updated":' + ($now - 30) + ',"batches":[{"t":' + ($now - 31) + ',"params":' + $p + '}],"report":null}'))
    [IO.File]::WriteAllText((Join-Path $dir 'state_bad.json'), '{not json')
    function Open-Reply($r) { [HubCrypto]::Open($k, $r.Body) | ConvertFrom-Json }
    $r = [HubServer]::Handle('GET /v1/state?since=0 HTTP/1.1', $k, $dir, $now)
    Check 'state 200' ($r.Code -eq 200)
    $j = Open-Reply $r
    $a = $j.machines | Where-Object { $_.tag -eq '100001' }
    $b = $j.machines | Where-Object { $_.tag -eq '100002' }
    Check 'state has two machines, bad file skipped' ($j.v -eq 1 -and $j.now -eq $now -and @($j.machines).Count -eq 2)
    Check 'fresh machine keeps batches and report' (@($a.batches).Count -eq 2 -and $a.status -eq 'streaming' -and $a.report.result._OUD -eq 372 -and $a.batches[0].params.data[0]._MKF[0] -eq 8)
    Check 'stale machine is offline without batches' ($b.status -eq 'offline' -and @($b.batches).Count -eq 0 -and $b.statusText -ne 'ok')
    $j2 = Open-Reply ([HubServer]::Handle('GET /v1/state?since=' + ($now - 10) + ' HTTP/1.1', $k, $dir, $now))
    [IO.File]::WriteAllText((Join-Path $dir 'state_100003.json'), ('{"tag":"100003","name":"C","status":"streaming","statusText":"ok","updated":' + ($now + 3600) + ',"batches":[{"t":' + ($now + 3599) + ',"params":' + $p + '}],"report":null}'))
    $jf = Open-Reply ([HubServer]::Handle('GET /v1/state?since=0 HTTP/1.1', $k, $dir, $now))
    $cf = $jf.machines | Where-Object { $_.tag -eq '100003' }
    Check 'clock went back: future-stamped state is offline' ($cf.status -eq 'offline' -and @($cf.batches).Count -eq 0)
    Remove-Item (Join-Path $dir 'state_100003.json')
    Check 'since filters batches' (@(($j2.machines | Where-Object { $_.tag -eq '100001' }).batches).Count -eq 1)
    $j3 = Open-Reply ([HubServer]::Handle('GET /v1/state?since=abc HTTP/1.1', $k, $dir, $now))
    Check 'bad since means 0' (@(($j3.machines | Where-Object { $_.tag -eq '100001' }).batches).Count -eq 2)
    $pg = [HubServer]::Handle('GET /v1/ping HTTP/1.1', $k, $dir, $now)
    Check 'ping' ($pg.Code -eq 200 -and (Open-Reply $pg).v -eq 1)
    Check 'unknown path 404' ([HubServer]::Handle('GET /x HTTP/1.1', $k, $dir, $now).Code -eq 404 -and [HubServer]::Handle('POST /v1/ping HTTP/1.1', $k, $dir, $now).Code -eq 404 -and [HubServer]::Handle('', $k, $dir, $now).Code -eq 404)
    $g = [HubServer]::GistContent($k, 'https://abc.trycloudflare.com', 'http://192.168.0.9:8765', $now) | ConvertFrom-Json
    $loc = [HubCrypto]::Open($k, $g.box) | ConvertFrom-Json
    Check 'gist content format' ($g.v -eq 1 -and $loc.tunnel -eq 'https://abc.trycloudflare.com' -and $loc.lan -eq 'http://192.168.0.9:8765' -and $loc.at -eq $now)
    Check 'tunnel url parse' ([HubServer]::ParseTunnel('2026-12-13T10:00:00Z INF |  https://abc-def-12.trycloudflare.com   |') -eq 'https://abc-def-12.trycloudflare.com' -and $null -eq [HubServer]::ParseTunnel('INF Starting tunnel'))
    $port = [HubServer]::Listen([Net.IPAddress]::Loopback, 0, $k, $dir)
    $wc = New-Object Net.WebClient
    $live = [HubCrypto]::Open($k, $wc.DownloadString("http://127.0.0.1:$port/v1/state?since=0")) | ConvertFrom-Json
    Check 'real HTTP state' (@($live.machines).Count -eq 2)
    $code = 0
    try { $wc.DownloadString("http://127.0.0.1:$port/nope") | Out-Null } catch [Net.WebException] { $code = [int]$_.Exception.Response.StatusCode }
    Check 'real HTTP 404' ($code -eq 404)
    Remove-Item -Recurse -Force $dir
}

# ===== 所有腳本語法正確（Task 8）=====
foreach ($ps in @('cpap_hub_worker.ps1', 'cpap_hub_server.ps1', 'hub_setup.ps1', 'start_hub.ps1')) {
    $f = Join-Path $here $ps
    $errs = $null
    if (Test-Path $f) { [void][System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$null, [ref]$errs) }
    Check "parse $ps" ((Test-Path $f) -and -not $errs)
}

Write-Host "VECTOR password=test-pass iv=000102030405060708090a0b0c0d0e0f json=$json box=$box"
if ($fail -eq 0) { Write-Host '全部通過' } else { Write-Host "失敗 $fail 項"; exit 1 }
