-- scripts/load/07_detail_hunger_arena.lua —— 饥饿游戏详情布局「竞技场」
-- 去掉占用高度的旧毒圈条，内容区 y=216..556 按选项数居中排布：
--   2 项 380x300 / 3 项 264x310 / 4 项 2×2 280x164 / 5 项上三下二 / 6 项 3×2
Grid = Grid or {}
Grid.DetailLayouts = Grid.DetailLayouts or {}
local M = {}
function M.Build(ctx)
    local UI, dp = ctx.UI, ctx.dp
    local group = ctx.group
    local root = ctx.root
    local prefixes = ctx.prefixes
    local options = group.options or {}
    local n = #options
    local panelW = tonumber(((ctx.cfg or {}).panel or {}).width) or 1120
    local y0 = 216
    local list = {}
    local prefixBase = prefixes.optionBg or "mcfv_opt"
    if n == 2 then
        local w, h, gap = 380, 300, 140
        local x0 = (panelW - (2 * w + gap)) / 2
        for k = 1, n do list[k] = { x0 + (k - 1) * (w + gap), y0, w, h, "duo" } end
    elseif n == 3 then
        local w, h, gap = 264, 310, 36
        local x0 = (panelW - (3 * w + 2 * gap)) / 2
        for k = 1, n do list[k] = { x0 + (k - 1) * (w + gap), y0, w, h, "tri" } end
    else
        -- 4/5/6 项统一用 280x164 卡片网格：4 项 2×2、5 项上三下二、6 项 3×2
        local w, h, gap = 280, 164, 20
        local y2 = 392
        if n == 4 then
            local x0 = (panelW - (2 * w + gap)) / 2
            for k = 1, n do
                local col, row = (k - 1) % 2, math.floor((k - 1) / 2)
                list[k] = { x0 + col * (w + gap), y0 + row * (y2 - y0), w, h, "five" }
            end
        elseif n == 5 then
            local x0 = (panelW - (3 * w + 2 * gap)) / 2
            local x2 = (panelW - (2 * w + gap)) / 2
            for k = 1, n do
                if k <= 3 then
                    list[k] = { x0 + (k - 1) * (w + gap), y0, w, h, "five" }
                else
                    list[k] = { x2 + (k - 4) * (w + gap), y2, w, h, "five" }
                end
            end
        else
            local gapY = 12
            local x0 = (panelW - (3 * w + 2 * gap)) / 2
            for k = 1, n do
                local col, row = (k - 1) % 3, math.floor((k - 1) / 3)
                list[k] = { x0 + col * (w + gap), y0 + row * (h + gapY), w, h, "five" }
            end
        end
    end
    for k = 1, n do
        local item = list[k]
        if item ~= nil and options[k] ~= nil then
            UI.Tile(prefixBase .. string.format("_%d_%d", ctx.groupIndex, k),
                group, options[k], ctx.groupIndex, k, item[1], item[2], item[3], item[4], item[5], root)
        end
    end
end
function M.Refresh(ctx)
    if ctx.UI ~= nil and type(ctx.UI.RefreshTiles) == "function" then
        ctx.UI.RefreshTiles()
    end
end
Grid.DetailLayouts.hunger_arena = M
return M