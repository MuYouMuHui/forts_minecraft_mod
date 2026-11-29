#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
_MCF_nether / gen_block_icons.py —— 下界方块物品图标生成器（模组内副本）
================================================================

★ 几何 / 明暗 / 采样算法与桌面的 `gen_item_icons.py` 完全一致，
  只是换成了"每个面可以单独指定贴图"，用来生成等距立方体物品图标。

  为什么要有这个脚本：下界的方块贴图是**平铺面**（128x128 的 netherrack.png），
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
#  路径 —— 和 _MCF_nether 模组目录绑定（脚本放哪就渲哪个模组）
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

# 平面图标（植物 / 细杆）的内边距：贴图缩到 SIZE-2*PAD 再居中
FLAT_PAD = 4

# =============================================================================
#  要生成的方块
#
#  写法：
#    "路径"                       三个面都用它
#    {side=, top=, front=}        逐面指定（front = 屏幕左边那块，side = 右边）
#    {"flat": "路径"}             不做立方体，直接把贴图缩放居中（植物 / 细杆）
#
#  ★ 有独立顶面贴图的方块（玄武岩柱、菌柄、紫珀柱…）一定要把 top 指过去，
#    否则顶面会拿侧面贴图拉伸，看起来像"顶面长错了"。
#  ★ 菌岩的侧面是菌岩侧面（带下沿菌丝），顶面才是菌岩本身，不能混用一个文件。
# =============================================================================
ICONS = {
    # 下界岩 / 灵魂沙 / 灵魂土 / 萤石 / 岩浆块：六面同图
    "netherrack": "ui/block/netherrack.png",
    "soul_sand": "ui/block/soul_sand.png",
    "soul_soil": "ui/block/soul_soil.png",
    "glowstone": "ui/block/glowstone.png",
    "magma_block": "ui/block/magma_block.png",
    # 下界砖 / 两种矿：六面同图
    "nether_bricks": "ui/block/nether_bricks.png",
    "nether_quartz_ore": "ui/block/nether_quartz_ore.png",
    "nether_gold_ore": "ui/block/nether_gold_ore.png",
    # 玄武岩 / 黑石：顶面是另一张贴图（柱顶 / 石顶），侧面才是柱身
    "basalt": {
        "side": "ui/block/basalt.png",
        "top": "ui/block/basalt_top.png",
    },
    "blackstone": {
        "side": "ui/block/blackstone.png",
        "top": "ui/block/blackstone_top.png",
    },
    # 菌岩：顶面 = 菌岩本身，侧面 = 带菌丝的侧沿
    "crimson_nylium": {
        "side": "ui/block/crimson_nylium_side.png",
        "top": "ui/block/crimson_nylium.png",
    },
    "warped_nylium": {
        "side": "ui/block/warped_nylium_side.png",
        "top": "ui/block/warped_nylium.png",
    },
    # 菌柄：侧面是竖向纹理，顶面是同心环
    "crimson_stem": {
        "side": "ui/block/crimson_stem.png",
        "top": "ui/block/crimson_stem_top.png",
    },
    "crimson_planks": "ui/block/crimson_planks.png",
    # 下界疣块 / 菌光体：六面同图
    "nether_wart_block": "ui/block/nether_wart_block.png",
    "shroomlight": "ui/block/shroomlight.png",
    # 远古残骸 / 哭泣的黑曜石：残骸顶面是"碎壳"，侧面是"嵌金"
    "ancient_debris": {
        "side": "ui/block/ancient_debris.png",
        "top": "ui/block/ancient_debris_top.png",
    },
    "crying_obsidian": "ui/block/crying_obsidian.png",
    # 下界苗：不是立方体，是平面植物，按平面图标处理
    "nether_sprouts": {"flat": "ui/block/nether_sprouts.png"},

    # ---------------------------------------------------------------------
    #  群系方块（V0.8）
    # ---------------------------------------------------------------------
    # 诡异森林：菌柄顶面是同心环，侧面是竖纹
    "warped_stem": {
        "side": "ui/block/warped_stem.png",
        "top": "ui/block/warped_stem_top.png",
    },
    "warped_planks": "ui/block/warped_planks.png",
    "warped_wart_block": "ui/block/warped_wart_block.png",
    # 菌木补全：去皮菌柄（独立顶面）、菌丝（六面同皮）、去皮菌丝
    "stripped_crimson_stem": {
        "side": "ui/block/stripped_crimson_stem.png",
        "top": "ui/block/stripped_crimson_stem_top.png",
    },
    "stripped_warped_stem": {
        "side": "ui/block/stripped_warped_stem.png",
        "top": "ui/block/stripped_warped_stem_top.png",
    },
    "crimson_hyphae": "ui/block/crimson_hyphae.png",
    "warped_hyphae": "ui/block/warped_hyphae.png",
    "stripped_crimson_hyphae": "ui/block/stripped_crimson_hyphae.png",
    "stripped_warped_hyphae": "ui/block/stripped_warped_hyphae.png",
    # 玄武岩三角洲：磨制玄武岩柱（顶面有独立贴图）
    "polished_basalt": {
        "side": "ui/block/polished_basalt.png",
        "top": "ui/block/polished_basalt_top.png",
    },
    "smooth_basalt": "ui/block/smooth_basalt.png",
    # 灵魂沙峡谷：骨块（顶面是骨芯断面）
    "bone_block": {
        "side": "ui/block/bone_block.png",
        "top": "ui/block/bone_block_top.png",
    },
    # 堡垒遗迹一带
    "gilded_blackstone": "ui/block/gilded_blackstone.png",
    "cracked_nether_bricks": "ui/block/cracked_nether_bricks.png",
    "red_nether_bricks": "ui/block/red_nether_bricks.png",
    # 植物：都是"不是整格方块"的小东西，平面图标
    "warped_roots": {"flat": "ui/block/warped_roots.png"},
    "crimson_roots": {"flat": "ui/block/crimson_roots.png"},
    "twisting_vines": {"flat": "ui/block/twisting_vines.png"},
    "weeping_vines": {"flat": "ui/block/weeping_vines.png"},
    "crimson_fungus": {"flat": "ui/block/crimson_fungus.png"},
    "warped_fungus": {"flat": "ui/block/warped_fungus.png"},
    # 纯物品（无放置机制）：门 / 告示牌 / 悬挂告示牌，直接在物品图标格子里显示平面图
    "crimson_door": {"flat": "ui/item/crimson_door.png"},
    "warped_door": {"flat": "ui/item/warped_door.png"},
    "crimson_sign": {"flat": "ui/item/crimson_sign.png"},
    "warped_sign": {"flat": "ui/item/warped_sign.png"},
    "crimson_hanging_sign": {"flat": "ui/item/crimson_hanging_sign.png"},
    "warped_hanging_sign": {"flat": "ui/item/warped_hanging_sign.png"},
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
def render_cube(side_tex, top_tex=None, front_tex=None, size=SIZE):
    """把 side / top / front 三张贴图渲染成一个等距小方块。

    左面（屏幕上左边那块）用 front，右面用 side，顶面用 top。
    front 不传时和 side 一样。
    """
    if top_tex is None:
        top_tex = side_tex
    if front_tex is None:
        front_tex = side_tex

    a = HALF_WIDTH * size
    b = a * TOP_RATIO
    h = a * EDGE_RATIO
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
    在图标四周留下一圈黑边（下界苗这类轮廓碎的图标尤其明显）。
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


def build_icon(side_tex, top_tex=None, front_tex=None):
    """4x 超采样后缩放，边缘干净无锯齿。"""
    big = render_cube(side_tex, top_tex, front_tex, size=SIZE * SS)
    return downscale(big)


def build_flat(tex):
    """平面图标：先裁掉四周的透明边距，再等比放大居中。

    植物贴图（垂泪藤 / 缠怨藤 / 菌索…）的可见像素往往只占原图中间一小条，
    直接缩到 (SIZE-2*PAD) 会留下一大圈空白，图标看着又小又空。
    这里先按 alpha 求紧包围盒裁一刀，让像素撑满格子；
    用 NEAREST 放大保持像素风（原图是 16x16 的像素材质）。
    """
    a = np.asarray(tex)
    mask = a[:, :, 3] > 8
    inner = SIZE - 2 * FLAT_PAD
    if mask.any():
        ys, xs = np.where(mask)
        tex = tex.crop((int(xs.min()), int(ys.min()),
                        int(xs.max()) + 1, int(ys.max()) + 1))
    w, h = tex.size
    # 等比缩放到 inner 见方：长边顶满，短边按比例留空（不拉伸变形）
    if w <= 0 or h <= 0:
        return Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    ratio = min(inner / float(w), inner / float(h))
    nw = max(1, int(round(w * ratio)))
    nh = max(1, int(round(h * ratio)))
    big = tex.resize((nw, nh), Image.NEAREST)
    canvas = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    canvas.paste(big, ((SIZE - nw) // 2, (SIZE - nh) // 2), big)
    return canvas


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

        icon = build_icon(load_tex(side_path),
                          load_tex(top_path) if top_path else None,
                          load_tex(front_path) if front_path else None)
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