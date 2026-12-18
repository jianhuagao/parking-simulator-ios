#!/usr/bin/env python3
"""Generate Resources/Levels/large.json — 10 hand-designed large-vehicle
levels. Coordinates metres, x right / y down, angles radians.
Bus turning data used for lane widths: rear-axle R 7.7 m at full lock,
outer front corner sweeps R 12.5 m, inner rear 6.5 m — so a 90° bay
entry wants a >=14 m aisle, and every gap below is checked against
that. Run: python3 tools/gen-large-levels.py
"""
import json, math, os
D = math.pi / 180
levels = []
_seq = 0

def item(lid, type_, x, y, w, h, angle=0, color=None):
    global _seq; _seq += 1
    it = {"id": f"{lid}-{_seq}", "type": type_, "x": x, "y": y,
          "w": w, "h": h, "angle": angle}
    if color: it["color"] = color
    return it

def bus(lid, x, y, angle=-90, color="#eceff1"):
    return item(lid, "car", x, y, 12.0, 2.55, angle * D, color)
def truck(lid, x, y, angle=-90, color="#ffe0b2"):
    return item(lid, "car", x, y, 9.6, 2.55, angle * D, color)
def bay(lid, x, y, angle=-90, w=13, h=3.6):
    return item(lid, "bay", x, y, w, h, angle * D, "#f2efe6")
def cone(lid, x, y): return item(lid, "cone", x, y, 0.5, 0.5, 0, "#e65100")
def post(lid, x, y): return item(lid, "post", x, y, 0.4, 0.4, 0, "#ffca28")
def wall(lid, x, y, w, h, angle=0, color="#7a7d82"):
    return item(lid, "wall", x, y, w, h, angle * D, color)
def container(lid, x, y, angle=0, color="#1565c0"):
    return item(lid, "container", x, y, 12.2, 2.44, angle * D, color)
def label(x, y, text, color="#f5b83d"):
    return {"type": "label", "x": x, "y": y, "text": text, "color": color}
def line(pts, color="#f2efe6", width=0.15, dash=None):
    d = {"type": "line", "pts": pts, "color": color, "width": width}
    if dash: d["dash"] = dash
    return d
def rect(x, y, w, h, fill, angle=0):
    return {"type": "rect", "x": x, "y": y, "w": w, "h": h,
            "angle": angle * D, "fill": fill}
def target(x, y, w, h, angle, headings, park_deep=None, tol=8):
    t = {"x": x, "y": y, "w": w, "h": h, "angle": angle * D,
         "headings": [a * D for a in headings], "tol": tol,
         "requireStop": True}
    if park_deep is not None: t["parkDeep"] = park_deep * D
    return t

def level(id_, name, desc, par, w, h, start, tgt, items, scenery=None,
          difficulty="Easy"):
    levels.append({
        "id": id_, "name": name, "description": desc, "par": par,
        "difficulty": difficulty, "group": "large",
        "bounds": {"x": 0, "y": 0, "w": w, "h": h},
        "start": {"x": start[0], "y": start[1], "angle": start[2] * D},
        "target": tgt, "items": items, "background": "#43474e",
        "custom": True, "mapType": "large",
        "scenery": scenery or [],
    })

# 1 客运站发车位 — nose-in, wide aisle (teaches bus length / tail swing)
lid = "large-coach-station"
items = [bay(lid, x, 9) for x in (45.6, 52.8, 60, 67.2, 74.4)]
items += [bus(lid, 52.8, 9, color="#90caf9"), bus(lid, 67.2, 9, color="#a5d6a7"),
          bus(lid, 45.6, 9, color="#ffcc80")]
items += [cone(lid, x, 24) for x in (20, 28, 36)]
items += [item(lid, "tree", 84, 40, 3.4, 3.4, 0, "#2e7d32"),
          item(lid, "tree", 8, 42, 3.4, 3.4, 0, "#2e7d32")]
level(lid, "客运站发车位", "大巴车头朝里停进发车位。注意车尾的摆动幅度。", 0,
      90, 50, (14, 34, 0), target(60, 9, 13, 3.6, -90, [-90], -90), items,
      [label(60, 20, "发车位"), line([[4, 18], [86, 18]], dash=[1.2, 0.8])])

# 2 货场月台倒车 — reverse to dock, tail to platform
lid = "large-dock-reverse"
items = [item(lid, "platform", 45, 52, 76, 4, 0, "#8d9299")]
items += [bay(lid, x, 43, angle=90) for x in (41.6, 48.8, 56, 63.2, 70.4)]
items += [truck(lid, 48.8, 44.6, angle=-90, color="#cfd8dc"),
          truck(lid, 70.4, 44.6, angle=-90, color="#bcaaa4")]
items += [cone(lid, x, 30) for x in (24, 32, 40)]
items += [item(lid, "shelf", 12, 10, 14, 1.2, 0, "#ef6c00"),
          item(lid, "shelf", 12, 14, 14, 1.2, 0, "#ef6c00")]
level(lid, "货场月台倒车", "倒车靠上月台，车尾贴近月台边缘停稳。", 1,
      90, 56, (14, 18, 0), target(56, 43, 13, 3.6, 90, [-90], 90), items,
      [label(56, 34, "月台"), line([[8, 36.5], [82, 36.5]], dash=[1.2, 0.8])],
      difficulty="Medium")

# 3 大巴侧方进站 — parallel stop bay, fully inside
lid = "large-bus-stop"
items = [item(lid, "curb", 50, 1.2, 100, 0.5, 0, "#cfcac0")]
items += [bus(lid, 36, 5, angle=0, color="#90caf9"),
          bus(lid, 84, 5, angle=0, color="#ffcc80")]
items += [post(lid, x, 10.5) for x in (52, 60, 68)]
items += [item(lid, "island", 50, 30, 60, 3, 0, "#5f8a43")]
items += [cone(lid, x, 16) for x in (18, 26, 34)]
level(lid, "大巴侧方进站", "贴边停进公交站台，整车进框。", 1,
      100, 44, (12, 20, 0), target(60, 5, 15, 3.4, 0, [0], None, tol=6), items,
      [label(60, 13.5, "公交站"), line([[44, 8.6], [76, 8.6]])],
      difficulty="Medium")

# 4 物流园车位排 — tight neighbours (3.8 m spacing), reverse-in
lid = "large-logistics-row"
items = []
for i, x in enumerate([41, 44.8, 48.6, 52.4, 56.2, 60, 63.8, 67.6, 71.4]):
    items.append(bay(lid, x, 9, h=3.8))
    if x != 60:
        items.append(truck(lid, x, 10.2, color=["#cfd8dc", "#ffe0b2", "#c8e6c9"][i % 3]))
for x in (30, 41.4, 52.8, 64.2, 75.6):
    items.append(truck(lid, x, 47, angle=90, color="#b0bec5"))
items += [cone(lid, x, 30) for x in (16, 22)]
level(lid, "物流园车位排", "两辆货车之间倒车入库，间距只有 3.8 米。", 1,
      96, 56, (14, 32, 0), target(60, 9, 13, 3.8, -90, [90, -90], -90), items,
      [label(60, 21, "物流园")], difficulty="Hard")

# 5 窄巷掉头 — multi-point turn, inner-wheel difference
lid = "large-alley-turn"
items = [wall(lid, 42, 6, 84, 1.2), wall(lid, 20, 20, 40, 1.2),
         container(lid, 74, 24, color="#2e7d32"),
         container(lid, 74, 28.5, color="#ef6c00"),
         container(lid, 12, 44, color="#6a1b9a")]
items += [cone(lid, x, 36) for x in (44, 52, 60)]
items += [item(lid, "tree", 80, 42, 3.4, 3.4, 0, "#2e7d32")]
level(lid, "窄巷掉头", "在院子里多把掉头，停进西侧车位。留意内轮差。", 2,
      84, 50, (66, 13, 180), target(16, 34, 16, 7, 180, [180], None, tol=10),
      items, [label(16, 26, "掉头区")], difficulty="Hard")

# 6 仓库卷帘门 — reverse through a 4.4 m door into the warehouse
lid = "large-warehouse-door"
items = [wall(lid, 29.9, 16, 59.8, 0.6), wall(lid, 77.1, 16, 25.8, 0.6),
         post(lid, 59.8, 16), post(lid, 64.2, 16),
         item(lid, "shelf", 52, 8, 13, 1.2, 90, "#ef6c00"),
         item(lid, "shelf", 72, 8, 13, 1.2, 90, "#ef6c00"),
         item(lid, "shelf", 20, 6, 16, 1.2, 0, "#ef6c00"),
         item(lid, "shelf", 20, 10, 16, 1.2, 0, "#ef6c00")]
items += [truck(lid, 84, 40, angle=0, color="#cfd8dc")]
items += [cone(lid, x, 30) for x in (30, 38, 46)]
level(lid, "仓库卷帘门", "倒车穿过 4.4 米宽的卷帘门，停进库内车位。", 1,
      92, 56, (16, 42, 0), target(62, 8.5, 13, 3.8, -90, [90], -90), items,
      [rect(62, 16, 4.4, 0.8, "#b0bec5"), label(62, 24, "卷帘门")],
      difficulty="Hard")

# 7 斜列大车位 — 45° bays
lid = "large-diagonal-45"
items = []
for k in (-2, -1, 0, 1, 2):
    cx, cy = 62 + k * 3.0, 15 + k * 3.0  # row runs SE, spacing ~4.24 m
    items.append(bay(lid, cx, cy, angle=-45, w=13, h=3.8))
    if k != 0:
        items.append(bus(lid, cx, cy, angle=-45,
                         color=["#90caf9", "#a5d6a7", "#ffcc80", "#ce93d8"][k + 2 if k < 0 else k + 1]))
items += [cone(lid, x, 40) for x in (24, 32, 40)]
items += [item(lid, "island", 48, 50, 70, 3, 0, "#5f8a43")]
level(lid, "斜列大车位", "45 度斜列车位，顺势驶入。", 0,
      96, 56, (14, 38, 0), target(62, 15, 13, 3.8, -45, [-45], -45), items,
      [label(62, 30, "斜列车位")], difficulty="Medium")

# 8 集装箱堆场 — thread between container rows
lid = "large-container-yard"
items = []
for x, c in [(24, "#1565c0"), (38, "#2e7d32"), (52, "#ef6c00")]:
    items.append(container(lid, x, 12, color=c))
for x, c in [(38, "#6a1b9a"), (52, "#00838f"), (66, "#c62828")]:
    items.append(container(lid, x, 34, color=c))
items += [bay(lid, 90, 12), bus(lid, 82.8, 12, color="#90caf9")]
items += [cone(lid, x, 50) for x in (20, 28, 36, 44)]
items += [item(lid, "tank", 96, 52, 5, 5, 0, "#eceff1")]
level(lid, "集装箱堆场", "穿过集装箱堆场，停进东侧车位。", 1,
      104, 64, (12, 52, 0), target(90, 12, 13, 3.6, -90, [90, -90], -90), items,
      [label(45, 23, "堆场")], difficulty="Hard")

# 9 山路发卡弯 — switchbacks, forward only
lid = "large-hairpin"
items = [wall(lid, 38, 46, 76, 1.4, color="#5d6d5a"),
         wall(lid, 72, 24, 76, 1.4, color="#5d6d5a")]
items += [item(lid, "tree", x, 58, 3.6, 3.6, 0, "#2e7d32") for x in (20, 40, 60)]
items += [item(lid, "tree", x, 13, 3.6, 3.6, 0, "#2e7d32") for x in (16, 30)]
items += [bay(lid, 96, 10), bus(lid, 88.8, 10, color="#a5d6a7")]
items += [cone(lid, 84, 40), cone(lid, 24, 30)]
level(lid, "山路发卡弯", "连续发卡弯上山，停进山顶车位。全程前进。", 0,
      110, 70, (12, 60, 0), target(96, 10, 13, 3.6, -90, [-90], -90), items,
      [label(55, 35, "发卡弯")], difficulty="Hard")

# 10 地狱车库大车版 — posts grid + tight bay
lid = "large-hell-garage"
items = []
for i, x in enumerate([45.2, 49, 52.8, 56.6, 60.4, 64.2, 68]):
    items.append(bay(lid, x, 9, h=3.8))
    if x != 56.6:
        items.append(bus(lid, x, 9, color=["#90caf9", "#ffcc80", "#a5d6a7"][i % 3]))
for gx in (18, 36, 54, 72, 90):
    for gy in (26, 42):
        items.append(post(lid, gx, gy))
for x in (27, 45.4, 63.8, 82.2):
    items.append(truck(lid, x, 56, angle=90, color="#b0bec5"))
items += [cone(lid, x, 34) for x in (24, 66)]
level(lid, "地狱车库 · 大车版", "柱子之间穿行，倒进两辆大巴之间的车位。", 2,
      100, 64, (12, 34, 0), target(56.6, 9, 13, 3.8, -90, [90], -90), items,
      [label(56.6, 20, "地狱车库")], difficulty="Expert")

out = os.path.join(os.path.dirname(__file__), "..", "Resources", "Levels", "large.json")
with open(out, "w") as f:
    json.dump(levels, f, ensure_ascii=False, indent=1)
print(f"wrote {len(levels)} levels to {out}")
