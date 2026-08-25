#!/usr/bin/env python3
"""把 odyssey-replay 导出的 build/replay.json 渲染成带调试叠层的 GIF。

这是「没有 Mac 也能看到引擎在跑」的验证工具，不是游戏渲染层。
坐标换算严格照 docs/02-实现规格书.md §3.1：
    screenX = x - cameraX
    screenY = GROUND_BASE_Y + y + z      （从屏幕底部往上量）
    绘制顺序 = -y（远的先画，由 Swift 侧已排好）
"""
import json, pathlib, sys
from PIL import Image, ImageDraw, ImageFont

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".")
d = json.loads((ROOT / "build/replay.json").read_text())

W, H = int(d["viewWidth"]), d["designHeight"]      # 1170 x 540 逻辑像素
GB, SC = d["groundBaseY"], d["canvasScale"]
SPRITE = 768 // SC                                  # 768@3x -> 256 逻辑
OUT_W = 660                                         # GIF 宽度
STEP = 3                                            # 隔帧采样 -> 20fps

BG_SKY, BG_GND = (28, 25, 34), (46, 38, 40)
C_BAND, C_HURT, C_HIT, C_GATE = (86, 132, 168), (92, 150, 220), (226, 84, 66), (214, 160, 84)
C_CANCEL, C_BUF, C_DIM = (120, 210, 140), (232, 190, 96), (150, 140, 132)
CHARS = {1: "odysseus"}
def char_of(i): return CHARS.get(i, "trojan")

cache = {}
def sprite(cid, action, img, flip):
    k = (cid, action, img, flip)
    if k in cache: return cache[k]
    p = ROOT / "assets/placeholder" / cid / action / f"{cid}_{action}_{img}.png"
    if not p.exists():
        p = ROOT / "assets/placeholder" / cid / "idle" / f"{cid}_idle_001.png"
    im = Image.open(p).convert("RGBA").resize((SPRITE, SPRITE), Image.LANCZOS)
    if flip: im = im.transpose(Image.FLIP_LEFT_RIGHT)
    cache[k] = im
    return im

def _font(sz):
    for p in ("/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
              "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"):
        try: return ImageFont.truetype(p, sz)
        except Exception: pass
    return ImageFont.load_default()
font, font_s = _font(17), _font(13)

def render(fr):
    im = Image.new("RGB", (W, H), BG_SKY)
    dr = ImageDraw.Draw(im, "RGBA")
    cam = fr["camLeft"]

    def py(depth, z=0.0): return H - (GB + depth + z)   # 逻辑纵深/高度 -> PIL y

    # 地面 + 可行走纵深带
    dr.rectangle([0, py(fr["bandMax"]), W, H], fill=BG_GND)
    dr.rectangle([0, py(fr["bandMax"]), W, py(fr["bandMin"])], fill=C_BAND + (42,))
    for depth, dash in ((fr["bandMin"], 6), (fr["bandMax"], 6)):
        y = py(depth)
        for x in range(0, W, dash * 2):
            dr.line([x, y, x + dash, y], fill=C_BAND + (200,), width=2)

    # 世界刻度（每 200 逻辑像素）
    for wx in range(0, d["stageWidth"], 200):
        sx = wx - cam
        if -40 < sx < W:
            dr.line([sx, py(fr["bandMax"]), sx, py(fr["bandMax"]) + 8], fill=(120, 106, 100))
            dr.text((sx + 3, py(fr["bandMax"]) + 8), str(wx), fill=(126, 112, 106), font=font_s)

    # 卷轴门
    if fr.get("gate") is not None:
        gx = fr["gate"] - cam
        dr.line([gx, 0, gx, H], fill=C_GATE + (210,), width=3)
        dr.text((gx + 8, 44), "SCROLL GATE", fill=C_GATE, font=font_s)

    # 实体（Swift 侧已按 -y 排好序）
    for e in fr["ents"]:
        sx, fy = e["x"] - cam, py(e["y"], e["z"])
        im.paste(sp := sprite(char_of(e["id"]), e["state"], e["img"], e["facing"] < 0),
                 (int(sx - SPRITE / 2), int(fy - SPRITE)), sp)
        # 地面投影点（显示纵深所在，与 z 无关）
        gy = py(e["y"])
        dr.ellipse([sx - 13, gy - 4, sx + 13, gy + 4], fill=(0, 0, 0, 90))
        for b in e["hurt"]:
            dr.rectangle([sx + b["x"], fy - b["y"] - b["h"], sx + b["x"] + b["w"], fy - b["y"]],
                         outline=C_HURT + (190,), width=2)
        for b in e["hit"]:
            dr.rectangle([sx + b["x"], fy - b["y"] - b["h"], sx + b["x"] + b["w"], fy - b["y"]],
                         fill=C_HIT + (60,), outline=C_HIT, width=2)

    # HUD —— 两行：场景 / 状态机内部
    dr.rectangle([0, 0, W, 62], fill=(18, 16, 20, 232))
    p = next(e for e in fr["ents"] if e["id"] == 1)
    dr.text((12, 7), f"f{fr['f']:>4}  {fr['scene']}", fill=(232, 224, 210), font=font)
    dr.text((W - 300, 9), f"x{p['x']:>7.1f}  y{p['y']:>5.1f}  z{p['z']:>5.1f}",
            fill=C_DIM, font=font_s)

    total = f"/{p['total']}" if p["total"] else " (loop)"
    x = 12
    dr.text((x, 36), "STATE", fill=C_DIM, font=font_s); x += 48
    dr.text((x, 34), p["state"], fill=(238, 208, 150), font=font)
    x += max(78, len(p["state"]) * 10)
    dr.text((x, 36), f"{p['frame']}{total}", fill=C_DIM, font=font_s); x += 74
    if p["active"]:
        dr.rectangle([x, 34, x + 62, 52], fill=C_HIT + (210,))
        dr.text((x + 8, 36), "ACTIVE", fill=(255, 240, 236), font=font_s); x += 72
    if p["cancelOpen"]:
        dr.rectangle([x, 34, x + 86, 52], outline=C_CANCEL, width=2)
        dr.text((x + 7, 36), "CANCEL OK", fill=C_CANCEL, font=font_s); x += 96
    if p.get("buffered"):
        dr.rectangle([x, 34, x + 118, 52], outline=C_BUF, width=2)
        dr.text((x + 7, 36), f"BUF {p['buffered']}", fill=C_BUF, font=font_s)
    return im.resize((OUT_W, int(OUT_W * H / W)), Image.LANCZOS)

frames = d["frames"][::STEP]
imgs = [render(f).quantize(colors=64, method=Image.MEDIANCUT, dither=Image.NONE)
        for f in frames]
out = ROOT / "build/replay.gif"
imgs[0].save(out, save_all=True, append_images=imgs[1:],
             duration=int(1000 / d["logicFPS"] * STEP), loop=0, optimize=True)
print(f"{len(imgs)} 帧 -> {out}  ({out.stat().st_size // 1024} KB)")

stills = ROOT / "build/stills"; stills.mkdir(exist_ok=True)
for n in (95, 155, 222, 300, 396, 466, 552):
    render(d["frames"][n - 1]).save(stills / f"f{n:03d}.png")
print("关键帧:", ", ".join(f"f{n}" for n in (95, 155, 222, 300, 396, 466, 552)))
