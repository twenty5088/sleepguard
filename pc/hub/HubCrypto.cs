// 電腦中繼的加密（與 App 的 SleepGuardCore/Hub/HubCrypto.swift 同一套）。
// 金鑰：PBKDF2-HMAC-SHA256(密碼, "sleepguard-hub-v1", 100000, 64) → 前 32 加密、後 32 驗證。
// 信封：base64("SGH1" ‖ iv16 ‖ AES-256-CBC-PKCS7 ‖ HMAC-SHA256(驗證金鑰, 前面全部)32)。
// 寫法限 C# 5（Windows PowerShell 5.1 的 Add-Type）。
using System;
using System.IO;
using System.Security.Cryptography;
using System.Text;

public class HubAuthException : Exception
{
    public HubAuthException(string m) : base(m) { }
}

public static class HubCrypto
{
    public const int Iterations = 100000;
    static readonly byte[] Magic = Encoding.ASCII.GetBytes("SGH1");
    static readonly byte[] Salt = Encoding.UTF8.GetBytes("sleepguard-hub-v1");

    /// PBKDF2-HMAC-SHA256（自己寫，不依賴 .NET 版本的 HashAlgorithmName 支援）。
    public static byte[] Pbkdf2(string password, string salt, int iterations, int length)
    {
        return Pbkdf2(Encoding.UTF8.GetBytes(password), Encoding.UTF8.GetBytes(salt), iterations, length);
    }

    public static byte[] Pbkdf2(byte[] password, byte[] salt, int iterations, int length)
    {
        byte[] output = new byte[length];
        using (HMACSHA256 h = new HMACSHA256(password))
        {
            int blocks = (length + 31) / 32;
            for (int i = 1; i <= blocks; i++)
            {
                byte[] s = new byte[salt.Length + 4];
                Buffer.BlockCopy(salt, 0, s, 0, salt.Length);
                s[salt.Length] = (byte)(i >> 24); s[salt.Length + 1] = (byte)(i >> 16);
                s[salt.Length + 2] = (byte)(i >> 8); s[salt.Length + 3] = (byte)i;
                byte[] u = h.ComputeHash(s);
                byte[] t = (byte[])u.Clone();
                for (int c = 1; c < iterations; c++)
                {
                    u = h.ComputeHash(u);
                    for (int k = 0; k < 32; k++) t[k] ^= u[k];
                }
                int off = (i - 1) * 32;
                Buffer.BlockCopy(t, 0, output, off, Math.Min(32, length - off));
            }
        }
        return output;
    }

    public static byte[] DeriveKeys(string password)
    {
        return Pbkdf2(Encoding.UTF8.GetBytes(password), Salt, Iterations, 64);
    }

    static byte[] Part(byte[] keys, int off)
    {
        byte[] k = new byte[32];
        Buffer.BlockCopy(keys, off, k, 0, 32);
        return k;
    }

    /// iv 給 null 就隨機產生（測試向量才指定）。
    public static string Seal(byte[] keys, string json, byte[] iv)
    {
        if (iv == null)
        {
            iv = new byte[16];
            using (RandomNumberGenerator r = RandomNumberGenerator.Create()) r.GetBytes(iv);
        }
        byte[] plain = Encoding.UTF8.GetBytes(json);
        byte[] ct;
        using (Aes aes = Aes.Create())
        {
            aes.Mode = CipherMode.CBC; aes.Padding = PaddingMode.PKCS7;
            aes.Key = Part(keys, 0); aes.IV = iv;
            using (ICryptoTransform e = aes.CreateEncryptor()) ct = e.TransformFinalBlock(plain, 0, plain.Length);
        }
        MemoryStream m = new MemoryStream();
        m.Write(Magic, 0, 4); m.Write(iv, 0, 16); m.Write(ct, 0, ct.Length);
        byte[] head = m.ToArray();
        byte[] mac;
        using (HMACSHA256 h = new HMACSHA256(Part(keys, 32))) mac = h.ComputeHash(head);
        m.Write(mac, 0, 32);
        return Convert.ToBase64String(m.ToArray());
    }

    public static string Open(byte[] keys, string box)
    {
        byte[] raw;
        try { raw = Convert.FromBase64String(box.Trim()); }
        catch (FormatException) { throw new FormatException("不是信封格式"); }
        if (raw.Length < 4 + 16 + 16 + 32 || raw[0] != Magic[0] || raw[1] != Magic[1] || raw[2] != Magic[2] || raw[3] != Magic[3])
            throw new FormatException("不是信封格式");
        int body = raw.Length - 32;
        byte[] mac;
        using (HMACSHA256 h = new HMACSHA256(Part(keys, 32))) mac = h.ComputeHash(raw, 0, body);
        int diff = 0;
        for (int i = 0; i < 32; i++) diff |= mac[i] ^ raw[body + i];
        if (diff != 0) throw new HubAuthException("密碼不對或資料被改過");
        byte[] iv = new byte[16];
        Buffer.BlockCopy(raw, 4, iv, 0, 16);
        using (Aes aes = Aes.Create())
        {
            aes.Mode = CipherMode.CBC; aes.Padding = PaddingMode.PKCS7;
            aes.Key = Part(keys, 0); aes.IV = iv;
            using (ICryptoTransform d = aes.CreateDecryptor())
                return Encoding.UTF8.GetString(d.TransformFinalBlock(raw, 20, body - 20));
        }
    }
}
