using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;

/// HTTP 回覆（Body：成功時是加密信封，失敗時是純文字）。
public class HubReply
{
    public int Code;
    public string Body;
}

/// 電腦中繼 server：合併各台 worker 的狀態檔、加密後以 HTTP 給手機；開 Cloudflare 臨時通道並把位址加密寫進 Gist。
/// 只回兩個路徑：GET /v1/ping、GET /v1/state?since=<秒>。內容都用 Kevin 的密碼加密（HubCrypto），通道與 GitHub 看不到數值。
public static class HubServer
{
    public const int Port = 8765;
    public const double StaleSeconds = 20;
    static readonly JavaScriptSerializer Js = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
    static readonly DateTime Epoch = new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc);

    public static double Now() { return (DateTime.UtcNow - Epoch).TotalSeconds; }
    static void Log(string s) { Console.WriteLine(DateTime.Now.ToString("MM-dd HH:mm:ss") + "  " + s); }

    static double Num(object o, double fallback)
    {
        if (o == null) return fallback;
        double d;
        return double.TryParse(Convert.ToString(o, CultureInfo.InvariantCulture), NumberStyles.Float, CultureInfo.InvariantCulture, out d) ? d : fallback;
    }

    // ===================== 合併狀態 =====================
    /// 讀 stateDir 下所有 state_*.json；壞檔略過；超過 20 秒沒更新＝offline 且不給 batches；只給 t > since 的 batches。
    public static string BuildState(string stateDir, double now, double since)
    {
        var machines = new List<Dictionary<string, object>>();
        string[] files = Directory.Exists(stateDir) ? Directory.GetFiles(stateDir, "state_*.json") : new string[0];
        foreach (var f in files.OrderBy(x => x, StringComparer.Ordinal))
        {
            Dictionary<string, object> s;
            try { s = Js.DeserializeObject(File.ReadAllText(f, Encoding.UTF8)) as Dictionary<string, object>; }
            catch { continue; }
            if (s == null || !s.ContainsKey("tag")) continue;
            var m = new Dictionary<string, object>();
            m["tag"] = Convert.ToString(s["tag"], CultureInfo.InvariantCulture);
            m["name"] = s.ContainsKey("name") ? s["name"] : m["tag"];
            object report; s.TryGetValue("report", out report);
            m["report"] = report;
            // 電腦時鐘往回跳時，跳之前寫的狀態檔時間會在「未來」：也當成過期。
            double age = now - Num(s.ContainsKey("updated") ? s["updated"] : null, 0);
            bool stale = age > StaleSeconds || age < -5;
            if (stale)
            {
                m["status"] = "offline";
                m["statusText"] = "電腦的連線程式沒有在跑";
                m["batches"] = new object[0];
            }
            else
            {
                m["status"] = s.ContainsKey("status") ? s["status"] : "connecting";
                m["statusText"] = s.ContainsKey("statusText") ? s["statusText"] : "";
                var batches = (s.ContainsKey("batches") ? s["batches"] as object[] : null) ?? new object[0];
                m["batches"] = batches.Where(b => {
                    var d = b as Dictionary<string, object>;
                    return d != null && Num(d.ContainsKey("t") ? d["t"] : null, 0) > since;
                }).ToArray();
            }
            machines.Add(m);
        }
        var o = new Dictionary<string, object> { { "v", 1 }, { "now", now }, { "machines", machines.ToArray() } };
        return Js.Serialize(o);
    }

    /// 處理一行 HTTP 請求（例如 "GET /v1/state?since=0 HTTP/1.1"）。
    public static HubReply Handle(string requestLine, byte[] keys, string stateDir, double now)
    {
        var parts = (requestLine ?? "").Split(' ');
        if (parts.Length < 2 || parts[0] != "GET") return new HubReply { Code = 404, Body = "not found" };
        string target = parts[1];
        int q = target.IndexOf('?');
        string path = q < 0 ? target : target.Substring(0, q);
        string query = q < 0 ? "" : target.Substring(q + 1);
        if (path == "/v1/ping")
            return new HubReply { Code = 200, Body = HubCrypto.Seal(keys, Js.Serialize(new Dictionary<string, object> { { "v", 1 }, { "now", now } }), null) };
        if (path == "/v1/state")
        {
            double since = 0;
            foreach (var kv in query.Split('&'))
                if (kv.StartsWith("since=")) since = Num(Uri.UnescapeDataString(kv.Substring(6)), 0);
            return new HubReply { Code = 200, Body = HubCrypto.Seal(keys, BuildState(stateDir, now, since), null) };
        }
        return new HubReply { Code = 404, Body = "not found" };
    }

    // ===================== Gist 與通道 =====================
    /// Gist 檔案 sleepguard_hub.json 的內容：{"v":1,"box":<加密的 {"tunnel","lan","at"}>}。
    public static string GistContent(byte[] keys, string tunnel, string lan, double at)
    {
        var plain = Js.Serialize(new Dictionary<string, object> { { "tunnel", tunnel }, { "lan", lan }, { "at", at } });
        return Js.Serialize(new Dictionary<string, object> { { "v", 1 }, { "box", HubCrypto.Seal(keys, plain, null) } });
    }

    public static string ParseTunnel(string line)
    {
        var m = Regex.Match(line ?? "", @"https://[a-z0-9-]+\.trycloudflare\.com");
        return m.Success ? m.Value : null;
    }

    /// 這台電腦在家裡區網的位址（有預設閘道的實體網卡、私有 IPv4）。
    public static string LanUrl()
    {
        foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
        {
            if (ni.OperationalStatus != OperationalStatus.Up) continue;
            if (ni.NetworkInterfaceType == NetworkInterfaceType.Loopback || ni.NetworkInterfaceType == NetworkInterfaceType.Tunnel) continue;
            var props = ni.GetIPProperties();
            if (!props.GatewayAddresses.Any(g => g.Address.AddressFamily == AddressFamily.InterNetwork && !g.Address.Equals(IPAddress.Any))) continue;
            foreach (var ua in props.UnicastAddresses)
            {
                if (ua.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                var b = ua.Address.GetAddressBytes();
                bool priv = b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168);
                if (priv) return "http://" + ua.Address + ":" + Port;
            }
        }
        return null;
    }

    // ===================== 執行（start_hub.ps1 呼叫）=====================
    static byte[] keys;
    static string token, gistId, stateDirRun;
    static string curTunnel, curLan, pubTunnel, pubLan;
    static bool pubOk;
    static readonly object PubLock = new object();

    /// 讀 hub_setup.ps1 用 DPAPI 存的設定（密碼、GitHub 金鑰、Gist ID）。
    static Dictionary<string, object> LoadSecrets(string path)
    {
        var plain = ProtectedData.Unprotect(File.ReadAllBytes(path), null, DataProtectionScope.CurrentUser);
        return Js.DeserializeObject(Encoding.UTF8.GetString(plain)) as Dictionary<string, object>;
    }

    public static void Run(string secretsPath, string stateDir, string cloudflaredExe)
    {
        var sec = LoadSecrets(secretsPath);
        Func<string, string> get = k => sec != null && sec.ContainsKey(k) && sec[k] != null ? sec[k].ToString() : "";
        if (get("password") == "") throw new Exception("設定檔沒有密碼，請重跑 hub_setup.ps1");
        keys = HubCrypto.DeriveKeys(get("password"));
        token = get("token");
        gistId = get("gist");
        sec = null;
        stateDirRun = stateDir;
        ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;

        Listen(IPAddress.Any, Port, keys, stateDir);
        Log("區網伺服器已啟動：埠 " + Port);

        bool canPublish = token != "" && gistId != "";
        if (!canPublish) Log("沒有設定 GitHub 金鑰或 Gist ID：只在家裡 Wi-Fi 可用");
        if (File.Exists(cloudflaredExe))
            new Thread(() => TunnelLoop(cloudflaredExe)) { IsBackground = true }.Start();
        else
            Log("找不到 " + cloudflaredExe + "：沒有外網通道，只在家裡 Wi-Fi 可用");

        while (true)
        {
            lock (PubLock) curLan = LanUrl();
            if (canPublish) Publish();
            Thread.Sleep(30000);
        }
    }

    /// 開始聽 ip:port（port 0＝隨機，自我檢查用 127.0.0.1）；回傳實際的埠。
    public static int Listen(IPAddress ip, int port, byte[] k, string stateDir)
    {
        keys = k;
        stateDirRun = stateDir;
        var listener = new TcpListener(ip, port);
        listener.Start();
        new Thread(() => Serve(listener)) { IsBackground = true }.Start();
        return ((IPEndPoint)listener.LocalEndpoint).Port;
    }

    static void Serve(TcpListener listener)
    {
        while (true)
        {
            TcpClient c;
            try { c = listener.AcceptTcpClient(); }
            catch (Exception ex) { Log("接受連線失敗：" + ex.Message); Thread.Sleep(1000); continue; }
            ThreadPool.QueueUserWorkItem(_ => HandleClient(c));
        }
    }

    static void HandleClient(TcpClient c)
    {
        try
        {
            using (c)
            {
                c.ReceiveTimeout = 5000;
                c.SendTimeout = 5000;
                var ns = c.GetStream();
                var buf = new byte[8192];
                int n = 0;
                while (n < buf.Length)
                {
                    int r = ns.Read(buf, n, buf.Length - n);
                    if (r <= 0) break;
                    n += r;
                    if (Encoding.ASCII.GetString(buf, 0, n).Contains("\r\n\r\n")) break;
                }
                string head = Encoding.ASCII.GetString(buf, 0, n);
                int eol = head.IndexOf("\r\n", StringComparison.Ordinal);
                var reply = Handle(eol < 0 ? head : head.Substring(0, eol), keys, stateDirRun, Now());
                var body = Encoding.UTF8.GetBytes(reply.Body);
                var hdr = "HTTP/1.1 " + reply.Code + (reply.Code == 200 ? " OK" : " Not Found") + "\r\n" +
                          "Content-Type: text/plain; charset=utf-8\r\nContent-Length: " + body.Length + "\r\n" +
                          "Cache-Control: no-store\r\nConnection: close\r\n\r\n";
                var hb = Encoding.ASCII.GetBytes(hdr);
                ns.Write(hb, 0, hb.Length);
                ns.Write(body, 0, body.Length);
            }
        }
        catch (Exception ex) { Log("處理請求失敗：" + ex.Message); }
    }

    /// 通道斷了自動重開（5 秒起、加倍、最多 5 分鐘）；連續 3 次 Tunnel not found＝被 Cloudflare 收回，主動重開。
    static void TunnelLoop(string exe)
    {
        int backoff = 5;
        string name = Path.GetFileNameWithoutExtension(exe);
        foreach (var old in Process.GetProcessesByName(name)) { try { old.Kill(); } catch { } }
        while (true)
        {
            Process p = null;
            try
            {
                Log("啟動通道");
                var si = new ProcessStartInfo(exe, "tunnel --no-autoupdate --url http://127.0.0.1:" + Port)
                {
                    UseShellExecute = false, CreateNoWindow = true,
                    RedirectStandardError = true, RedirectStandardOutput = true,
                };
                p = Process.Start(si);
                p.OutputDataReceived += (s, e) => { };
                p.BeginOutputReadLine();
                int dead = 0;
                string line;
                while ((line = p.StandardError.ReadLine()) != null)
                {
                    if (line.Contains("Tunnel not found") && ++dead >= 3) { Log("通道被 Cloudflare 收回，重開"); p.Kill(); break; }
                    var url = ParseTunnel(line);
                    if (url != null)
                    {
                        backoff = 5;
                        Log("外網通道：" + url);
                        lock (PubLock) curTunnel = url;
                        if (token != "" && gistId != "") Publish();
                    }
                }
                p.WaitForExit();
                Log("通道結束");
            }
            catch (Exception ex) { Log("通道錯誤：" + ex.Message); }
            finally { if (p != null) p.Dispose(); }
            lock (PubLock) curTunnel = null;
            Thread.Sleep(backoff * 1000);
            backoff = Math.Min(backoff * 2, 300);
        }
    }

    /// 位址有變或上次失敗才 PATCH Gist。
    static void Publish()
    {
        string t, l;
        lock (PubLock)
        {
            t = curTunnel; l = curLan;
            if (pubOk && t == pubTunnel && l == pubLan) return;
        }
        if (t == null && l == null) return;
        try
        {
            var body = Js.Serialize(new Dictionary<string, object> {
                { "files", new Dictionary<string, object> { { "sleepguard_hub.json", new Dictionary<string, object> { { "content", GistContent(keys, t, l, Now()) } } } } } });
            var req = (HttpWebRequest)WebRequest.Create("https://api.github.com/gists/" + gistId);
            req.Method = "PATCH";
            req.UserAgent = "sleepguard-hub";
            req.Accept = "application/vnd.github+json";
            req.Headers["Authorization"] = "Bearer " + token;
            req.ContentType = "application/json";
            req.Timeout = 20000;
            var b = Encoding.UTF8.GetBytes(body);
            using (var s = req.GetRequestStream()) s.Write(b, 0, b.Length);
            using (var resp = (HttpWebResponse)req.GetResponse())
            {
                Log("Gist 已更新（HTTP " + (int)resp.StatusCode + "）");
                lock (PubLock) { pubOk = true; pubTunnel = t; pubLan = l; }
            }
        }
        catch (WebException ex)
        {
            var r = ex.Response as HttpWebResponse;
            Log("Gist 更新失敗：" + (r != null ? "HTTP " + (int)r.StatusCode : ex.Status.ToString()) + "，30 秒後再試");
            lock (PubLock) pubOk = false;
        }
        catch (Exception ex)
        {
            Log("Gist 更新失敗：" + ex.GetType().Name + "，30 秒後再試");
            lock (PubLock) pubOk = false;
        }
    }
}
