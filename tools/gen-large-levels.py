#!/usr/bin/env python3
"""Generate Resources/Levels/large.json — 10 hand-designed large-vehicle
levels. Coordinates metres, x right / y down, angles radians.
Bus turning data: rear-axle R 7.7 m at full lock, outer front
corner sweeps R 12.5 m, inner rear 6.5 m. Aisle widths below are
deliberately under the comfortable >=14 m; feasibility of every
pocket is proven in core-tests via PocketCheck.entryFeasible.
Run: python3 tools/gen-large-levels.py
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


# Difficulty design (2026-12-18 redo): the pocket is the challenge.
# Bay pitch 3.3 m => 0.75 m body clearance per side for a 2.55 m bus
# (mirror-to-mirror ~0.24 m). Neighbours on BOTH sides, staggered
# toward the mouth so they protrude and clip the swing; a post on one
# mouth corner just outside the mirror line; an offset opposite row
# (containers / parked trucks) whose end stops near the bay
# centreline, compressing the aisle to ~11-13 m so the nose can only
# swing one way and entry needs a shuffle on the hard tiers.
# Every level is checked by core-tests: validate clean, parked pose
# clear, and PocketCheck.entryFeasible for the 12 m bus.

# 1 客运站发车位 — reverse-in tight pocket, opposite containers
lid = "large-coach-station"
items = [bay(lid, x, 9, h=3.4) for x in (53.2, 56.6, 60, 63.4, 66.8)]
items += [bus(lid, 53.2, 9.4, color="#ffcc80"),
          bus(lid, 56.6, 9.9, angle=90, color="#90caf9"),
          bus(lid, 63.4, 9.9, color="#a5d6a7"),
          bus(lid, 66.8, 9.4, angle=90, color="#ce93d8")]
items += [post(lid, 61.79, 15.8)]
items += [container(lid, 40, 29, color="#1565c0"),
          container(lid, 52.4, 29, color="#2e7d32"),
          truck(lid, 72, 31, angle=90, color="#b0bec5")]
items += [cone(lid, x, 22) for x in (20, 28, 36)]
items += [item(lid, "tree", 84, 42, 3.4, 3.4, 0, "#2e7d32"),
          item(lid, "tree", 8, 44, 3.4, 3.4, 0, "#2e7d32")]
level(lid, "客运站发车位", "两辆大巴之间只有 3.4 米间距，倒车挤进发车位，库角还有柱子、对面集装箱压缩摆头。", 1,
      90, 50, (14, 24, 0), target(60, 9, 13, 3.4, -90, [90], -90), items,
      [label(60, 20, "发车位"), line([[4, 18], [86, 18]], dash=[1.2, 0.8])])

# 2 货场月台倒车 — reverse to dock between trucks, containers opposite
lid = "large-dock-reverse"
items = [item(lid, "platform", 45, 52, 76, 4, 0, "#8d9299")]
items += [bay(lid, x, 43, angle=90, h=3.3) for x in (49.4, 52.7, 56, 59.3, 62.6)]
items += [truck(lid, 49.4, 43.4, angle=90, color="#ffe0b2"),
          truck(lid, 52.7, 40.9, angle=-90, color="#cfd8dc"),
          truck(lid, 59.3, 40.9, angle=90, color="#bcaaa4"),
          truck(lid, 62.6, 43.4, angle=-90, color="#c8e6c9")]
items += [post(lid, 57.79, 36.2)]
items += [container(lid, 37, 24, color="#ef6c00"),
          container(lid, 49.4, 24, color="#1565c0"),
          truck(lid, 68, 22, angle=0, color="#b0bec5")]
items += [cone(lid, x, 31) for x in (24, 32, 40)]
items += [item(lid, "shelf", 12, 8, 14, 1.2, 0, "#ef6c00"),
          item(lid, "shelf", 12, 12, 14, 1.2, 0, "#ef6c00")]
level(lid, "货场月台倒车", "两辆货车之间倒车靠上月台，对面集装箱压缩摆头空间，车尾贴近月台边缘停稳。", 2,
      90, 56, (14, 16, 0), target(56, 43, 13, 3.3, 90, [-90], 90), items,
      [label(56, 33, "月台"), line([[8, 34.5], [82, 34.5]], dash=[1.2, 0.8])],
      difficulty="Medium")

# 3 大巴侧方进站 — tight parallel gap, opposite row compresses street
lid = "large-bus-stop"
items = [item(lid, "curb", 50, 1.2, 100, 0.5, 0, "#cfcac0")]
items += [bus(lid, 46, 5, angle=0, color="#90caf9"),
          bus(lid, 74, 5, angle=180, color="#ffcc80")]
items += [post(lid, x, 12.5) for x in (52, 68)]
items += [bus(lid, 48, 18, angle=0, color="#a5d6a7"),
          bus(lid, 61, 18, angle=0, color="#ce93d8")]
items += [item(lid, "island", 50, 26, 60, 3, 0, "#5f8a43")]
items += [cone(lid, x, 20) for x in (24, 32, 40)]
level(lid, "大巴侧方进站", "站台空位只比车长多 4 米，前后大巴贴紧，对面还有停放车辆压缩街道。整车进框。", 2,
      100, 44, (12, 20, 0), target(60, 5, 15.8, 3.4, 0, [0], None, tol=6), items,
      [label(60, 9.2, "公交站"), line([[50, 8.6], [70, 8.6]])],
      difficulty="Medium")

# 4 物流园车位排 — 3.35 m pitch, reverse-in, containers opposite
lid = "large-logistics-row"
items = []
for i, x in enumerate([46.6, 49.95, 53.3, 56.65, 60, 63.35, 66.7, 70.05, 73.4]):
    items.append(bay(lid, x, 9, h=3.35))
    if x != 60:
        adj = abs(x - 60) < 3.4
        items.append(truck(lid, x, 10.9 if adj else 9.6,
                           angle=90 if i % 2 else -90,
                           color=["#cfd8dc", "#ffe0b2", "#c8e6c9"][i % 3]))
items += [post(lid, 61.79, 15.8)]
items += [container(lid, 41, 30, color="#1565c0"),
          container(lid, 53.4, 30, color="#ef6c00"),
          container(lid, 74, 30, color="#2e7d32")]
items += [cone(lid, x, 22) for x in (16, 22)]
level(lid, "物流园车位排", "货车间距只有 3.35 米，对面集装箱把通道压到 13 米，倒车入库要分步平移。", 2,
      96, 56, (14, 24, 0), target(60, 9, 13, 3.35, -90, [90, -90], -90), items,
      [label(60, 20, "物流园")], difficulty="Hard")

# 5 窄巷掉头 — multi-point turn into a tight west pocket
lid = "large-alley-turn"
items = [wall(lid, 42, 6, 84, 1.2), wall(lid, 20, 20, 40, 1.2),
         container(lid, 74, 24, color="#2e7d32"),
         container(lid, 74, 28.5, color="#ef6c00"),
         container(lid, 12, 47, color="#6a1b9a")]
items += [bay(lid, 9, 30.6, angle=180, h=3.4),
          bay(lid, 9, 34, angle=180, h=3.4),
          bay(lid, 9, 37.4, angle=180, h=3.4),
          bus(lid, 10, 30.6, angle=180, color="#90caf9"),
          bus(lid, 10, 37.4, angle=0, color="#ffcc80"),
          post(lid, 15.8, 35.79),
          container(lid, 30, 28, angle=90, color="#1565c0")]
items += [cone(lid, x, 40) for x in (44, 52, 60)]
items += [item(lid, "tree", 80, 44, 3.4, 3.4, 0, "#2e7d32")]
level(lid, "窄巷掉头", "在院子里多把掉头，倒车挤进西侧两辆大巴之间的车位，库角有柱、对面有集装箱。留意内轮差。", 3,
      84, 50, (66, 13, 180), target(9, 34, 13, 3.4, 180, [0], 180, tol=8),
      items, [label(24, 42, "掉头区")], difficulty="Hard")

# 6 仓库卷帘门 — reverse through a 3.6 m door, shelves form the pocket
lid = "large-warehouse-door"
items = [wall(lid, 29.1, 16, 58.2, 0.6), wall(lid, 76.9, 16, 30.2, 0.6),
         post(lid, 58.2, 16), post(lid, 61.8, 16),
         item(lid, "shelf", 57.4, 8, 13, 1.2, 90 * D, "#ef6c00"),
         item(lid, "shelf", 62.6, 8, 13, 1.2, 90 * D, "#ef6c00"),
         item(lid, "shelf", 20, 6, 16, 1.2, 0, "#ef6c00"),
         item(lid, "shelf", 20, 10, 16, 1.2, 0, "#ef6c00")]
items += [truck(lid, 54, 34, angle=0, color="#cfd8dc"),
          container(lid, 78, 30, color="#1565c0")]
items += [cone(lid, x, 26) for x in (30, 38, 46)]
level(lid, "仓库卷帘门", "倒车穿过 3.6 米宽的卷帘门，库内货架只留 4 米宽的口袋，对面货车压缩摆头。", 2,
      92, 56, (16, 44, 0), target(60, 8.5, 13, 3.4, -90, [90], -90), items,
      [rect(60, 16, 3.6, 0.8, "#b0bec5"), label(60, 21, "卷帘门")],
      difficulty="Hard")

# 7 斜列大车位 — 45° reverse-in bays at 3.4 m pitch
lid = "large-diagonal-45"
items = []
for k in (-2, -1, 0, 1, 2):
    cx, cy = 62 + k * 2.4, 15 + k * 2.4  # pitch ~3.4 m
    items.append(bay(lid, cx, cy, angle=-45, w=13, h=3.4))
    if k != 0:
        adj = abs(k) == 1
        items.append(bus(lid, cx - (0.64 if adj else 0.3),
                         cy + (0.64 if adj else 0.3), angle=-45,
                         color=["#90caf9", "#a5d6a7", "#ffcc80", "#ce93d8"][k + 2 if k < 0 else k + 1]))
items += [post(lid, 58.5, 21.1)]
items += [container(lid, 46, 34, angle=-45, color="#1565c0"),
          container(lid, 66, 44, angle=0, color="#2e7d32")]
items += [cone(lid, x, 44) for x in (24, 32, 40)]
items += [item(lid, "island", 40, 52, 56, 3, 0, "#5f8a43")]
level(lid, "斜列大车位", "45 度斜列车位间距 3.4 米，两侧大巴探出库口，倒车斜插进位，小心库角柱。", 1,
      96, 56, (14, 38, 0), target(62, 15, 13, 3.4, -45, [135], -45), items,
      [label(62, 30, "斜列车位")], difficulty="Medium")

# 8 集装箱堆场 — thread the yard into a tight east pocket
lid = "large-container-yard"
items = []
for x, c in [(24, "#1565c0"), (38, "#2e7d32"), (52, "#ef6c00")]:
    items.append(container(lid, x, 12, color=c))
for x, c in [(38, "#6a1b9a"), (52, "#00838f")]:
    items.append(container(lid, x, 34, color=c))
items += [bay(lid, 86.7, 12, h=3.3), bay(lid, 90, 12, h=3.3),
          bay(lid, 93.3, 12, h=3.3),
          bus(lid, 86.7, 12.9, angle=90, color="#90caf9"),
          bus(lid, 93.3, 12.9, color="#ffcc80"),
          post(lid, 91.79, 18.8),
          container(lid, 70, 31, color="#c62828"),
          container(lid, 82.4, 31, color="#00838f")]
items += [cone(lid, x, 50) for x in (20, 28, 36, 44)]
items += [item(lid, "tank", 98, 54, 5, 5, 0, "#eceff1")]
level(lid, "集装箱堆场", "穿过集装箱堆场，挤进东侧两辆大巴之间的车位，对面箱墙只留 11 米通道。", 2,
      104, 64, (12, 52, 0), target(90, 12, 13, 3.3, -90, [90, -90], -90), items,
      [label(45, 23, "堆场")], difficulty="Hard")

# 9 山路发卡弯 — switchbacks, tight summit pocket
lid = "large-hairpin"
items = [wall(lid, 38, 46, 76, 1.4, color="#5d6d5a"),
         wall(lid, 72, 24, 76, 1.4, color="#5d6d5a")]
items += [item(lid, "tree", x, 60, 3.6, 3.6, 0, "#2e7d32") for x in (20, 40, 60)]
items += [item(lid, "tree", x, 13, 3.6, 3.6, 0, "#2e7d32") for x in (16, 30)]
items += [bay(lid, 102, 8.6, angle=0, h=3.4),
          bay(lid, 102, 12, angle=0, h=3.4),
          bay(lid, 102, 15.4, angle=0, h=3.4),
          bus(lid, 101, 8.6, angle=0, color="#a5d6a7"),
          bus(lid, 101, 15.4, angle=180, color="#90caf9"),
          post(lid, 95.2, 13.79),
          container(lid, 82, 9, angle=90, color="#1565c0")]
items += [cone(lid, 84, 40), cone(lid, 24, 30)]
level(lid, "山路发卡弯", "连续发卡弯上山，山顶车位两侧停满大巴、库角有柱，倒车进位。", 1,
      110, 70, (12, 62, 0), target(102, 12, 13, 3.4, 0, [180], 0), items,
      [label(55, 35, "发卡弯")], difficulty="Hard")

# 10 地狱车库大车版 — posts grid + 3.3 m pocket + container wall
lid = "large-hell-garage"
items = []
for i, x in enumerate([46.7, 50, 53.3, 56.6, 59.9, 63.2, 66.5]):
    items.append(bay(lid, x, 9, h=3.3))
    if x != 56.6:
        adj = abs(x - 56.6) < 3.4
        items.append(bus(lid, x, 9.9 if adj else 9.4,
                         angle=90 if i % 2 else -90,
                         color=["#90caf9", "#ffcc80", "#a5d6a7"][i % 3]))
items += [post(lid, 58.39, 15.8)]
for gx in (18, 36, 72, 90):
    for gy in (26, 42):
        items.append(post(lid, gx, gy))
items.append(post(lid, 54, 42))
items += [container(lid, 38, 30, color="#1565c0"),
          container(lid, 50.4, 30, color="#c62828"),
          truck(lid, 78, 32, angle=90, color="#b0bec5")]
items += [cone(lid, x, 36) for x in (24, 66)]
level(lid, "地狱车库 · 大车版", "柱子之间穿行，倒进两辆大巴之间 3.3 米的车位，对面集装箱墙压缩通道。", 3,
      100, 64, (12, 38, 0), target(56.6, 9, 13, 3.3, -90, [90], -90), items,
      [label(56.6, 20, "地狱车库")], difficulty="Expert")

out = os.path.join(os.path.dirname(__file__), "..", "Resources", "Levels", "large.json")
with open(out, "w") as f:
    json.dump(levels, f, ensure_ascii=False, indent=1)
print(f"wrote {len(levels)} levels to {out}")
