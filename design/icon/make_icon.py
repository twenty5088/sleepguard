"""睡眠守護 App 圖示：深藍夜空漸層＋白色盾牌＋盾內月亮與一顆星。4 倍超取樣後縮小。
用法：python design/icon/make_icon.py <out.png> [size]"""
import sys
from PIL import Image, ImageDraw

S = 4


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


def make(size=1024):
    W = size * S
    u = W / 1024
    img = Image.new("RGB", (W, W))
    d = ImageDraw.Draw(img)
    for y in range(W):
        d.line([(0, y), (W, y)], fill=lerp((18, 32, 74), (52, 86, 160), y / (W - 1)))
    # 盾牌
    cx = W / 2
    top, mid, bottom, half = 190 * u, 560 * u, 860 * u, 300 * u
    shield = [(cx - half, top + 40 * u), (cx, top), (cx + half, top + 40 * u), (cx + half, mid),
              (cx + half * 0.55, mid + 180 * u), (cx, bottom), (cx - half * 0.55, mid + 180 * u), (cx - half, mid)]
    d.polygon(shield, fill=(245, 247, 252))
    # 月亮（大圓減去偏移圓）
    r = 150 * u
    mx, my = cx - 10 * u, 500 * u
    d.ellipse([mx - r, my - r, mx + r, my + r], fill=(255, 196, 61))
    off = 85 * u
    d.ellipse([mx - r + off, my - r - 40 * u, mx + r + off, my + r - 40 * u], fill=(245, 247, 252))
    # 星星
    sx, sy, sr = cx + 140 * u, 360 * u, 34 * u
    d.polygon([(sx, sy - sr), (sx + sr * 0.3, sy - sr * 0.3), (sx + sr, sy), (sx + sr * 0.3, sy + sr * 0.3),
               (sx, sy + sr), (sx - sr * 0.3, sy + sr * 0.3), (sx - sr, sy), (sx - sr * 0.3, sy - sr * 0.3)],
              fill=(255, 196, 61))
    return img.resize((size, size), Image.LANCZOS)


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "icon.png"
    make(int(sys.argv[2]) if len(sys.argv) > 2 else 1024).save(out)
    print(out)
