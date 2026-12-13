using System;
using System.Globalization;
using System.Text;

/// 電腦端每台呼吸器的夜間 CSV（與 App 的 NightLog 欄位相同）。
/// 一晚＝中午到隔天中午；面罩壓力第一次 ≥ 3.0 時開檔，同一晚之後都寫同一個檔。
public static class NightCsv
{
    public const string Header = "time,spo2,hr,motion,state,watts,event,pressure,leak,rr,tv,mv";
    public const double OpenPressure = 3.0;

    /// 最多 3 位小數、去掉尾端 0（與 App NightLog.trim3 相同：四捨五入離 0 較遠）。
    public static string Trim3(double v)
    {
        long m = (long)Math.Round(v * 1000, MidpointRounding.AwayFromZero);
        long a = Math.Abs(m);
        var s = new StringBuilder();
        if (m < 0) s.Append('-');
        s.Append((a / 1000).ToString(CultureInfo.InvariantCulture));
        long frac = a % 1000;
        if (frac != 0)
        {
            int digits = 3;
            while (frac % 10 == 0) { frac /= 10; digits--; }
            string f = frac.ToString(CultureInfo.InvariantCulture);
            s.Append('.').Append(new string('0', digits - f.Length)).Append(f);
        }
        return s.ToString();
    }

    /// 機器回的欄位可能是短代碼、長名稱或 EDF 名稱（與 App CpapSample.set 相同），一律轉成短代碼。
    public static string Canon(string name)
    {
        switch (name)
        {
            case "MaskPressure-TwoSecond": case "MaskPress.2s": return "_MKF";
            case "InspiratoryPressure-TwoSecond": case "Press.2s": return "_MKI";
            case "ExpiratoryPressure-TwoSecond": case "EprPress.2s": return "_MKE";
            case "Leak": case "Leak.2s": return "_LKF";
            case "RespRate.2s": case "RespRate": case "RespiratoryRate": return "_RR2";
            case "TidVol.2s": case "TidVol": case "TidalVolume": return "_TD2";
            case "MinVent.2s": case "MinVent": case "MinuteVentilation": return "_MV2";
            default: return name;
        }
    }

    static string Cell(double? v) { return v.HasValue ? Trim3(v.Value) : ""; }

    /// 一列資料。time 為台灣當地時間（+08:00），前 6 欄（血氧、心率、動作、狀態、瓦數、事件）留空。
    public static string Row(DateTime local, double? pressure, double? leak, double? rr, double? tv, double? mv)
    {
        string t = local.ToString("yyyy-MM-dd'T'HH:mm:ss", CultureInfo.InvariantCulture) + "+08:00";
        return t + ",,,,,,," + Cell(pressure) + "," + Cell(leak) + "," + Cell(rr) + "," + Cell(tv) + "," + Cell(mv);
    }

    /// 這個時間點屬於哪一晚（以該晚的中午為代表）。
    public static DateTime NightOf(DateTime local)
    {
        var noon = local.Date.AddHours(12);
        return local >= noon ? noon : noon.AddDays(-1);
    }

    /// 回傳這筆資料要寫的檔名（不含 .csv），null＝不寫。
    /// current 記住目前的檔（null＝還沒開）；換到下一晚時自動清掉。
    public static string FileFor(DateTime local, string tag, double? pressure, ref string current)
    {
        if (current == "") current = null;
        if (current != null && NightOf(ParseStart(current)) != NightOf(local)) current = null;
        if (current == null && pressure.HasValue && pressure.Value >= OpenPressure)
            current = local.ToString("yyyyMMdd-HHmm", CultureInfo.InvariantCulture) + "-" + tag;
        return current;
    }

    /// 程式重開時找回同一晚已經開過的檔（names＝夜間資料夾裡的檔名）；沒有＝null。
    public static string Resume(string[] names, DateTime local, string tag)
    {
        string best = null;
        foreach (var raw in names ?? new string[0])
        {
            string n = raw.EndsWith(".csv", StringComparison.OrdinalIgnoreCase) ? raw.Substring(0, raw.Length - 4) : raw;
            DateTime start;
            if (n.Length != 14 + tag.Length || n.Substring(14) != tag || n[13] != '-') continue;
            if (!DateTime.TryParseExact(n.Substring(0, 13), "yyyyMMdd-HHmm", CultureInfo.InvariantCulture, DateTimeStyles.None, out start)) continue;
            if (NightOf(start) != NightOf(local)) continue;
            if (best == null || string.CompareOrdinal(n, best) < 0) best = n;
        }
        return best;
    }

    static DateTime ParseStart(string name)
    {
        return DateTime.ParseExact(name.Substring(0, 13), "yyyyMMdd-HHmm", CultureInfo.InvariantCulture);
    }
}
