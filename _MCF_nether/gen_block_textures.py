#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
_MCF_nether / gen_block_textures.py —— 方块平铺面贴图导入器
==========================================================

把桌面原版材质包（Desktop/textures/block）里的 16x16 方块贴图放大成 128x128，
写进本模组的 ui/block/。世界渲染用的就是这些平铺面（不是物品图标 ——
物品图标另见 gen_block_icons.py）。

★ 用 NEAREST（最近邻居）放大，不做插值：原版贴图是 16x16 的像素画，
  双线性/LANCZOS 会把硬边糊成渐变，方块放进格子后看着比原版"脏"。
★ 目标尺寸 128 与 _MCF/ui/block 里其它方块贴图一致（Block_dirt / Ore/stone 都是 128）。

用法：
    python gen_block_textures.py
"""
import os
import shutil
import sys

from PIL import Image

# 原版材质来源目录
SRC = r"C:/Users/xm/Desktop/textures/block"
ITEM_SRC = r"C:/Users/xm/Desktop/textures/item"

ROOT = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(ROOT, "ui", "block")
ITEM_OUT = os.path.join(ROOT, "ui", "item")
SIZE = 128

# 纯物品（门 / 告示牌）：原图就是物品图标，原样拷进 ui/item，供图标生成器做平面图标
ITEM_TEXTURES = {
    "crimson_door": "crimson_door",
    "warped_door": "warped_door",
    "crimson_sign": "crimson_sign",
    "warped_sign": "warped_sign",
    "crimson_hanging_sign": "crimson_hanging_sign",
    "warped_hanging_sign": "warped_hanging_sign",
}

# 目标文件名 -> 原版文件名
# ★ 名字必须和 config/blocks.lua 的 name、db/sprites.lua 的路径逐字对上。
TEXTURES = {
    # 诡异森林（warped forest）
    "warped_stem": "warped_stem",
    "warped_stem_top": "warped_stem_top",
    "warped_planks": "warped_planks",
    "warped_wart_block": "warped_wart_block",
    "warped_roots": "warped_roots",
    "twisting_vines": "twisting_vines",
    # 绯红森林（crimson forest）
    "crimson_roots": "crimson_roots",
    "weeping_vines": "weeping_vines",
    "crimson_fungus": "crimson_fungus",
    "warped_fungus": "warped_fungus",
    # 玄武岩三角洲（basalt deltas）
    "polished_basalt": "polished_basalt_side",
    "polished_basalt_top": "polished_basalt_top",
    "smooth_basalt": "smooth_basalt",
    # 灵魂沙峡谷（soul sand valley）：骨头方块是标志性结构材料
    "bone_block": "bone_block_side",
    "bone_block_top": "bone_block_top",
    # 堡垒遗迹 / 下界砖系
    "gilded_blackstone": "gilded_blackstone",
    "cracked_nether_bricks": "cracked_nether_bricks",
    "red_nether_bricks": "red_nether_bricks",
    # 菌木补全：去皮菌柄 + 菌丝（菌丝六面都用树皮侧面，原版就是“全是皮”）
    "stripped_crimson_stem": "stripped_crimson_stem",
    "stripped_crimson_stem_top": "stripped_crimson_stem_top",
    "stripped_warped_stem": "stripped_warped_stem",
    "stripped_warped_stem_top": "stripped_warped_stem_top",
    "crimson_hyphae": "crimson_stem",
    "warped_hyphae": "warped_stem",
    "stripped_crimson_hyphae": "stripped_crimson_stem",
    "stripped_warped_hyphae": "stripped_warped_stem",
}


def convert(src_name, dst_name):
    """一张图：16x16（或非方形的动画长条）取左上 16x16，再最近邻居放大到 128。"""
    src_path = os.path.join(SRC, src_name + ".png")
    if not os.path.isfile(src_path):
        return None, "源文件不存在"
    im = Image.open(src_path).convert("RGBA")
    w, h = im.size
    # 动画贴图（crimson_stem 16x80 / magma 16x48）是竖着拼的帧序列，取第一帧
    if (w, h) != (16, 16):
        if w >= 16 and h >= 16:
            im = im.crop((0, 0, 16, 16))
        else:
            return None, "尺寸异常 %dx%d" % (w, h)
    im = im.resize((SIZE, SIZE), Image.NEAREST)
    dst_path = os.path.join(OUT, dst_name + ".png")
    im.save(dst_path, "PNG")
    return dst_path, "源 %dx%d" % (w, h)


def main():
    if not os.path.isdir(OUT):
        os.makedirs(OUT)
    made = 0
    failed = []
    for dst, src in sorted(TEXTURES.items()):
        path, note = convert(src, dst)
        if path is None:
            failed.append((dst, src, note))
            continue
        made += 1
        print("tex  %-24s <- %-26s %s" % (dst, src, note))
    # 物品原图（16x16 图标）直接拷贝，平面图标由 gen_block_icons.py 生成
    os.makedirs(ITEM_OUT, exist_ok=True)
    items = 0
    for dst, src in sorted(ITEM_TEXTURES.items()):
        sp = os.path.join(ITEM_SRC, src + ".png")
        if not os.path.isfile(sp):
            failed.append((dst, src, "物品原图不存在"))
            continue
        shutil.copyfile(sp, os.path.join(ITEM_OUT, dst + ".png"))
        items += 1
        print("item %-24s <- %s" % (dst, sp))
    print("done: %d texture(s), %d item icon source(s)" % (made, items))
    for dst, src, why in failed:
        print("MISSING %s <- %s : %s" % (dst, src, why))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())