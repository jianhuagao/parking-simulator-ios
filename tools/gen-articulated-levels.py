#!/usr/bin/env python3
"""Generate articulated campaign levels (phase 2):
Resources/Levels/semi.json (7) + trailer.json (4).

Targets are judged on the TRAILER body (tail/sides in the bay,
tractor free), so bay depth ~ trailer length and headings are
trailer headings. Start poses are tractor centres with the trailer
aligned behind — every start keeps the whole outfit inside bounds
(core-tests validate each level with its outfit vehicle).
Semi outfit ~17 m: maps 110-130 m, aisle >= 20 m for the swing.
"""
import json
import math
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
D = math.pi / 180


class Level:
    def __init__(self, lid, name, desc, par, w, h, start, target,
                 map_type, group, difficulty):
        self.d = {
            "id": lid, "name": name, "description": desc, "par": par,
            "difficulty": difficulty, "group": group,
            "bounds": {"x": 0, "y": 0, "w": w, "h": h},
            "start": {"x": start[0], "y": start[1], "angle": start[2] * D},
            "target": target, "items": [],
            "background": "#43474e", "custom": True, "mapType": map_type,
        }
        self.n = 0

    def item(self, typ, x, y, w, h, angle=0, color=None):
        self.n += 1
        it = {"id": f"{self.d['id']}-{self.n}", "type": typ, "x": x, "y": y,
              "w": w, "h": h, "angle": angle * D}
        if color:
            it["color"] = color
        self.d["items"].append(it)
        return self

    def bay(self, x, y, depth, width, angle):
        return self.item("bay", x, y, depth, width, angle, "#f2efe6")

    def trailer_prop(self, x, y, angle, color="#90a4ae"):
        # Parked semi trailer as a car item (nearest sprite = bus-ish
        # box; collision rect is exact).
        return self.item("car", x, y, 13.75, 2.55, angle, color)

    def car_prop(self, x, y, angle, color="#1565c0"):
        return self.item("car", x, y, 4.38, 1.83, angle, color)


def target(x, y, w, h, angle, headings, park_deep=None, tol=8,
           require_stop=True, label=None):
    t = {"x": x, "y": y, "w": w, "h": h, "angle": angle * D,
         "headings": [a * D for a in headings], "tol": tol,
         "requireStop": require_stop}
    if park_deep is not None:
        t["parkDeep"] = park_deep * D
    if label:
        t["label"] = label
    return t


def semi_levels():
    levels = []

    # 1 月台倒车入门: wide yard, reverse trailer tail to the dock.
    lv = Level("semi-dock-intro", "月台倒车入门",
               "把挂车尾倒向月台。先感受倒车时挂车往哪边折。", 1,
               110, 64, (32, 20, 0),
               target(76, 47.5, 14.5, 3.8, 90, [-90], park_deep=90),
               "large", "semi", "Easy")
    for x in (62, 69, 76, 83, 90):
        lv.bay(x, 47.5, 14.5, 3.8, 90)
    lv.trailer_prop(69, 47.5, 90, "#78909c").trailer_prop(83, 47.5, 90, "#a1887f")
    lv.item("platform", 76, 57.5, 44, 5)
    for x in (20, 34, 48):
        lv.item("cone", x, 34, 0.5, 0.5)
    levels.append(lv.d)

    # 2 集装箱堆场: S-path between container rows, reverse into top bay.
    lv = Level("semi-container-yard", "集装箱堆场",
               "穿过集装箱之间的通道，把挂车倒进顶排车位。", 2,
               124, 72, (30, 58, 0),
               target(96, 10, 14.5, 3.8, -90, [90], park_deep=-90),
               "large", "semi", "Medium")
    for x in (82, 89, 96, 103, 110):
        lv.bay(x, 10, 14.5, 3.8, -90)
    lv.trailer_prop(89, 10, 90, "#8d6e63").trailer_prop(103, 10, 90, "#607d8b")
    for x, y, c in [(34, 38, "#1565c0"), (52, 38, "#2e7d32"),
                    (70, 38, "#ef6c00"), (52, 22, "#6a1b9a"),
                    (34, 22, "#ad1457")]:
        lv.item("container", x, y, 12.2, 2.44, 0, c)
    lv.item("container", 88, 40, 12.2, 2.44, 90, "#00838f")
    for x in (44, 52, 104, 112):
        lv.item("cone", x, 58, 0.5, 0.5)
    levels.append(lv.d)

    # 3 物流园车位排: tight 4.2 m pitch between parked trailers.
    lv = Level("semi-logistics-row", "物流园车位排",
               "车位间距只有 4.2 米，两边都是挂车，慢慢折进去。", 2,
               116, 66, (30, 16, 0),
               target(72, 50, 14.5, 3.6, 90, [-90], park_deep=90),
               "large", "semi", "Hard")
    for i, x in enumerate([59.4, 63.6, 67.8, 72, 76.2, 80.4, 84.6]):
        lv.bay(x, 50, 14.5, 3.6, 90)
        if x != 72:
            lv.trailer_prop(x, 50, 90, ["#78909c", "#a1887f", "#90a4ae",
                                        "#b0bec5", "#8d6e63", "#607d8b"][i % 6])
    lv.item("platform", 72, 61, 40, 4)
    lv.item("shelf", 24, 52, 16, 1.2, 0, "#ef6c00")
    lv.item("shelf", 24, 56, 16, 1.2, 0, "#ef6c00")
    levels.append(lv.d)

    # 4 窄弯驶出: forward through an L bend to the EXIT box.
    lv = Level("semi-narrow-bend", "窄弯驶出",
               "向前开过窄弯，注意挂车内轮差，别让挂车蹭墙。", 0,
               120, 72, (28, 58, 0),
               target(102, 14, 16, 5, 0, [0], require_stop=False,
                      label="EXIT"),
               "large", "semi", "Medium")
    # Inner corner block + outer walls shaping the bend.
    lv.item("wall", 62, 40, 44, 1.2)
    lv.item("wall", 84, 52, 1.2, 26)
    lv.item("container", 40, 30, 12.2, 2.44, 0, "#1565c0")
    lv.item("container", 58, 30, 12.2, 2.44, 0, "#2e7d32")
    lv.item("container", 76, 30, 12.2, 2.44, 0, "#ef6c00")
    for x, y in [(96, 58), (104, 58), (96, 34), (104, 34)]:
        lv.item("post", x, y, 0.4, 0.4)
    levels.append(lv.d)

    # 5 斜列大车位 45°.
    lv = Level("semi-diagonal-45", "斜列大车位",
               "45° 斜列车位，挂车尾朝右上倒进去。", 1,
               118, 70, (30, 56, 0),
               target(84, 20, 14.5, 3.8, -45, [135], park_deep=-45),
               "large", "semi", "Medium")
    for dx, dy in [(-12, -12), (12, 12), (24, 24)]:
        lv.bay(84 + dx * 0.42, 20 + dy * 0.42, 14.5, 3.8, -45)
    lv.trailer_prop(84 - 5.0, 20 - 5.0, -45, "#78909c")
    lv.trailer_prop(84 + 5.0, 20 + 5.0, -45, "#a1887f")
    lv.bay(84, 20, 14.5, 3.8, -45)
    for x in (24, 40, 56):
        lv.item("cone", x, 40, 0.5, 0.5)
    lv.item("tank", 108, 56, 5, 5)
    levels.append(lv.d)

    # 6 仓库卷帘门: reverse through the door into the indoor bay.
    lv = Level("semi-warehouse-door", "仓库卷帘门",
               "倒车穿过卷帘门，把挂车停进库内车位。", 2,
               118, 72, (30, 18, 0),
               target(78, 52, 14.5, 3.8, 90, [-90], park_deep=90),
               "large", "semi", "Hard")
    # Warehouse front wall with a 6 m door gap at x=78.
    lv.item("wall", 39, 40, 78, 1.0)
    lv.item("wall", 99.5, 40, 37, 1.0)
    lv.item("shutter", 72.8, 40, 4.4, 0.5, 0, "#b0bec5")
    lv.item("shutter", 83.2, 40, 4.4, 0.5, 0, "#b0bec5")
    lv.bay(78, 52, 14.5, 3.8, 90)
    lv.item("shelf", 30, 56, 20, 1.2, 0, "#ef6c00")
    lv.item("shelf", 30, 62, 20, 1.2, 0, "#ef6c00")
    lv.item("shelf", 104, 56, 16, 1.2, 90, "#ef6c00")
    lv.trailer_prop(96, 52, 90, "#607d8b")
    lv.bay(96, 52, 14.5, 3.8, 90)
    levels.append(lv.d)

    # 7 地狱堆场: pillar grid + tight bay.
    lv = Level("semi-hell-yard", "地狱堆场",
               "柱子阵里穿行，最后停进两辆挂车之间的窄位。", 3,
               130, 76, (28, 62, 0),
               target(104, 16, 14.5, 3.5, -90, [90], park_deep=-90),
               "large", "semi", "Expert")
    for x in (96.6, 100.3, 104, 107.7, 111.4):
        lv.bay(x, 16, 14.5, 3.5, -90)
        if x != 104:
            lv.trailer_prop(x, 16, 90, "#78909c")
    for x in (44, 60, 76):
        for y in (28, 44, 60):
            if not (x == 76 and y == 60):
                lv.item("post", x, y, 0.5, 0.5)
    lv.item("container", 30, 24, 12.2, 2.44, 0, "#1565c0")
    lv.item("container", 58, 14, 12.2, 2.44, 0, "#ad1457")
    lv.item("tank", 118, 62, 6, 6)
    levels.append(lv.d)
    return levels


def trailer_levels():
    levels = []

    # 1 小拖车倒车入库.
    lv = Level("trailer-bay-intro", "小拖车倒车入库",
               "拖着小拖车倒进车位，拖车尾贴近后线。", 1,
               56, 36, (16, 12, 0),
               target(40, 29, 3.4, 2.5, 90, [-90], park_deep=90),
               "car", "trailer", "Easy")
    for x in (34.8, 37.4, 40, 42.6, 45.2):
        lv.bay(x, 29, 3.4, 2.5, 90)
    lv.car_prop(37.4, 29.4, 90, "#c62828").car_prop(42.6, 29.4, 90, "#1565c0")
    for x in (14, 22, 30):
        lv.item("cone", x, 20, 0.5, 0.5)
    levels.append(lv.d)

    # 2 侧方停车 (whole trailer in the parallel gap).
    lv = Level("trailer-parallel", "拖车侧方停车",
               "把小拖车完整停进两车之间的侧方位。", 1,
               54, 30, (14, 10, 0),
               target(38, 24.5, 4.6, 2.3, 0, [0]),
               "car", "trailer", "Medium")
    lv.car_prop(31.5, 24.5, 0, "#2e7d32").car_prop(44.5, 24.5, 0, "#6a1b9a")
    lv.bay(38, 24.5, 4.6, 2.3, 0)
    lv.item("curb", 38, 27.2, 30, 0.25)
    for x in (16, 24):
        lv.item("tree", x, 22, 2.2, 2.2)
    levels.append(lv.d)

    # 3 雪糕筒蛇形 + 入库.
    lv = Level("trailer-cone-slalom", "蛇形绕桩入库",
               "绕过雪糕筒，再把拖车倒进车位。", 1,
               60, 38, (13, 30, 0),
               target(48, 9, 3.4, 2.5, -90, [90], park_deep=-90),
               "car", "trailer", "Medium")
    for i, x in enumerate([22, 30, 38]):
        lv.item("cone", x, 22 if i % 2 == 0 else 14, 0.5, 0.5)
        lv.item("cone", x, 30 if i % 2 == 0 else 22, 0.5, 0.5)
    for x in (43.4, 48, 52.6):
        lv.bay(x, 9, 3.4, 2.5, -90)
    lv.car_prop(43.4, 8.6, -90, "#ef6c00").car_prop(52.6, 8.6, -90, "#00838f")
    levels.append(lv.d)

    # 4 窄巷掉头驶出.
    lv = Level("trailer-alley-exit", "窄巷拖车驶出",
               "在窄巷里把拖车带出去，别折叠过度。", 2,
               58, 34, (14, 26, 0),
               target(48, 9, 5.5, 3.2, 0, [0], require_stop=False,
                      label="EXIT"),
               "car", "trailer", "Hard")
    lv.item("wall", 30, 18, 34, 0.6)
    lv.item("wall", 40, 26, 0.6, 16)
    lv.item("hedge", 18, 8, 10, 1)
    lv.item("hedge", 30, 8, 8, 1)
    for x, y in [(46, 20), (52, 20)]:
        lv.item("post", x, y, 0.35, 0.35)
    levels.append(lv.d)
    return levels


def main():
    semi = semi_levels()
    trailer = trailer_levels()
    (ROOT / "Resources/Levels/semi.json").write_text(
        json.dumps(semi, ensure_ascii=False, indent=1))
    (ROOT / "Resources/Levels/trailer.json").write_text(
        json.dumps(trailer, ensure_ascii=False, indent=1))
    print(f"semi {len(semi)} levels, trailer {len(trailer)} levels")


if __name__ == "__main__":
    main()
