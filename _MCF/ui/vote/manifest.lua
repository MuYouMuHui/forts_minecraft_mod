--  ui/vote/manifest.lua —— 投票界面九宫格清单（生成器产物，别手改）
--  由 docs/plans/tools/gen_vote_ui_textures.py 写出。
--  引擎的 dofile 不返回 chunk 值，所以清单自己写全局 MCF_UI_MANIFEST；
--  db/sprites.lua 与 scripts/load/04_panel.lua 都只读这个全局，运行期不再 dofile。
MCF_UI_MANIFEST = {
    scale = 2,
    slices = {
        bar = { border = { 0, 0, 0, 0 }, src = { 364, 10 }, parts = { "c" } },
        bar_fg = { border = { 0, 0, 0, 0 }, src = { 364, 10 }, parts = { "c" } },
        card = { border = { 3, 3, 3, 3 }, src = { 400, 40 }, parts = { "tl", "t", "tr", "l", "c", "r", "bl", "b", "br" } },
        card_on = { border = { 3, 3, 3, 3 }, src = { 400, 40 }, parts = { "tl", "t", "tr", "l", "c", "r", "bl", "b", "br" } },
        panel = { border = { 6, 6, 6, 6 }, src = { 472, 68 }, parts = { "tl", "t", "tr", "l", "c", "r", "bl", "b", "br" } },
        slot = { border = { 2, 2, 2, 2 }, src = { 36, 36 }, parts = { "tl", "t", "tr", "l", "c", "r", "bl", "b", "br" } },
        tab = { border = { 2, 2, 2, 0 }, src = { 260, 48 }, parts = { "tl", "t", "tr", "l", "c", "r" } },
        tab_on = { border = { 2, 2, 2, 0 }, src = { 260, 48 }, parts = { "tl", "t", "tr", "l", "c", "r" } },
    },
}
return MCF_UI_MANIFEST
