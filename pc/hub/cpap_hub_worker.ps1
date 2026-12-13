# 電腦中繼 worker：一台呼吸器一個常駐程式（設計文件 docs/superpowers/specs/2026-12-13-pc-hub-design.md）。
# 用已存的配對恢復連線 → 開即時串流 → 每批寫 <StateDir>\state_<序號>.json（原子寫）＋夜間 CSV（<NightDir>）。
# 斷線自動重連（5→10→20→40→60 秒）；配對失效只標示「配對失效，請重新配對」，不自動配對。
# 安全：協定碼與指令白名單沿用 cpap_test.ps1，只放行恢復連線與讀取類指令（StartStream、Get…）。
# 協定依據：m-kozlowski/airbreak-plus（MIT）docs/as11/。
#
# 用法（由 start_hub.ps1 帶起）：
#   powershell -ExecutionPolicy Bypass -File cpap_hub_worker.ps1 -Match <序號尾數> -PairFile <配對檔完整路徑> -Name <名字> -StateDir <資料夾> -NightDir <資料夾>
#   powershell -ExecutionPolicy Bypass -File cpap_hub_worker.ps1 -CompileOnly   # 只檢查能不能編譯
param([string]$Match = "", [string]$PairFile = "", [string]$Name = "", [string]$StateDir = "", [string]$NightDir = "", [switch]$CompileOnly)

$ErrorActionPreference = 'Stop'
$wm = "$env:windir\System32\WinMetadata"
$fw = "$env:windir\Microsoft.NET\Framework64\v4.0.30319"
$facades = Get-ChildItem "${env:ProgramFiles(x86)}\Reference Assemblies\Microsoft\Framework\.NETFramework\v4.*\Facades" -Directory -ErrorAction SilentlyContinue | Sort-Object FullName | Select-Object -Last 1
$refs = @("$wm\Windows.Devices.winmd", "$wm\Windows.Foundation.winmd", "$wm\Windows.Storage.winmd")
if ($facades) { $refs += "$($facades.FullName)\System.Runtime.dll", "$($facades.FullName)\System.Threading.Tasks.dll" }
else { $refs += "$fw\System.Runtime.dll", "$fw\System.Threading.Tasks.dll" }

$src = @'
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Numerics;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.Advertisement;
using Windows.Devices.Bluetooth.GenericAttributeProfile;
using Windows.Storage.Streams;

public static class As11
{
    static readonly Guid Service = new Guid("0000fd56-0000-1000-8000-00805f9b34fb");
    static readonly Guid TxUuid = new Guid("a6220002-35f1-4b20-afae-cb089d2044aa");   // 電腦 → 機器
    static readonly Guid RxUuid = new Guid("a6220003-35f1-4b20-afae-cb089d2044aa");   // 機器 → 電腦
    const int VcidPlainTx = 0x0393, VcidPlainRx = 0x0392, VcidEncTx = 0x0397, VcidEncRx = 0x0396;

    // 安全白名單：只放行配對／恢復連線與讀取類指令。EnterTherapy、EnterStandby、Set、EraseData… 一律拒絕。
    static readonly Dictionary<string, string> Allowed = new Dictionary<string, string> {
        // worker 不配對：StartKeyExchange／ConfirmKeyExchange 不在白名單（配對請用 cpap_test.ps1 -Pair）。
        { "RequestSession", "2.0" }, { "CheckSessionIntegrity", "2.0" },
        { "GetVersion", "2.0" }, { "GetDateTime", "1.0" }, { "Get", "1.0" }, { "StartStream", "1.0" },
    };

    // 每 2 秒一筆的治療數值（PLD 組）。
    static readonly string[] StreamIds = { "_MKF", "_MKI", "_MKE", "_LKF", "_RR2", "_TD2", "_MV2", "_IE2", "_SNI", "_FFL", "_INT" };
    static readonly Dictionary<string, string> Labels = new Dictionary<string, string> {
        { "MaskPressure-TwoSecond", "面罩壓" }, { "_MKF", "面罩壓" },
        { "InspiratoryPressure-TwoSecond", "吸氣壓" }, { "_MKI", "吸氣壓" },
        { "ExpiratoryPressure-TwoSecond", "吐氣壓" }, { "_MKE", "吐氣壓" },
        { "Leak", "漏氣" }, { "_LKF", "漏氣" },
        { "_RR2", "呼吸頻率" }, { "_TD2", "潮氣量" }, { "_MV2", "分鐘通氣" }, { "_IE2", "吸吐比" },
        { "SnoreIndex", "打鼾" }, { "_SNI", "打鼾" },
        { "FlowLimitation", "氣流受限" }, { "_FFL", "氣流受限" },
        { "InspiratoryDuration", "吸氣時間" }, { "_INT", "吸氣時間" },
    };

    // ===================== 工具 =====================
    static readonly uint[] CrcTable = MakeCrc();
    static uint[] MakeCrc()
    {
        var t = new uint[256];
        for (uint i = 0; i < 256; i++) { uint c = i; for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xEDB88320u ^ (c >> 1) : c >> 1; t[i] = c; }
        return t;
    }
    public static uint Crc32(byte[] d, int off, int len)
    {
        uint c = 0xFFFFFFFFu;
        for (int i = off; i < off + len; i++) c = CrcTable[(c ^ d[i]) & 0xFF] ^ (c >> 8);
        return c ^ 0xFFFFFFFFu;
    }
    public static byte[] Hex(string h)
    {
        h = h.Trim(); if (h.Length % 2 == 1) h = "0" + h;
        var b = new byte[h.Length / 2];
        for (int i = 0; i < b.Length; i++) b[i] = Convert.ToByte(h.Substring(i * 2, 2), 16);
        return b;
    }
    public static string ToHex(byte[] b) { return BitConverter.ToString(b).Replace("-", ""); }
    static byte[] Sha(params byte[][] parts)
    {
        using (var s = SHA256.Create()) return s.ComputeHash(parts.SelectMany(p => p).ToArray());
    }
    static BigInteger BE(byte[] b) { return new BigInteger(b.Reverse().Concat(new byte[] { 0 }).ToArray()); }
    static byte[] Pad(BigInteger v)
    {
        var le = v.ToByteArray();
        var o = new byte[256];
        for (int i = 0; i < 256 && i < le.Length; i++) o[255 - i] = le[i];
        return o;
    }
    static byte[] RandomBytes(int n) { var b = new byte[n]; using (var r = RandomNumberGenerator.Create()) r.GetBytes(b); return b; }

    // ===================== SRP-6a（RFC 5054 2048-bit、g=2、SHA-256、無帳號字串）=====================
    const string NHex = "AC6BDB41324A9A9BF166DE5E1389582FAF72B6651987EE07FC3192943DB56050A37329CBB4A099ED8193E0757767A13DD52312AB4B03310DCD7F48A9DA04FD50E8083969EDB767B0CF6095179A163AB3661A05FBD5FAAAE82918A9962F0B93B855F97993EC975EEAA80D740ADBF4FF747359D041D5C33EA71D281E446B14773BCA97B43A23FB801676BD207A436C6481F1D2B9078717461A5B9D32E688F87748544523B524B0D57D5EA77A2775D2ECFA032CFBDBF52FB3786160279004E57AE6AF874E7303CE53299CCC041C7BC308D82A5698F3A8D0C38271AE35F8E9DBFBB694B5C803D89F7AE435DE236D525F54759B65E372FCD68EF20FA7111F9E4AFF73";
    static readonly BigInteger N = BE(Hex(NHex));
    static readonly BigInteger G = 2;

    public class Srp
    {
        public BigInteger a, A;
        public byte[] K, M1, M2;
        public Srp(BigInteger a) { this.a = a; A = BigInteger.ModPow(G, a, N); }
        public void Process(byte[] serverPk, byte[] salt, string passkey)
        {
            var B = BE(serverPk);
            if (B % N == 0) throw new Exception("機器的公開金鑰無效");
            var k = BE(Sha(Pad(N), Pad(G)));
            var x = BE(Sha(salt, Sha(Encoding.ASCII.GetBytes(passkey))));
            var u = BE(Sha(Pad(A), Pad(B)));
            if (u == 0) throw new Exception("SRP 參數無效（u = 0）");
            var bas = ((B - k * BigInteger.ModPow(G, x, N)) % N + N) % N;
            var S = BigInteger.ModPow(bas, a + u * x, N);
            K = Sha(Pad(S));
            var hn = Sha(Pad(N)); var hg = Sha(Pad(G)); var hx = new byte[32];
            for (int i = 0; i < 32; i++) hx[i] = (byte)(hn[i] ^ hg[i]);
            M1 = Sha(hx, salt, Pad(A), Pad(B), K);
            M2 = Sha(Pad(A), M1, K);
        }
    }

    // ===================== AES-256-CBC：[IV 16][AES([長度 2 LE][JSON][補 0])] =====================
    public static byte[] Enc(byte[] plain, byte[] key)
    {
        var framed = new byte[2 + plain.Length];
        framed[0] = (byte)(plain.Length & 0xFF); framed[1] = (byte)(plain.Length >> 8);
        System.Buffer.BlockCopy(plain, 0, framed, 2, plain.Length);
        Array.Resize(ref framed, (framed.Length + 15) / 16 * 16);
        using (var aes = Aes.Create())
        {
            aes.Mode = CipherMode.CBC; aes.Padding = PaddingMode.None; aes.Key = key; aes.IV = RandomBytes(16);
            using (var e = aes.CreateEncryptor()) return aes.IV.Concat(e.TransformFinalBlock(framed, 0, framed.Length)).ToArray();
        }
    }
    public static byte[] Dec(byte[] data, byte[] key)
    {
        if (data.Length < 32 || (data.Length - 16) % 16 != 0) throw new Exception("加密封包長度不對（" + data.Length + "）");
        using (var aes = Aes.Create())
        {
            aes.Mode = CipherMode.CBC; aes.Padding = PaddingMode.None; aes.Key = key; aes.IV = data.Take(16).ToArray();
            byte[] d;
            using (var t = aes.CreateDecryptor()) d = t.TransformFinalBlock(data, 16, data.Length - 16);
            int n = d[0] | (d[1] << 8);
            if (n > d.Length - 2) throw new Exception("解密後長度不對");
            return d.Skip(2).Take(n).ToArray();
        }
    }

    // ===================== FIG 封包：[CAFEBABE][vcid 2][長度 2][payload CRC 4][header CRC 4][payload] =====================
    public static byte[] Fig(int vcid, byte[] payload)
    {
        var h = new byte[8];
        h[0] = (byte)vcid; h[1] = (byte)(vcid >> 8); h[2] = (byte)payload.Length; h[3] = (byte)(payload.Length >> 8);
        System.Buffer.BlockCopy(BitConverter.GetBytes(Crc32(payload, 0, payload.Length)), 0, h, 4, 4);
        return new byte[] { 0xBE, 0xBA, 0xFE, 0xCA }.Concat(h).Concat(BitConverter.GetBytes(Crc32(h, 0, 8))).Concat(payload).ToArray();
    }
    public static List<KeyValuePair<int, byte[]>> Feed(List<byte> buf, byte[] data)
    {
        buf.AddRange(data);
        var outp = new List<KeyValuePair<int, byte[]>>();
        while (true)
        {
            int idx = -1;
            for (int i = 0; i + 3 < buf.Count; i++)
                if (buf[i] == 0xBE && buf[i + 1] == 0xBA && buf[i + 2] == 0xFE && buf[i + 3] == 0xCA) { idx = i; break; }
            if (idx < 0) { if (buf.Count > 3) buf.RemoveRange(0, buf.Count - 3); break; }
            if (idx > 0) buf.RemoveRange(0, idx);
            if (buf.Count < 16) break;
            var hdr = buf.GetRange(4, 12).ToArray();
            int vcid = hdr[0] | (hdr[1] << 8), plen = hdr[2] | (hdr[3] << 8);
            uint pcrc = BitConverter.ToUInt32(hdr, 4), hcrc = BitConverter.ToUInt32(hdr, 8);
            if (Crc32(hdr, 0, 8) != hcrc) { buf.RemoveRange(0, 4); continue; }
            if (buf.Count < 16 + plen) break;
            var p = buf.GetRange(16, plen).ToArray();
            if (Crc32(p, 0, plen) != pcrc) { Console.WriteLine("  [封包 CRC 錯誤，略過]"); buf.RemoveRange(0, 4); continue; }
            outp.Add(new KeyValuePair<int, byte[]>(vcid, p));
            buf.RemoveRange(0, 16 + plen);
        }
        return outp;
    }

    // ===================== 藍牙連線與 RPC =====================
    static readonly JavaScriptSerializer Js = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
    static GattCharacteristic tx;
    static GattSession sess;
    static GattWriteOption wopt;
    static byte[] sessionKey;
    static readonly object Lk = new object();
    static int nextId = 0, waitId = -1;
    static Dictionary<string, object> resp;
    static readonly ManualResetEvent Got = new ManualResetEvent(false);
    static readonly List<byte> RxBuf = new List<byte>();
    static int beats = 0, reports = 0;

    static T W<T>(Windows.Foundation.IAsyncOperation<T> op)
    {
        var t0 = DateTime.Now;
        while (op.Status == Windows.Foundation.AsyncStatus.Started)
        {
            if ((DateTime.Now - t0).TotalSeconds > 20) { op.Cancel(); throw new Exception("WinRT 逾時 20 秒"); }
            Thread.Sleep(10);
        }
        if (op.Status != Windows.Foundation.AsyncStatus.Completed) throw new Exception("WinRT 非同步失敗：" + op.ErrorCode);
        return op.GetResults();
    }

    static void OnValue(GattCharacteristic c, GattValueChangedEventArgs e)
    {
        var r = DataReader.FromBuffer(e.CharacteristicValue);
        var d = new byte[e.CharacteristicValue.Length];
        r.ReadBytes(d);
        List<KeyValuePair<int, byte[]>> pk;
        lock (RxBuf) pk = Feed(RxBuf, d);
        foreach (var p in pk)
        {
            try { HandlePacket(p.Key, p.Value); }
            catch (Exception ex) { Console.WriteLine("  [處理封包失敗] " + ex.Message); }
        }
    }

    static Dictionary<string, object> ParseJson(byte[] b)
    {
        var tries = new List<byte[]> { b };
        if (b.Length >= 2) { int n = b[0] | (b[1] << 8); if (n > 0 && n <= b.Length - 2) tries.Add(b.Skip(2).Take(n).ToArray()); }
        foreach (var t in tries)
        {
            try { var o = Js.DeserializeObject(Encoding.UTF8.GetString(t).TrimEnd('\0')) as Dictionary<string, object>; if (o != null) return o; }
            catch { }
        }
        return null;
    }

    static void HandlePacket(int vcid, byte[] payload)
    {
        byte[] plain = payload;
        if (vcid == VcidEncRx)
        {
            if (sessionKey == null) { Console.WriteLine("  [收到加密封包但還沒有金鑰]"); return; }
            plain = Dec(payload, sessionKey);
        }
        var msg = ParseJson(plain);
        if (msg == null) { Console.WriteLine("  [非 JSON] vcid 0x" + vcid.ToString("X4") + " " + ToHex(plain.Take(32).ToArray())); return; }
        object idObj, m;
        if (msg.TryGetValue("method", out m)) { OnNotification(m as string, msg); return; }
        if (msg.TryGetValue("id", out idObj) && idObj != null)
        {
            int id = Convert.ToInt32(idObj, CultureInfo.InvariantCulture);
            lock (Lk) { if (id == waitId) { resp = msg; Got.Set(); } }
        }
    }

    static void Send(byte[] pkt)
    {
        int chunk = Math.Max(20, sess.MaxPduSize - 3);
        for (int off = 0; off < pkt.Length; off += chunk)
        {
            int n = Math.Min(chunk, pkt.Length - off);
            var part = new byte[n]; System.Buffer.BlockCopy(pkt, off, part, 0, n);
            var w = new DataWriter(); w.WriteBytes(part);
            var st = W(tx.WriteValueAsync(w.DetachBuffer(), wopt));
            if (st != GattCommunicationStatus.Success) throw new Exception("藍牙寫入失敗：" + st);
        }
    }

    public static Dictionary<string, object> Rpc(string method, object prms, bool encrypted, int timeoutSec)
    {
        if (!Allowed.ContainsKey(method)) throw new InvalidOperationException("不允許的指令：" + method + "（只放行讀取類）");
        int id;
        lock (Lk) { id = ++nextId; waitId = id; resp = null; Got.Reset(); }
        var msg = new Dictionary<string, object>();
        msg["id"] = id; msg["jsonrpc"] = Allowed[method]; msg["method"] = method;
        if (prms != null) msg["params"] = prms;
        var json = Encoding.UTF8.GetBytes(Js.Serialize(msg));
        Send(Fig(encrypted ? VcidEncTx : VcidPlainTx, encrypted ? Enc(json, sessionKey) : json));
        if (!Got.WaitOne(timeoutSec * 1000)) { lock (Lk) waitId = -1; throw new TimeoutException(method + " 沒有回應（" + timeoutSec + " 秒）"); }
        lock (Lk)
        {
            waitId = -1;
            object err;
            if (resp.TryGetValue("error", out err)) throw new Exception(method + " 回傳錯誤：" + Js.Serialize(err));
            return resp;
        }
    }

    static Dictionary<string, object> Result(Dictionary<string, object> r)
    {
        object o; r.TryGetValue("result", out o);
        return o as Dictionary<string, object> ?? new Dictionary<string, object>();
    }
    static string Str(Dictionary<string, object> d, string k) { object o; return d.TryGetValue(k, out o) && o != null ? o.ToString() : ""; }
    static string Trunc(string s, int n) { return s.Length <= n ? s : s.Substring(0, n) + "…"; }


    // ===================== 電腦中繼 worker（只恢復連線，不配對）=====================
    static readonly string[] ReportKeys = { "_OUD", "_PIN", "_ASC", "_HSC", "_CSC", "_OSC", "_LK9" };
    public static string Match = "", Tag = "", Name = "", StateDir = "", NightDir = "";
    static string status = "connecting", statusText = "電腦正在連線";
    static readonly List<KeyValuePair<double, Dictionary<string, object>>> Batches = new List<KeyValuePair<double, Dictionary<string, object>>>();
    static Dictionary<string, object> report;
    static double reportReadAt, lastStream;
    static string nightFile;
    static bool nightResumed;
    /// 不受校時影響的秒數（判斷「多久沒資料」用；電腦時鐘往回跳也不會變負的）。
    static readonly System.Diagnostics.Stopwatch Mono = System.Diagnostics.Stopwatch.StartNew();
    static double MonoNow() { return Mono.Elapsed.TotalSeconds; }
    static readonly object StateLock = new object();
    static readonly DateTime Epoch = new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc);

    static double Now() { return (DateTime.UtcNow - Epoch).TotalSeconds; }
    static void Log(string s) { Console.WriteLine(DateTime.Now.ToString("MM-dd HH:mm:ss") + "  " + s); }

    static void SetStatus(string s, string text)
    {
        lock (StateLock) { status = s; statusText = text; }
        WriteState();
    }

    static string[] LoadCred(string path)
    {
        var plain = ProtectedData.Unprotect(File.ReadAllBytes(path), null, DataProtectionScope.CurrentUser);
        return Encoding.UTF8.GetString(plain).Split('\n');
    }

    static void OnNotification(string m, Dictionary<string, object> msg)
    {
        if (m == "HeartBeat") { beats++; return; }
        if (m != "StreamData") return;
        object p; msg.TryGetValue("params", out p);
        var prms = p as Dictionary<string, object>;
        if (prms == null) return;
        double t = Now();
        lock (StateLock)
        {
            lastStream = MonoNow();
            Batches.Add(new KeyValuePair<double, Dictionary<string, object>>(t, prms));
            status = "streaming"; statusText = "電腦連線中";
        }
        reports++;
        try { WriteNight(prms); } catch (Exception ex) { Log("寫夜間 CSV 失敗：" + ex.Message); }
        WriteState();
    }

    static double? Num(object[] a, int i)
    {
        if (a == null || i >= a.Length || a[i] == null) return null;
        double d;
        return double.TryParse(Convert.ToString(a[i], CultureInfo.InvariantCulture), NumberStyles.Float, CultureInfo.InvariantCulture, out d) ? (double?)d : null;
    }

    /// 每筆樣本用電腦時間（機器時鐘不準）：最後一筆＝收到的時間，往前每筆差 intervalMs。
    static void WriteNight(Dictionary<string, object> p)
    {
        var data = p.ContainsKey("data") ? p["data"] as object[] : null;
        if (data == null) return;
        double interval = p.ContainsKey("intervalMs") ? Convert.ToDouble(p["intervalMs"], CultureInfo.InvariantCulture) : 2000;
        var cols = new Dictionary<string, object[]>();
        foreach (var item in data)
        {
            var d = item as Dictionary<string, object>;
            if (d == null) continue;
            foreach (var kv in d) cols[NightCsv.Canon(kv.Key)] = kv.Value as object[] ?? new object[] { kv.Value };
        }
        if (cols.Count == 0) return;
        int n = cols.Values.Max(a => a.Length);
        Func<string, object[]> col = k => { object[] a; return cols.TryGetValue(k, out a) ? a : null; };
        var now = DateTime.Now;
        if (!nightResumed)
        {
            // 程式重開（當機、看門狗重啟、電腦重開）時接回同一晚已開的檔，不另開新檔。
            nightResumed = true;
            try { nightFile = NightCsv.Resume(Directory.GetFiles(NightDir, "*.csv").Select(Path.GetFileName).ToArray(), now, Tag); }
            catch (Exception ex) { Log("找同一晚的夜間檔失敗：" + ex.Message); }
        }
        for (int i = 0; i < n; i++)
        {
            var local = now.AddMilliseconds(-(n - 1 - i) * interval);
            double? pressure = Num(col("_MKF"), i);
            string file = NightCsv.FileFor(local, Tag, pressure, ref nightFile);
            if (file == null) continue;
            var path = Path.Combine(NightDir, file + ".csv");
            if (!File.Exists(path)) File.WriteAllText(path, NightCsv.Header + "\n", new UTF8Encoding(false));
            File.AppendAllText(path, NightCsv.Row(local, pressure, Num(col("_LKF"), i), Num(col("_RR2"), i), Num(col("_TD2"), i), Num(col("_MV2"), i)) + "\n", new UTF8Encoding(false));
        }
    }

    /// 原子寫狀態檔：先寫 .tmp 再換名（server 讀到的永遠是完整檔）。
    static void WriteState()
    {
        string json;
        lock (StateLock)
        {
            double now = Now();
            // 太舊的、以及時鐘往回跳之前留下（時間在未來）的批次都丟掉。
            Batches.RemoveAll(b => b.Key < now - 600 || b.Key > now + 5);
            var o = new Dictionary<string, object>();
            o["tag"] = Tag; o["name"] = Name; o["status"] = status; o["statusText"] = statusText; o["updated"] = now;
            o["batches"] = Batches.Select(b => new Dictionary<string, object> { { "t", b.Key }, { "params", b.Value } }).ToArray();
            o["report"] = report == null ? null : new Dictionary<string, object> { { "result", report }, { "readAt", reportReadAt } };
            json = Js.Serialize(o);
        }
        var path = Path.Combine(StateDir, "state_" + Tag + ".json");
        var tmp = path + ".tmp";
        for (int i = 0; i < 5; i++)
        {
            try
            {
                File.WriteAllText(tmp, json, new UTF8Encoding(false));
                if (File.Exists(path)) File.Replace(tmp, path, null); else File.Move(tmp, path);
                return;
            }
            catch (IOException) { Thread.Sleep(50); }
            catch (UnauthorizedAccessException) { Thread.Sleep(50); }
        }
        Log("寫狀態檔失敗（被占用）");
    }

    static ulong ScanFor(int seconds, string match)
    {
        ulong hit = 0;
        var w = new BluetoothLEAdvertisementWatcher();
        w.ScanningMode = BluetoothLEScanningMode.Active;
        w.Received += (s, a) => {
            string n = a.Advertisement.LocalName ?? "";
            if (n.StartsWith("ResMed") && n.Contains(match)) hit = a.BluetoothAddress;
        };
        w.Start();
        for (int i = 0; i < seconds * 10 && hit == 0; i++) Thread.Sleep(100);
        w.Stop();
        return hit;
    }

    static void AskReport()
    {
        try
        {
            var r = Result(Rpc("Get", ReportKeys.Cast<object>().ToArray(), true, 15));
            if (r.ContainsKey("_OUD") || r.ContainsKey("_PIN"))
                lock (StateLock) { report = r; reportReadAt = Now(); }
            WriteState();
        }
        catch (Exception ex) { Log("讀前一晚報告失敗：" + Trunc(ex.Message, 160)); }
    }

    class PairInvalid : Exception { public PairInvalid(string m) : base(m) { } }

    static ulong cachedAddr;

    /// 一次連線：恢復配對 → 開串流 → 看到斷線或 30 秒沒資料為止。回傳結束原因；有收到串流則 streamed=true。
    static string Session(string credPath, out bool streamed)
    {
        streamed = false;
        if (!File.Exists(credPath)) throw new PairInvalid("電腦還沒和這台配對");
        SetStatus("connecting", "電腦正在連線");
        ulong addr = cachedAddr;
        if (addr == 0) addr = ScanFor(15, Match);
        if (addr == 0) throw new Exception("電腦找不到這台（可能關機、太遠或被手機連著）");
        var dev = W(BluetoothLEDevice.FromBluetoothAddressAsync(addr));
        if (dev == null) { cachedAddr = 0; throw new Exception("無法開啟裝置"); }
        GattCharacteristic rx = null;
        try
        {
            var sr = W(dev.GetGattServicesForUuidAsync(Service, BluetoothCacheMode.Uncached));
            if (sr.Status != GattCommunicationStatus.Success || sr.Services.Count == 0) { cachedAddr = 0; throw new Exception("找不到 ResMed 服務（" + sr.Status + "）"); }
            cachedAddr = addr;
            lock (RxBuf) RxBuf.Clear();
            sessionKey = null;
            sess = W(GattSession.FromDeviceIdAsync(dev.BluetoothDeviceId));
            sess.MaintainConnection = true;
            tx = null;
            foreach (var c in W(sr.Services[0].GetCharacteristicsAsync(BluetoothCacheMode.Uncached)).Characteristics)
            { if (c.Uuid == TxUuid) tx = c; if (c.Uuid == RxUuid) rx = c; }
            if (tx == null || rx == null) throw new Exception("找不到收發特徵");
            wopt = (tx.CharacteristicProperties & GattCharacteristicProperties.WriteWithoutResponse) != 0 ? GattWriteOption.WriteWithoutResponse : GattWriteOption.WriteWithResponse;
            rx.ValueChanged += OnValue;
            W(rx.WriteClientCharacteristicConfigurationDescriptorAsync(GattClientCharacteristicConfigurationDescriptorValue.Notify));
            Thread.Sleep(800);

            var cred = LoadCred(credPath);
            byte[] k = Hex(cred[1]);
            Dictionary<string, object> r;
            try { r = Result(Rpc("RequestSession", new Dictionary<string, object> { { "clientId", cred[0] } }, false, 15)); }
            catch (TimeoutException) { throw; }
            catch (Exception ex) { throw new PairInvalid("配對失效，請重新配對（" + Trunc(ex.Message, 80) + "）"); }
            string challenge = Str(r, "challenge"), nonce = Str(r, "nonce");
            if (challenge == "" || nonce == "") throw new PairInvalid("配對失效，請重新配對");
            byte[] answer;
            using (var h = new HMACSHA256(k)) answer = h.ComputeHash(Hex(challenge));
            try { Rpc("CheckSessionIntegrity", new Dictionary<string, object> { { "response", ToHex(answer) } }, false, 15); }
            catch (TimeoutException) { throw; }
            catch (Exception ex) { throw new PairInvalid("配對失效，請重新配對（" + Trunc(ex.Message, 80) + "）"); }
            sessionKey = Sha(k, Hex(nonce));
            Log("恢復連線成功");

            var sp = new Dictionary<string, object> { { "dataIds", StreamIds }, { "sampleIntervalMs", 2000 }, { "reportIntervalMs", 2000 } };
            Rpc("StartStream", sp, true, 15);
            double t0 = MonoNow(), reportAt = 0, beat = 0;
            lock (StateLock) lastStream = t0;
            SetStatus("streaming", "電腦連線中");
            while (true)
            {
                Thread.Sleep(1000);
                double now = MonoNow();
                double last; lock (StateLock) last = lastStream;
                if (last > t0) streamed = true;
                if (dev.ConnectionStatus == BluetoothConnectionStatus.Disconnected && now - t0 > 5) return "藍牙斷線";
                if (now - last > 30) return "30 秒沒收到資料";
                if (now - reportAt >= 600) { reportAt = now; AskReport(); }
                if (now - beat >= 5) { beat = now; WriteState(); }
            }
        }
        finally
        {
            sessionKey = null;
            if (rx != null) try { rx.ValueChanged -= OnValue; } catch { }
            try { if (sess != null) sess.Dispose(); } catch { }
            sess = null;
            try { dev.Dispose(); } catch { }
        }
    }

    static void Wait(int seconds, string why, string st)
    {
        for (int s = seconds; s > 0; s--)
        {
            if (s % 5 == 0 || s == seconds) SetStatus(st, why + (st == "failed" ? "" : "，" + s + " 秒後重試"));
            Thread.Sleep(1000);
        }
    }

    /// 永遠重連：間隔 5→10→20→40→60 秒；配對失效就標 failed、每 60 秒再試（不自動配對）。
    public static void Loop(string credPath)
    {
        int[] waits = { 5, 10, 20, 40, 60 };
        int fails = 0;
        while (true)
        {
            try
            {
                bool streamed;
                string why = Session(credPath, out streamed);
                if (streamed) fails = 0;
                Log("連線結束：" + why);
                Wait(waits[Math.Min(fails, waits.Length - 1)], "電腦連不到這台（" + why + "）", "connecting");
                fails++;
            }
            catch (PairInvalid ex)
            {
                Log(ex.Message);
                Wait(60, ex.Message.StartsWith("電腦還沒") ? ex.Message : "配對失效，請重新配對", "failed");
            }
            catch (Exception ex)
            {
                Log("連線失敗：" + Trunc(ex.Message, 160));
                Wait(waits[Math.Min(fails, waits.Length - 1)], "電腦連不到這台（" + Trunc(ex.Message, 40) + "）", "connecting");
                fails++;
            }
        }
    }

    public static void Start(string credPath)
    {
        var th = new Thread(() => Loop(credPath));
        th.SetApartmentState(ApartmentState.MTA);
        th.IsBackground = false;
        th.Start();
        th.Join();
    }
}
'@
$cp = New-Object System.CodeDom.Compiler.CompilerParameters
$cp.GenerateInMemory = $true
$refs + @('System.dll', 'System.Core.dll', 'System.Numerics.dll', 'System.Security.dll', "$fw\System.Web.Extensions.dll",
          "$fw\System.Runtime.InteropServices.WindowsRuntime.dll", "$fw\System.Runtime.WindowsRuntime.dll") |
    ForEach-Object { [void]$cp.ReferencedAssemblies.Add($_) }
$night = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'NightCsv.cs'))
$res = (New-Object Microsoft.CSharp.CSharpCodeProvider).CompileAssemblyFromSource($cp, [string[]]@($src, $night))
if ($res.Errors.HasErrors) { $res.Errors | Where-Object { -not $_.IsWarning } | ForEach-Object { $_.ToString() }; exit 2 }
[Console]::OutputEncoding = [Text.Encoding]::UTF8
if ($CompileOnly) { "編譯成功"; exit 0 }

if (-not $Match -or -not $PairFile -or -not $StateDir -or -not $NightDir) { "缺少參數：-Match -PairFile -StateDir -NightDir 都要給"; exit 1 }
foreach ($d in @($StateDir, $NightDir)) { if (-not (Test-Path $d)) { New-Item -ItemType Directory -Force $d | Out-Null } }
[As11]::Match = $Match
[As11]::Tag = $Match
[As11]::Name = if ($Name) { $Name } else { $Match }
[As11]::StateDir = $StateDir
[As11]::NightDir = $NightDir
[As11]::Start($PairFile)
