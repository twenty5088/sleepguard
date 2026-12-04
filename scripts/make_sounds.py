"""產生 App 內建音效（44.1 kHz、單聲道、16-bit）。用法：python scripts/make_sounds.py"""
import math, os, struct, wave

RATE = 44100
OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "SleepGuard", "Resources")


def tone(freq, secs, amp=0.9):
    n = int(RATE * secs)
    fade = int(RATE * 0.01)
    out = []
    for i in range(n):
        env = min(1.0, i / fade, (n - i) / fade)
        out.append(amp * env * math.sin(2 * math.pi * freq * i / RATE))
    return out


def write(name, samples):
    with wave.open(os.path.join(OUT, name), "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, s)) * 32767)) for s in samples))


alarm = []
for _ in range(6):  # 高低交替 0.25 秒 × 12 = 3 秒循環
    alarm += tone(880, 0.25) + tone(1320, 0.25)
write("alarm.wav", alarm)
write("chime.wav", tone(660, 0.3, 0.6) + tone(990, 0.3, 0.6))
write("silence.wav", [0.0] * RATE)
print("ok")
