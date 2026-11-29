#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""_MCF_nether / gen_portal_textures.py —— 下界传送门 32 帧纹理切片

源：C:/Users/xm/Desktop/textures/block/nether_portal.png（16x512 = 32 帧 16x16）
世界帧：每帧最近邻居放大到 128x128，写进 ui/block/portal/
屏幕帧：每帧 16x16 平铺成 256x256，写进 ui/fx/portal/（全屏特效用，避免直接拉伸太糊）

用法：
    python gen_portal_textures.py
"""
import os
import sys

from PIL import Image

SRC = r"C:/Users/xm/Desktop/textures/block/nether_portal.png"
ROOT = os.path.dirname(os.path.abspath(__file__))
WORLD_DIR = os.path.join(ROOT, "ui", "block", "portal")
SCREEN_DIR = os.path.join(ROOT, "ui", "fx", "portal")
FRAME = 16
WORLD_SIZE = 128
SCREEN_SIZE = 256


def ensure(path):
    if not os.path.isdir(path):
        os.makedirs(path)


def main():
    ensure(WORLD_DIR)
    ensure(SCREEN_DIR)
    source = Image.open(SRC).convert("RGBA")
    width, height = source.size
    if width != FRAME or height % FRAME != 0:
        print("unexpected source size %dx%d" % (width, height))
        return 1
    count = height // FRAME
    nearest = Image.NEAREST if hasattr(Image, "NEAREST") else Image.Resampling.NEAREST
    tiles = SCREEN_SIZE // FRAME
    for index in range(count):
        frame = source.crop((0, index * FRAME, FRAME, (index + 1) * FRAME))
        world = frame.resize((WORLD_SIZE, WORLD_SIZE), nearest)
        world.save(os.path.join(WORLD_DIR, "nether_portal_%02d.png" % index), "PNG")
        screen = Image.new("RGBA", (SCREEN_SIZE, SCREEN_SIZE))
        for ty in range(tiles):
            for tx in range(tiles):
                screen.paste(frame, (tx * FRAME, ty * FRAME))
        screen.save(os.path.join(SCREEN_DIR, "nether_portal_screen_%02d.png" % index), "PNG")
    print("portal frames: %d (world %dpx, screen %dpx)" % (count, WORLD_SIZE, SCREEN_SIZE))
    return 0


if __name__ == "__main__":
    sys.exit(main())