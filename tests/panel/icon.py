# icon.py 透明底正脸.png 输出.icns：浅色圆角底 + 猫，按 macOS 图标网格（1024 里占 824）
import subprocess, sys, tempfile, os
from PIL import Image, ImageChops, ImageDraw, ImageFilter
src, dst = sys.argv[1:]; S = 2048; B = 1648; M = (S - B) // 2; n = 5.0
half = [((x + .5) / B * 2 - 1) for x in range(B)]
mask = Image.new('L', (B, B)); d = ImageDraw.Draw(mask)                       # 连续曲率圆角
for y, v in enumerate(half): w = (1 - abs(v) ** n) ** (1 / n) * B / 2; d.line([(B / 2 - w, y), (B / 2 + w - 1, y)], fill=255)
top, bot = (240, 244, 249), (196, 210, 227)
bg = Image.new('RGB', (1, B)); [bg.putpixel((0, y), tuple(round(a + (b - a) * y / B) for a, b in zip(top, bot))) for y in range(B)]; tile = bg.resize((B, B)).convert('RGBA')
cat = Image.open(src).convert('RGBA'); k = round(B * 1.04); cat = cat.resize((k, k), Image.LANCZOS); at = ((B - k) // 2, B - k + 90)
lay = Image.new('RGBA', (B, B)); lay.paste(cat, at)
sh = Image.new('RGBA', (B, B), (70, 84, 108, 0)); sh.putalpha(lay.getchannel('A').filter(ImageFilter.GaussianBlur(38)).point(lambda a: a * .38)); tile.alpha_composite(sh); tile.alpha_composite(lay)
tile.putalpha(mask); out = Image.new('RGBA', (S, S)); f = Image.new('L', (S, S)); f.paste(mask, (M, M + 20))
drop = Image.new('RGBA', (S, S), (0, 0, 0, 0)); drop.putalpha(f.filter(ImageFilter.GaussianBlur(20)).point(lambda a: a * .3)); out.alpha_composite(drop); out.alpha_composite(tile, (M, M))
with tempfile.TemporaryDirectory() as t:
    s = t + '/AppIcon.iconset'; os.mkdir(s)
    for p in (16, 32, 128, 256, 512):
        for m in (1, 2): out.resize((p * m, p * m), Image.LANCZOS).save(f"{s}/icon_{p}x{p}{'@2x' if m == 2 else ''}.png")
    subprocess.run(['iconutil', '-c', 'icns', s, '-o', dst], check=True)
if len(sys.argv) == 3 and os.environ.get('SHEET'):
    W = Image.new('RGB', (1100, 560), '#e9e9ec'); W.paste('#2a2a2e', (550, 0, 1100, 560)); x = 20
    for ox in (0, 550):
        for p, X, Y in ((400, 20, 20), (64, 440, 40), (32, 440, 130), (16, 440, 190)): i = out.resize((p, p), Image.LANCZOS); W.paste(i, (ox + X, Y), i)
    W.save(os.environ['SHEET'])
