-- config/blueprints.lua —— 下界传送门蓝图声明（纯数据）
-- '*' = 黑曜石；'#' = 必须是空气（四个角）；'%' = 必须是空气，成形后变成传送门方块。
-- 图案上下左右都对称，所以不需要朝向 / 镜像参数。
MCF_NETHER_BLUEPRINTS = {
    {
        key = "nether:portal",
        dim = -1, -- 任何维度都能成形
        rows = {
            "#**#",
            "*%%*",
            "*%%*",
            "*%%*",
            "#**#",
        },
        palette = { ["*"] = "obsidian" },
        fill = { glyph = "%", block = "nether_portal" },
        noCollide = true, -- 成形期间隐藏 10 格黑曜石的碰撞
        linkKey = "nether", -- 站进去后传到下界；在下界则回主世界
    },
}
return MCF_NETHER_BLUEPRINTS