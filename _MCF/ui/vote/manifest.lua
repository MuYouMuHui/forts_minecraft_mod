--  ui/vote/manifest.lua —— 投票界面九宫格清单（生成器产物，别手改）
--  由 AI_WORK/_MCF/tools/gen_vote_ui_textures.py 写出。
--  引擎的 dofile 不返回 chunk 值，所以清单自己写全局 MCF_UI_MANIFEST；
--  db/sprites.lua 与 scripts/load/04_panel.lua 都只读这个全局，运行期不再 dofile。
MCF_UI_MANIFEST = {
    scale = 2,
    slices = {
        bar = { border = { 0, 0, 0, 0 }, src = { 128, 16 }, parts = { "c" } },
        bar_fg = { border = { 0, 0, 0, 0 }, src = { 128, 16 }, parts = { "c" } },
        card = { border = { 4, 4, 4, 4 }, src = { 160, 80 }, parts = { "tl", "t", "tr", "l", "c", "r", "bl", "b", "br" } },
        card_lead = { border = { 4, 4, 4, 4 }, src = { 160, 80 }, parts = { "tl", "t", "tr", "l", "c", "r", "bl", "b", "br" } },
        card_on = { border = { 4, 4, 4, 4 }, src = { 160, 80 }, parts = { "tl", "t", "tr", "l", "c", "r", "bl", "b", "br" } },
        panel = { border = { 8, 8, 8, 8 }, src = { 240, 96 }, parts = { "tl", "t", "tr", "l", "c", "r", "bl", "b", "br" } },
        pill = { border = { 3, 3, 3, 3 }, src = { 96, 32 }, parts = { "tl", "t", "tr", "l", "c", "r", "bl", "b", "br" } },
        pill_on = { border = { 3, 3, 3, 3 }, src = { 96, 32 }, parts = { "tl", "t", "tr", "l", "c", "r", "bl", "b", "br" } },
        slot = { border = { 2, 2, 2, 2 }, src = { 64, 48 }, parts = { "tl", "t", "tr", "l", "c", "r", "bl", "b", "br" } },
    },
}
return MCF_UI_MANIFEST
