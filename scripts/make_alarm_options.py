"""產生可選的警報聲（44.1 kHz、單聲道、16-bit，每個約 3 秒、可無縫循環）。
用法：python scripts/make_alarm_options.py [輸出資料夾]   預設輸出到 SleepGuard/Resources
"""
import math, os, struct, sys, wave

RATE = 44100
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "SleepGuard", "Resources")


def silence(secs):
    return [0.0] * int(RATE * secs)


def tone(freq, secs, amp=0.8, harmonics=(1.0,), fade=0.008):
    n = int(RATE * secs)
    f = int(RATE * fade)
    out = []
    for i in range(n):
        env = min(1.0, i / f, (n - i) / f)
        s = sum(h * math.sin(2 * math.pi * freq * (k + 1) * i / RATE) for k, h in enumerate(harmonics))
        out.append(amp * env * s / sum(harmonics))
    return out


def struck(freq, secs, amp=0.9, decay=3.0, partials=((1, 1.0), (2.0, 0.5), (3.0, 0.25), (4.2, 0.15))):
    """敲擊類（鐘、木琴）：快速起音、指數衰減。"""
    n = int(RATE * secs)
    out = []
    total = sum(p[1] for p in partials)
    for i in range(n):
        t = i / RATE
        attack = min(1.0, i / (RATE * 0.003))
        s = sum(a * math.exp(-decay * m * t) * math.sin(2 * math.pi * freq * m * t) for m, a in partials)
        out.append(amp * attack * s / total)
    return out


def sweep(f0, f1, secs, amp=0.85):
    n = int(RATE * secs)
    out, phase = [], 0.0
    f = int(RATE * 0.01)
    for i in range(n):
        freq = f0 + (f1 - f0) * i / n
        phase += 2 * math.pi * freq / RATE
        env = min(1.0, i / f, (n - i) / f)
        s = math.sin(phase) + 0.3 * math.sin(2 * phase)
        out.append(amp * env * s / 1.3)
    return out


def mix_into(base, add, at):
    start = int(RATE * at)
    for i, v in enumerate(add):
        if start + i < len(base):
            base[start + i] += v
    return base


def write(name, samples):
    peak = max(1e-9, max(abs(s) for s in samples))
    k = 0.95 / peak if peak > 0.95 else 1.0
    os.makedirs(OUT, exist_ok=True)
    with wave.open(os.path.join(OUT, name), "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, s * k)) * 32767)) for s in samples))


# 1. 原本的：高低交替嗶聲
classic = []
for _ in range(6):
    classic += tone(880, 0.25) + tone(1320, 0.25)
write("alarm.wav", classic)   # 原本的聲音，也是備援；App 用 AlarmSound.classic.fileName = "alarm"

# 2. 電話鈴：兩個音快速顫動，響 1 秒停 0.5 秒
ring = []
for _ in range(2):
    burst = []
    for j in range(20):
        burst += tone(1100 if j % 2 == 0 else 1300, 0.05, 0.8, (1.0, 0.3), fade=0.003)
    ring += burst + silence(0.5)
write("alarm_ring.wav", ring)

# 3. 鬧鐘：四聲短嗶後停頓
beep = []
for _ in range(3):
    for _ in range(4):
        beep += tone(2000, 0.08, 0.8, (1.0, 0.2)) + silence(0.07)
    beep += silence(0.4)
write("alarm_beep.wav", beep)

# 4. 消防警報：上揚的嗚嗚聲
siren = []
for _ in range(3):
    siren += sweep(600, 1400, 0.85) + silence(0.15)
write("alarm_siren.wav", siren)

# 5. 雙音警笛：高低兩音（類似救護車）
hilo = []
for _ in range(3):
    hilo += tone(960, 0.5, 0.85, (1.0, 0.4, 0.2)) + tone(770, 0.5, 0.85, (1.0, 0.4, 0.2))
write("alarm_hilo.wav", hilo)

# 6. 鐘聲：較柔和、三下一組
bell = silence(3.0)
for k, at in enumerate((0.0, 0.6, 1.2)):
    mix_into(bell, struck(784 if k < 2 else 1046, 1.6, decay=1.6,
                          partials=((1, 1.0), (2.76, 0.45), (5.4, 0.25), (8.9, 0.1))), at)
write("alarm_bell.wav", bell)

# 7. 木琴旋律：Do Mi Sol Do 上行再重複
marimba = silence(3.0)
notes = [523.25, 659.25, 783.99, 1046.5]
for rep in range(2):
    for j, f in enumerate(notes):
        mix_into(marimba, struck(f, 0.6, decay=5.0, partials=((1, 1.0), (4.0, 0.35), (10.0, 0.1))),
                 rep * 1.5 + j * 0.25)
write("alarm_marimba.wav", marimba)


def chirp(f_start, f_peak, f_end, secs, amp=0.8, vibrato=0.0):
    """一聲鳥叫：先上揚再下滑的頻率曲線，加一點顫音與泛音。"""
    n = int(RATE * secs)
    out, phase = [], 0.0
    for i in range(n):
        x = i / n
        base = f_start + (f_peak - f_start) * (x / 0.35) if x < 0.35 else f_peak + (f_end - f_peak) * ((x - 0.35) / 0.65)
        freq = base * (1 + vibrato * math.sin(2 * math.pi * 55 * i / RATE))
        phase += 2 * math.pi * freq / RATE
        env = math.sin(math.pi * x) ** 1.5
        out.append(amp * env * (math.sin(phase) + 0.15 * math.sin(2 * phase)) / 1.15)
    return out


def bird_song(seed):
    import random
    rnd = random.Random(seed)
    song = silence(3.0)
    t = 0.05
    # 鳥 A：清脆短叫 + 快速顫鳴
    while t < 1.3:
        f = rnd.uniform(3200, 3800)
        mix_into(song, chirp(f * 0.85, f * 1.25, f * 0.9, rnd.uniform(0.07, 0.11), 0.75, 0.02), t)
        t += rnd.uniform(0.11, 0.16)
    for k in range(8):  # 顫鳴
        mix_into(song, chirp(4200, 4800, 3900, 0.045, 0.6), 1.45 + k * 0.055)
    # 鳥 B：較低、拉長的兩聲回應
    mix_into(song, chirp(2400, 3300, 2100, 0.28, 0.7, 0.03), 2.1)
    mix_into(song, chirp(2600, 3500, 2300, 0.24, 0.7, 0.03), 2.5)
    return song


# 8. 小鳥：兩隻鳥一叫一答
write("alarm_birds.wav", bird_song(7))

print("ok ->", OUT)
