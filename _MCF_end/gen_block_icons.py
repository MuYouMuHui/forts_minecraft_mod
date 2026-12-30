#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
_MCF_end / gen_block_icons.py —— 末地方块物品图标生成器（模组内副本）
================================================================

★ 几何 / 明暗 / 采样算法与桌面的 `gen_item_icons.py` 完全一致，
  只是换成了"每个面可以单独指定贴图"，用来生成等距立方体物品图标。

  为什么要有这个脚本：末地的方块贴图是**平铺面**（128x128 的 end_stone.png），
  而物品栏要的是**等距立方体预览**。直接把平铺图塞进格子只会显示成一张纯色方片，
  和核心物品（石头 / 圆石 / 木板）的等距图标风格对不上。这里按同一套几何、
  同一套明暗把它们渲成立方体，摆在一起就是一套。

几何（与桌面脚本逐字一致，所以图标混排不会一个扁一个高）：
    半宽 a，顶面半高 b = a * TOP_RATIO，侧棱高 h = a * EDGE_RATIO
    L = (cx - a, cy)   T = (cx, cy - b)   B = (cx, cy + b)   R = (cx + a, cy)
    顶面 (L, T, B)  左面 (L, B, L+(0,h))  右面 (B, R, B+(0,h))

★ 输出 64x64：和 _MCF/ui/block/icon 里核心图标同尺寸（早期版本出 128x128，
  比核心图标大一倍，混在同一个格子里会显得偏大，已改回 64）。

用法：
    python gen_block_icons.py
"""
import os
import sys

import numpy as np
from PIL import Image

# =============================================================================
#  路径 —— 和 _MCF_end 模组目录绑定（脚本放哪就渲哪个模组）
# =============================================================================
ROOT = os.path.dirname(os.path.abspath(__file__))
ICON_DIR = os.path.join(ROOT, "ui", "block", "icon")

# =============================================================================
#  几何参数（必须和桌面 gen_item_icons.py 保持一致）
# =============================================================================
SIZE = 64
SS = 4

HALF_WIDTH = 0.43     # a，菱形半宽
TOP_RATIO = 0.52      # b = a * TOP_RATIO，顶面半高
EDGE_RATIO = 1.2      # h = a * EDGE_RATIO，侧棱高
OFFSET_Y = -0.1       # 整体垂直偏移（负值 = 往上）

# 三个面的明暗（顶亮 -> 左中 -> 右暗，和 MC 一致）
SHADE_TOP = 1.00
SHADE_LEFT = 0.74
SHADE_RIGHT = 0.54

# 平面图标（细杆 / 小物件）的内边距：贴图缩到 SIZE-2*PAD 再居中
FLAT_PAD = 4

# =============================================================================
#  要生成的方块
#
#  写法：
#    "路径"                       三个面都用它
#    {side=, top=, front=}        逐面指定（front = 屏幕左边那块，side = 右边）
#    {"flat": "路径"}            不做立方体，直接把贴图缩放居中（植物 / 小物件）
#    {"rod": "路径"}             细杆：按"瘦高的等距棱柱"渲，用贴图里的固有色
#    {"nearest": "路径"}         不做立方体：现成的 32x32 等距图最近邻放大到 64x64
#    geom = {half=, top=, edge=}  该条单独覆盖几何比例（默认用文件头的常量）
#
#  ★ 有独立顶面贴图的方块（紫珀柱）一定要把 top 指过去，
#    否则顶面会拿侧面竖纹拉伸，看起来像"柱子的竖纹被拍平在顶面上"。
#  ★ 末地烛的 end_rod.png 只有左上角约 6x8 的一小块有像素（它是给杆状模型用的
#    贴图，不是整格方块贴图）。直接套立方体几何会渲成几根断掉的斜线，
#    所以走 rod 分支：取贴图里的固有色，渲成一根瘦高的棱柱。
# =============================================================================
# 末地烛专用几何：半宽收窄、侧棱拉长 = 细杆
ROD_GEOM = {"half": 0.20, "top": 0.30, "edge": 2.6}

ICONS = {
    # 末地石 / 末地石砖：六面同图
    "end_stone": "ui/block/end_stone.png",
    "end_stone_bricks": "ui/block/end_stone_bricks.png",
    # 紫珀块：六面同图；紫珀柱：顶面是同心环，侧面才是竖纹
    "purpur_block": "ui/block/purpur_block.png",
    "purpur_pillar": {
        "side": "ui/block/purpur_pillar.png",
        "top": "ui/block/purpur_pillar_top.png",
    },
    # 紫颂植株 / 紫颂花：贴图是不透明的紫色纹样，走立方体
    "chorus_plant": "ui/block/chorus_plant.png",
    "chorus_flower": "ui/block/chorus_flower.png",
    # 末地烛：细杆，走 rod 分支（贴图只有左上角一小块有像素）
    "end_rod": {"rod": "ui/block/end_rod.png"},
    # 哭泣的黑曜石：六面同图
    "crying_obsidian": "ui/block/crying_obsidian.png",
    # 新增末地 / 地牢物品
    "dragon_egg": "ui/block/dragon_egg.png",
    # 末地传送门框架：物品图标直接用桌面现成的 32x32 等距图，最近邻放大到 64x64
    "end_portal_frame": {"nearest": "ui/block/invicon_end_portal_frame.png"},
}


# =============================================================================
#  贴图采样（和桌面脚本同一套）
# =============================================================================
def load_tex(path):
    if not os.path.isfile(path):
        return None
    return Image.open(path).convert("RGBA")


def sample(tex, u, v):
    """最近邻采样，u/v 为 0..1，越界取模（方块贴图是平铺的）。"""
    w, h = tex.size
    x = np.floor(u * w).astype(np.int64) % w
    y = np.floor(v * h).astype(np.int64) % h
    return np.asarray(tex)[y, x]


# =============================================================================
#  等距立方体
# =============================================================================
def render_cube(side_tex, top_tex=None, front_tex=None, size=SIZE, geom=None):
    """把 side / top / front 三张贴图渲染成一个等距小方块。

    左面（屏幕上左边那块）用 front，右面用 side，顶面用 top。
    front 不传时和 side 一样。geom 可覆盖三个几何比例（细杆用它）。
    """
    if top_tex is None:
        top_tex = side_tex
    if front_tex is None:
        front_tex = side_tex

    g = {"half": HALF_WIDTH, "top": TOP_RATIO, "edge": EDGE_RATIO}
    if geom:
        g.update(geom)

    a = g["half"] * size
    b = a * g["top"]
    h = a * g["edge"]
    cx = size * 0.5
    cy = (size - h + b) * 0.5 + OFFSET_Y * size

    L = np.array([cx - a, cy])
    T = np.array([cx, cy - b])
    B = np.array([cx, cy + b])
    R = np.array([cx + a, cy])

    out = np.zeros((size, size, 4), dtype=np.uint8)
    ys, xs = np.mgrid[0:size, 0:size]
    px = xs.astype(np.float64) + 0.5
    py = ys.astype(np.float64) + 0.5

    def face(tex, p0, p1, p2, shade):
        d = ((p1[0] - p0[0]) * (p2[1] - p0[1])
             - (p2[0] - p0[0]) * (p1[1] - p0[1]))
        if abs(d) < 1e-9:
            return
        u = ((px - p0[0]) * (p2[1] - p0[1])
             - (p2[0] - p0[0]) * (py - p0[1])) / d
        v = ((p1[0] - p0[0]) * (py - p0[1])
             - (px - p0[0]) * (p1[1] - p0[1])) / d
        mask = (u >= 0) & (u <= 1) & (v >= 0) & (v <= 1)
        if not mask.any():
            return
        rgba = sample(tex, u[mask], v[mask]).astype(np.float64)
        out[ys[mask], xs[mask], :3] = \
            np.clip(rgba[:, :3] * shade, 0, 255).astype(np.uint8)
        out[ys[mask], xs[mask], 3] = rgba[:, 3].astype(np.uint8)

    face(top_tex, L, T, B, SHADE_TOP)
    face(front_tex, L, B, L + np.array([0, h]), SHADE_LEFT)
    face(side_tex, B, R, B + np.array([0, h]), SHADE_RIGHT)
    return Image.fromarray(out, "RGBA")


def downscale(big):
    """超采样图 -> SIZE，按 alpha 预乘后再缩放。

    直接对 RGBA 做 LANCZOS 会把轮廓外侧的透明像素（RGB = 0,0,0）混进边缘，
    在图标四周留下一圈黑边（细杆这类轮廓小的图标尤其明显）。
    先预乘、缩放、再还原，边缘就只剩干净的半透明过渡。
    """
    arr = np.asarray(big).astype(np.float64)
    alpha = arr[:, :, 3:4] / 255.0
    pm = np.concatenate([arr[:, :, :3] * alpha, arr[:, :, 3:4]], axis=2)
    small = np.asarray(
        Image.fromarray(np.clip(pm, 0, 255).astype(np.uint8), "RGBA")
        .resize((SIZE, SIZE), Image.LANCZOS)
    ).astype(np.float64)
    a = small[:, :, 3:4] / 255.0
    rgb = np.zeros_like(small[:, :, :3])
    # alpha 为 0 的像素没有可还原的颜色，直接留 0（本来就看不见）
    np.divide(small[:, :, :3], a, out=rgb, where=a > 1e-6)
    out = np.concatenate([np.clip(rgb, 0, 255), small[:, :, 3:4]], axis=2)
    return Image.fromarray(out.round().astype(np.uint8), "RGBA")


def build_icon(side_tex, top_tex=None, front_tex=None, geom=None):
    """4x 超采样后缩放，边缘干净无锯齿。"""
    big = render_cube(side_tex, top_tex, front_tex, size=SIZE * SS, geom=geom)
    return downscale(big)


def build_flat(tex):
    """平面图标：贴图等比缩到 (SIZE-2*PAD) 后居中，透明处留空。

    植物 / 小物件这类"不是整格方块"的东西套立方体几何会渲成一坨乱线，
    所以按原版的习惯直接出平面图，和核心的树苗图标是同一种处理。
    """
    inner = SIZE - 2 * FLAT_PAD
    big = tex.resize((inner, inner), Image.NEAREST)
    canvas = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    canvas.paste(big, (FLAT_PAD, FLAT_PAD), big)
    return canvas


def solid_of(tex):
    """把一张大半透明的贴图压成"单色纹理"：取不透明像素的平均色，填满整格。

    末地烛的 end_rod.png 只有左上角一小块有像素，直接采样会在杆身上留出大片
    空洞（渲出来是断掉的几根线）。这里取有像素部分的平均色做底 ——
    杆身于是有真实的骨白配色，再靠三个面的固定明暗分出体积感。
    """
    a = np.asarray(tex).astype(np.float64)
    mask = a[:, :, 3] > 8
    if not mask.any():
        return tex
    rgb = a[:, :, :3][mask]
    mean = np.clip(rgb.mean(axis=0), 0, 255).round().astype(np.uint8)
    out = np.zeros(a.shape, dtype=np.uint8)
    out[:, :, :3] = mean
    out[:, :, 3] = 255
    return Image.fromarray(out, "RGBA")


def build_rod(tex):
    """细杆图标：取贴图固有色后按瘦高的等距棱柱渲（末地烛用）。"""
    return build_icon(solid_of(tex), geom=ROD_GEOM)


# =============================================================================
#  主流程
# =============================================================================
def resolve(spec):
    """把 ICONS 里的一条配置拆成 (side, top, front) 三个相对路径。"""
    if isinstance(spec, str):
        return spec, None, None
    if isinstance(spec, dict):
        return spec.get("side"), spec.get("top"), spec.get("front")
    return spec[0], (spec[1] if len(spec) > 1 else None), None


def main():
    if not os.path.isdir(ICON_DIR):
        os.makedirs(ICON_DIR)

    def abspath(rel):
        return os.path.join(ROOT, rel.replace("/", os.sep)) if rel else None

    made = 0
    missing = []
    for name, spec in sorted(ICONS.items()):
        # 最近邻直放：现成的等距小图按整数倍放大到 SIZE（不裁内边距、不做立方体）
        if isinstance(spec, dict) and spec.get("nearest"):
            src = abspath(spec["nearest"])
            if src is None or not os.path.isfile(src):
                missing.append((name, src))
                continue
            icon = load_tex(src).resize((SIZE, SIZE), Image.NEAREST)
            dst = os.path.join(ICON_DIR, name + ".png")
            icon.save(dst)
            made += 1
            print("icon %-20s -> %s (nearest)" % (name, os.path.relpath(dst, ROOT)))
            continue

        # 平面图标单独一条分支：只认 {"flat": 路径}
        if isinstance(spec, dict) and spec.get("flat"):
            src = abspath(spec["flat"])
            if src is None or not os.path.isfile(src):
                missing.append((name, src))
                continue
            icon = build_flat(load_tex(src))
            dst = os.path.join(ICON_DIR, name + ".png")
            icon.save(dst)
            made += 1
            print("icon %-20s -> %s (flat)" % (name, os.path.relpath(dst, ROOT)))
            continue

        # 细杆：取贴图固有色，按瘦高的等距棱柱渲
        if isinstance(spec, dict) and spec.get("rod"):
            src = abspath(spec["rod"])
            if src is None or not os.path.isfile(src):
                missing.append((name, src))
                continue
            icon = build_rod(load_tex(src))
            dst = os.path.join(ICON_DIR, name + ".png")
            icon.save(dst)
            made += 1
            print("icon %-20s -> %s (rod)" % (name, os.path.relpath(dst, ROOT)))
            continue

        side_rel, top_rel, front_rel = resolve(spec)
        side_path = abspath(side_rel)
        top_path = abspath(top_rel)
        front_path = abspath(front_rel)
        if side_path is None or not os.path.isfile(side_path):
            missing.append((name, side_path))
            continue
        bad = [p for p in (top_path, front_path)
               if p is not None and not os.path.isfile(p)]
        if bad:
            missing.append((name, bad[0]))
            continue

        geom = spec.get("geom") if isinstance(spec, dict) else None
        icon = build_icon(load_tex(side_path),
                          load_tex(top_path) if top_path else None,
                          load_tex(front_path) if front_path else None,
                          geom=geom)
        dst = os.path.join(ICON_DIR, name + ".png")
        icon.save(dst)
        made += 1
        print("icon %-20s -> %s" % (name, os.path.relpath(dst, ROOT)))

    print("done: %d icon(s)" % made)
    for name, path in missing:
        print("MISSING %s: %s" % (name, path))
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main())