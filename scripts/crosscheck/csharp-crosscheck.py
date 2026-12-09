#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
把 Windows 端 `LayoutEngine.cs` / `ScreenFrameSettler.cs` / `TodoDue.cs`
/ `PhysicalGeometryScale.cs` **逐行直译**成 Python，与 mac 端真实实现
（`DeskIsleLayout` / `DeskIsleCore`，**功能基线**）交叉对拍。

目的：两端布局一旦在语义上漂移（分组不同、列数策略不同、left/right 不再互为镜像），
各端的单测都抓不到 —— 单测各测各的实现，测不出「两端不一致」。
用「源码直译 + 对拍」把这件事兜住：只要有任意一行译错，坐标就会对不上。

用法：
  python3 csharp-crosscheck.py -o /tmp/cs.json     # 输出 C# 直译的结果（默认打到 stdout）
  python3 compare.py /tmp/mac.json /tmp/cs.json    # 与 mac 基线逐点比对
  bash run.sh                                       # 上面两步串起来

⚠️ **改动上述任一 Windows 源文件后必须同步本文件**，
否则「对拍通过」只是幻觉 —— 对拍比的是**源码**，不是磁盘上的 C#。
"""
import json
import sys
from itertools import accumulate

# ─── Windows LayoutEngine.cs 常量 ────────────────────────────────────────────
DEFAULT_PARTITION_WIDTH = 280.0
MARGIN = 16.0
GAP = 16.0
COLLAPSED_HEIGHT = 44.0
FALLBACK_HEIGHT = 200.0
MIN_AVAIL_HEIGHT = 200.0

INF = float("inf")


class NonIncreasing:
    pass


# ColumnHeightOrder
ORDER_NON_INCREASING = "nonIncreasing"
ORDER_NON_DECREASING = "nonDecreasing"


def height_order_violation(order, prev, cur):
    # private static double HeightOrderViolation(order, prev, cur)
    return max(0.0, cur - prev) if order == ORDER_NON_INCREASING else max(0.0, prev - cur)


def key3(max_h, min_h, viol, sq):
    """(double,double,double) Key(...) => (maxH - minH, viol, sq)"""
    return (max_h - min_h, viol, sq)


def first_fit_column_groups(count, gap, height_at, max_group_height):
    """public static List<List<int>> FirstFitColumnGroups(...) 的直译

    逐列填满（first-fit）：从最靠边那列开始，按配置顺序把**所有还塞得下的**都放进去
    （塞得下就放、塞不下就跳过、留给下一列），直到「剩下的每一条都塞不下」才开新列。
    组内下标递增。

    ⚠️ **必须是 first-fit 而不是 next-fit**（2026-10-12 用户反馈修正）：
    next-fit 遇到塞不下立刻换列，把「后面那些更矮的、本来塞得下的分区」白白留给下一列。
    真实配置 675/388/240（可用高 964）：next-fit 第一列只有 [675]，
    first-fit 跳过 388 拉进 240 ⇒ 第一列 [675,240]（675+16+240=931）。

    ⚠️ 判空用 group 是否为空而非 cur == 0（高度为 0 会让后者漏加 gap）。
    """
    groups = []
    if count <= 0:
        return groups
    remaining = list(range(count))
    while remaining:
        group = []
        cur = 0.0
        i = 0
        while i < len(remaining):
            idx = remaining[i]
            h = height_at(idx)
            add = h if not group else h + gap
            if not group or cur + add <= max_group_height + 1e-9:
                group.append(idx)
                cur += add
                remaining.pop(i)      # 装下了 ⇒ 继续看下一条（不 i += 1）
            else:
                i += 1                  # 塞不下 ⇒ 留给后面的列
        groups.append(group)
    return groups


def balanced_column_ranges(count, columns, gap, height_at,
                           max_group_height=INF, order=ORDER_NON_INCREASING):
    """public static List<(int Start,int End)> BalancedColumnRanges(...) 的直译"""
    ranges = []
    if count <= 0:
        return ranges

    k = max(1, min(columns, count))
    if k == 1:
        return [(0, count)]
    if k == count:
        return [(i, i + 1) for i in range(count)]

    prefix = [0.0] * (count + 1)
    for i in range(count):
        prefix[i + 1] = prefix[i] + height_at(i)

    def group_height(i, j):
        return prefix[j] - prefix[i] + (j - i - 1) * gap

    def feasible(i, j):
        return j - i == 1 or group_height(i, j) <= max_group_height + 1e-9

    side = count + 2

    def slot(c, s, e):
        return (c * side + s) * side + e

    slots = (k + 2) * side * side
    best_max = [INF] * slots
    best_min = [INF] * slots
    best_viol = [INF] * slots
    best_sq = [INF] * slots
    prev_start = [-1] * slots

    # 1 组
    for e in range(1, count + 1):
        if not feasible(0, e):
            continue
        g = group_height(0, e)
        sl = slot(1, 0, e)
        best_max[sl] = g
        best_min[sl] = g
        best_viol[sl] = 0.0
        best_sq[sl] = g * g
        prev_start[sl] = -1

    if k > 1:
        for c in range(2, k + 1):
            for s in range(c - 1, count):
                last_end = count - (k - c)
                if s + 1 > last_end:
                    continue
                for e in range(s + 1, last_end + 1):
                    if not feasible(s, e):
                        continue
                    g = group_height(s, e)
                    chosen = -1
                    kk = (INF, INF, INF)
                    for ps in range(c - 2, s):
                        prev = slot(c - 1, ps, s)
                        if best_max[prev] == INF:
                            continue
                        viol = best_viol[prev] + height_order_violation(
                            order, group_height(ps, s), g)
                        cand = key3(max(best_max[prev], g), min(best_min[prev], g),
                                    viol, best_sq[prev] + g * g)
                        if cand < kk:                      # CompareTo < 0
                            kk = cand
                            chosen = ps
                    if chosen < 0:
                        continue
                    prev_sl = slot(c - 1, chosen, s)
                    sl = slot(c, s, e)
                    best_max[sl] = max(best_max[prev_sl], g)
                    best_min[sl] = min(best_min[prev_sl], g)
                    best_viol[sl] = best_viol[prev_sl] + height_order_violation(
                        order, group_height(chosen, s), g)
                    best_sq[sl] = best_sq[prev_sl] + g * g
                    prev_start[sl] = chosen

    best_start = -1
    best_key = (INF, INF, INF)
    for s in range(k - 1, count):
        sl = slot(k, s, count)
        if best_max[sl] == INF:
            continue
        cand = key3(best_max[sl], best_min[sl], best_viol[sl], best_sq[sl])
        if cand < best_key:
            best_key = cand
            best_start = s
    if best_start < 0:
        return [(0, count)]

    end = count
    start = best_start
    for c in range(k, 0, -1):
        ranges.append((start, end))
        ps = prev_start[slot(c, start, end)]
        end = start
        start = ps if ps >= 0 else 0
    ranges.reverse()
    return ranges


def minimum_feasible_column_count(count, gap, height_at, max_group_height):
    """public static int MinimumFeasibleColumnCount(...) 的直译"""
    if count <= 0:
        return 0
    cols = 1
    cur = 0.0
    for i in range(count):
        h = height_at(i)
        add = h if cur == 0 else h + gap
        if cur > 0 and cur + add > max_group_height + 1e-9:
            cols += 1
            cur = h
        else:
            cur += add
    return cols


def column_heights_of(cols, height_provider, gap):
    return [sum(height_provider(x) for x in c) + max(0, len(c) - 1) * gap for c in cols]


def column_heights_of_groups(groups, height_at, gap):
    return [sum(height_at(i) for i in g) + max(0, len(g) - 1) * gap for g in groups]


def sort_groups_by_height(groups, height_at, gap):
    hs = column_heights_of_groups(groups, height_at, gap)
    # OrderByDescending(h).ThenBy(i) —— 并列保持原读序
    return [g for _, _, g in sorted(
        ((i, -hs[i], g) for i, g in enumerate(groups)), key=lambda t: (t[1], t[0]))]


def column_placements(sorted_ids, part_map, get_eff_h, get_w,
                      screen_width, avail_h, avail_w, top_margin,
                      from_right, count_mode, max_columns,
                      sort_by_height=False):
    """private static ColumnPlacements(...) 的直译

    ⚠️ 注意 C# 里 `sortedIds = flat` 会**原地改写被闭包捕获的变量**，
    Python 里 `height_at/width_at` 必须每次读最新的 `sorted_ids`（用 nonlocal 语义）。
    """
    if not sorted_ids:
        return {}

    def height_at(i):
        return get_eff_h(part_map[sorted_ids[i]])

    def width_at(i):
        return get_w(part_map[sorted_ids[i]])

    # groups = 每列包含哪些下标，**不要求连续**（left/right 的 first-fit 必须能跳过塞不下的）
    groups = [list(range(len(sorted_ids)))]
    if count_mode == "atMost":
        # ⚠️ 「尽量多列」与「每列不超出屏幕」的对策方向相反（列越多每列越矮）：
        # 高度超了要**加**列，宽度超了才减列。所以先把下限抬到 min_cols。
        target_cols = max(1, min(len(sorted_ids), max(1, max_columns)))
        min_cols = minimum_feasible_column_count(
            len(sorted_ids), GAP, height_at, avail_h)
        num_cols = min(len(sorted_ids), max(target_cols, min_cols))
        while True:
            candidate = balanced_column_ranges(
                len(sorted_ids), num_cols, GAP, height_at, max_group_height=avail_h)
            total_w = 0.0
            for r in candidate:
                m = 0.0
                for i in range(r[0], r[1]):
                    m = max(m, width_at(i))
                total_w += (m if m > 0 else DEFAULT_PARTITION_WIDTH) + GAP
            total_w -= GAP
            groups = [list(range(r[0], r[1])) for r in candidate]
            if total_w <= avail_w or num_cols <= min_cols:
                break
            num_cols -= 1
    else:
        # 「左侧 / 右侧纵向对齐」= **逐列填满**（first-fit，对齐 LayoutEngine.cs 的
        # FirstFitColumnGroups）：塞不下的跳过、留给下一列，直到再也塞不下才开新列。
        groups = first_fit_column_groups(
            len(sorted_ids), GAP, height_at, avail_h)

    if sort_by_height:
        groups = sort_groups_by_height(groups, height_at, GAP)

    col_widths = []
    for g in groups:
        m = 0.0
        for i in g:
            m = max(m, width_at(i))
        col_widths.append(m if m > 0 else DEFAULT_PARTITION_WIDTH)

    col_x = [0.0] * len(groups)
    if from_right:
        col_x[0] = (screen_width - MARGIN) - col_widths[0]
        for c in range(1, len(groups)):
            col_x[c] = col_x[c - 1] - GAP - col_widths[c]
    else:
        col_x[0] = MARGIN
        for c in range(1, len(groups)):
            col_x[c] = col_x[c - 1] + col_widths[c - 1] + GAP

    result = {}
    for c, g in enumerate(groups):
        cur_y = top_margin
        for i in g:
            _id = sorted_ids[i]
            w = width_at(i)
            x = col_x[c] + (col_widths[c] - w) if from_right else col_x[c]
            result[_id] = (x, cur_y)
            cur_y += height_at(i) + GAP
    return result


def normalize_align_mode(mode):
    """排列模式归一化：未知 / 已下线的模式一律回退到 top。

    曾经的第四种模式 grid（行优先网格平铺）已下线。必须在此翻译成 top，
    否则它会掉进非 top 的读序分支（按几何位置排序），与 Swift / C# 结果不一致。
    """
    lower = mode.lower()
    return lower if lower in ("top", "left", "right") else "top"


def calculate_layout(mode, partitions, screen_width, screen_height,
                     top_margin=76.0, bottom_margin=32.0,
                     max_columns=6, top_height_order="leftToRight"):
    """public static CalculateLayout(...) 的直译

    partitions: list of dict(id, x, y, w, h, isCollapsed)
    """
    if not partitions:
        return {}
    avail_w = screen_width - 2 * MARGIN
    avail_h = max(MIN_AVAIL_HEIGHT, screen_height - top_margin - bottom_margin)

    def get_eff_h(p):
        return COLLAPSED_HEIGHT if p.get("isCollapsed") else (p["h"] if p.get("h", 0) > 0 else FALLBACK_HEIGHT)

    def get_w(p):
        return p["w"] if p.get("w", 0) > 0 else DEFAULT_PARTITION_WIDTH

    part_map = {p["id"]: p for p in partitions}
    # ⚠️ 读序与列数策略都依赖 mode，必须在**入口**就归一化（与 Swift / C# 同一位置），
    # 否则老配置里残留的 "grid" 会掉进 else 分支，结果与另两端不一致。
    lower = normalize_align_mode(mode)

    # ⚠️ 曾经的 "grid"（网格平铺）已下线，未知/旧模式一律归一化成 top，与 Swift / C# 一致。
    # ⚠️ **三个模式一律按配置顺序读**，不用几何位置排读序（与 Swift / C# 一致）。
    # 历史：left / right 曾按「当前布局贴靠哪一边」从几何反推读序；但 top 会把列按列高降序
    # 摆开，落位后「列的空间顺序」不再是读序 —— 再按几何读回来就是另一条序列，连点会漂移。
    # 改用配置顺序这个与布局无关的稳定来源。
    sorted_ids = [p["id"] for p in partitions]      # 配置顺序

    result = {}

    is_top = lower == "top"
    count_mode = "atMost" if is_top else "minimumFeasible"
    column_limit = max(4, min(8, max_columns)) if is_top else max_columns
    from_right = (top_height_order.lower() == "righttoleft") if is_top else (lower == "right")

    # ⚠️ 只有 top 才按列高降序摆开；left / right 要「列序 = 填充顺序」，重排会破坏「依次填满」
    # （2026-10-12 起，与 Swift LayoutEngine.swift / C# LayoutEngine.cs 同步）。
    result.update(column_placements(
        sorted_ids, part_map, get_eff_h, get_w,
        screen_width, avail_h, avail_w, top_margin,
        from_right, count_mode, column_limit, sort_by_height=is_top))
    return result


# ─── 其它同源纯逻辑的逐行直译 ────────────────────────────────────────────────
# 这些函数逐一对应 Windows 侧同文件；改动任一 C# 实现都必须同步这里，
# 否则对拍只会比到「旧版本的自己」。

def top_bar_shift(y, delta, top, visible_height, h, margin=MARGIN):
    """LayoutEngine.TopBarShift —— 顶栏显隐时整屏一致平移，不做保间距。"""
    max_y = max(top, visible_height - h - margin)
    return min(max(y + delta, top), max_y)


def screen_frame_settler_decide(stable, last_observed, current):
    """ScreenFrameSettler.Decide —— 帧稳定闸门。frame 用可比较的 tuple。"""
    changed = {k for k, f in current.items() if stable.get(k) != f}
    transitioning = not frames_equal(last_observed, current)
    confirmed = {}
    if not transitioning:
        for k in changed:
            if k in stable:
                confirmed[k] = [stable[k], current[k]]
    return {
        "transitioning": transitioning,
        "changed": sorted(changed),
        "confirmed": [[k, confirmed[k][0], confirmed[k][1]] for k in sorted(confirmed)],
    }


def frames_equal(a, b):
    if len(a) != len(b):
        return False
    return all(k in b and b[k] == v for k, v in a.items())


def todo_due_classify(stored, now):
    """TodoDue.TryParse + Classify —— 固定公历，now 为 (y, m, d)。"""
    if not stored:
        return "none"
    parts = stored.split("-")
    if len(parts) != 3:
        return "none"
    try:
        y, m, d = (int(p) for p in parts)
        due = _date_ordinal(y, m, d)
    except (ValueError, OverflowError):
        return "none"
    if due is None:
        return "none"
    delta = due - _date_ordinal(*now)
    return "overdue" if delta < 0 else "today" if delta == 0 else "tomorrow" if delta == 1 else "later"


def _date_ordinal(y, m, d):
    import datetime
    try:
        return datetime.date(y, m, d).toordinal()
    except ValueError:
        return None


def physical_axis_factor(old_logical, new_logical, old_mm=None, new_mm=None):
    """PhysicalGeometryScale.AxisFactor。"""
    if old_logical <= 0.5 or new_logical <= 0.5:
        return None
    factor = new_logical / old_logical
    if old_mm is not None and new_mm is not None and old_mm > 1 and new_mm > 1:
        factor *= old_mm / new_mm
    return None if abs(factor - 1) < 0.001 else factor


def _round_away(value):
    """Swift rounded() / C# MidpointRounding.AwayFromZero（固件均为非负数）。"""
    import math
    return math.floor(value + 0.5)


def physical_scale_frame(frame, old_w, old_h, new_w, new_h):
    """PhysicalGeometryScale.ScaleFrame。frame = [x, y, w, h]。"""
    fx = physical_axis_factor(old_w, new_w)
    fy = physical_axis_factor(old_h, new_h)
    if fx is None and fy is None:
        return None
    sx = fx if fx is not None else 1.0
    sy = fy if fy is not None else 1.0
    return [
        _round_away(frame[0] * sx), _round_away(frame[1] * sy),
        max(1, _round_away(frame[2] * sx)), max(1, _round_away(frame[3] * sy)),
    ]


def physical_decide_baseline(stored_w, stored_h, current_w, current_h):
    """PhysicalGeometryScale.DecideBaseline。"""
    if current_w <= 0.5 or current_h <= 0.5:
        return [False, False]
    if stored_w is None or stored_h is None or stored_w <= 0.5 or stored_h <= 0.5:
        return [True, False]
    same = abs(stored_w - current_w) <= 0.5 and abs(stored_h - current_h) <= 0.5
    return [False, False] if same else [True, True]


def passcode_hash_encode(pin, salt_hex, iterations):
    """PasscodeHash.Encode —— 标准 PBKDF2-HMAC-SHA256，hashlib 结果与
    mac CommonCrypto / .NET Rfc2898DeriveBytes 逐字节一致。返回 v1$i$salt$hash。"""
    import hashlib
    salt = bytes.fromhex(salt_hex)
    digest = hashlib.pbkdf2_hmac("sha256", pin.encode("utf-8"), salt, iterations, dklen=32)
    return f"v1${iterations}${salt_hex}${digest.hex()}"


def passcode_lock_seconds(failures):
    """PasscodeHash.LockSeconds —— 前 4 次 0，第 5 次 30s 起翻倍，封顶 3600s。"""
    if failures < 5:
        return 0
    s = 30
    for _ in range(5, failures):
        s = min(s * 2, 3600)
    return s


def passcode_auto_lock_should_lock(idle_seconds, minutes):
    """PasscodeAutoLock.ShouldLock —— 整机空闲秒数 >= 分钟*60 才锁；0 = 关闭。"""
    import math
    if minutes <= 0 or not math.isfinite(idle_seconds) or idle_seconds < 0:
        return False
    return idle_seconds >= minutes * 60.0


def passcode_auto_lock_normalize(minutes):
    """PasscodeAutoLock.Normalize —— 只认关闭 / 2 / 3 / 5（默认 2），非法值（含已下线的 10）回落 2。"""
    return minutes if minutes in (0, 2, 3, 5) else 2


# ─── 固定搭配 ────────────────────────────────────────────────────────────────
def column_height_summary(result, ids, h_at):
    """按 x 分组 → 每列的总高度（含组内 gap），用于核对阶梯"""
    by_x = {}
    for i in ids:
        x, y = result[i]
        by_x.setdefault(round(x, 3), []).append((y, i))
    cols = []
    for x in sorted(by_x):
        members = sorted(by_x[x], key=lambda t: t[0])
        hs = [h_at(i) for _, i in members]
        cols.append((x, sum(hs) + (len(hs) - 1) * GAP, [i for _, i in members]))
    return cols


def SCENARIOS():
    """三组初始布局 —— left / right 的读序取决于「当前贴哪一边」，所以贴左、贴右都要覆盖；
    第三组「超高」是本轮修复的复现件。

    ⚠️ mac 侧（`Sources/CrosscheckDump/main.swift`）必须用**完全相同**的固件，
    否则对拍比对的是两份不同的输入。
    """
    HS = [316, 150, 150, 150, 314, 428, 610]
    # 场景 3「超高」：7 条里 5 条是 900 高，`availH = 1060`。
    # 旧的 top 分支不传 max_group_height、也只看宽度，于是 5 列 maxColumns 会被照单全收；
    # 无约束 DP 为了极差最小必然选 {500,900}/{500,900}/{900}/{900}/{900}
    # = 1416/1416/900/900/900，两条列超出屏幕底部 356pt。
    # 「每列不超过 availH」所需的最少列数是 6，加列之后才是合规的 1016/900/900/900/900/900。
    # ⚠️ 高度超了要**加**列（与宽度超了减列方向相反）—— 本轮最容易写反的一处。
    TALL = [500, 500, 900, 900, 900, 900, 900]
    # 场景 4「跳过」（2026-10-12）：first-fit 必须**跳过塞不下的、去捡后面更矮的**。
    # 675 后面紧跟一条塞不下的 388，再后面有一条塞得下的 240 ——
    # next-fit 会在这里立刻换列，first-fit 必须跳过 388 把 240 拉进第一列。
    # 三端只要有一端没改成分组「跳过」，这个场景的列高就会不同。
    SKIP = [675, 388, 240, 610, 150, 430]
    W = 316

    def layout(hs, tag):
        return [
            {"id": f"{tag}{i}", "x": 16 + (i % 5) * (W + 16), "y": 100 + (i // 5) * 500,
             "w": W, "h": hs[i], "isCollapsed": False}
            for i in range(len(hs))
        ]

    base = layout(HS, "t")
    # 贴右版本：每个分区关于屏幕中线镜像（右边距 = 左边距）
    mirrored = [dict(p, x=1920 - (p["x"] - 16) - W) for p in base]
    return [("贴左初值", base), ("贴右初值", mirrored), ("超高初值", layout(TALL, "s")),
            ("跳过初值", layout(SKIP, "k"))]


def main():
    out = {}
    for scene, parts in SCENARIOS():
        ids = [p["id"] for p in parts]
        hmap = {p["id"]: p["h"] for p in parts}
        for mode in ("top", "left", "right"):
            for order in (("leftToRight", "rightToLeft") if mode == "top" else ("leftToRight",)):
                r = calculate_layout(mode, parts, 1920, 1200, top_margin=100,
                                     bottom_margin=40, max_columns=5, top_height_order=order)
                key = f"{scene}/{mode}" + (f"/{order}" if mode == "top" else "")
                cols = column_height_summary(r, ids, lambda i: hmap[i])
                out[key] = {
                    "coords": {i: [round(r[i][0], 6), round(r[i][1], 6)] for i in ids},
                    "colHeights": [round(c[1], 6) for c in cols],
                    "columns": [c[2] for c in cols],
                }

    # ── 同源纯逻辑场景（固件必须与 CrosscheckDump/main.swift 逐字一致）──
    out["logic/topBarShift"] = {"result": [
        top_bar_shift(y, -59, 41, 965, 240, 16) for y in (100, 356, 900)
    ]}
    stable = {"a": (16.0, 100.0, 316.0, 874.0), "b": (348.0, 100.0, 316.0, 500.0)}
    mid = {"a": (16.0, 100.0, 316.0, 874.0), "b": (348.0, 100.0, 360.0, 500.0)}
    final = {"a": (16.0, 100.0, 316.0, 874.0), "b": (348.0, 100.0, 361.0, 500.0)}
    out["logic/screenFrameSettler/transitioning"] = {
        "result": screen_frame_settler_decide(stable, mid, final)}
    out["logic/screenFrameSettler/confirmed"] = {
        "result": screen_frame_settler_decide(stable, final, final)}
    out["logic/todoDue"] = {"result": [
        todo_due_classify(s, (2026, 12, 8))
        for s in ("2026-12-07", "2026-12-08", "2026-12-09", "2026-12-31", "2026-02-31", "")
    ]}
    out["logic/physicalScale"] = {"result": {
        "frame": physical_scale_frame([16, 100, 400, 500], 1680, 1050, 1920, 1200),
        "noBaseline": physical_decide_baseline(None, None, 1680, 1050),
        "changedBaseline": physical_decide_baseline(1680, 1050, 1920, 1200),
    }}
    # 分区 PIN：固定向量 + 错误锁定策略，两端逐点比对。
    out["logic/passcode"] = {"result": {
        "vector": passcode_hash_encode("1234", "000102030405060708090a0b0c0d0e0f", 100000),
        "lockSeconds": [passcode_lock_seconds(n) for n in (0, 4, 5, 6, 7, 8, 100)],
    }}
    # 自动上锁判据：边界秒数 + 时长归一，两端逐点比对。
    out["logic/passcodeAutoLock"] = {"result": {
        "shouldLock": [
            passcode_auto_lock_should_lock(s, m)
            for s, m in ((0, 0), (9999, 0), (119, 2), (120, 2), (179, 3), (180, 3), (299, 5), (300, 5), (-1, 5))
        ],
        "normalize": [passcode_auto_lock_normalize(m) for m in (-1, 0, 2, 3, 5, 7, 10, 11, 999)],
    }}

    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument("-o", "--out", help="写入 JSON 文件路径（默认打印到 stdout）")
    args = ap.parse_args()
    text = json.dumps(out, ensure_ascii=False, indent=1)
    if args.out:
        with open(args.out, "w", encoding="utf-8") as f:
            f.write(text + "\n")
        print(f"已写入 {args.out}（{len(out)} 个场景）")
    else:
        print(text)


if __name__ == "__main__":
    main()
