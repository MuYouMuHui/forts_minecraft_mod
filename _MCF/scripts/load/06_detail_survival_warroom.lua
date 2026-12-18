-- scripts/load/06_detail_survival_warroom.lua —— 生存对抗详情布局「作战室」
-- 内容区 y=216..556，各组居中排布：
--   2 项        左右并排 380x300
--   3 项        三列 264x310
--   4 项        四列 232x244
--   5 项        第一排 3 张 / 第二排 2 张，均为 280x164 居中
--   6 项        3 列 × 2 行 280x164
Grid = Grid or {}
Grid.DetailLayouts = Grid.DetailLayouts or {}
local M = {}
local function Place(ctx, group, list)
    local UI = ctx.UI
    local prefixBase = (ctx.prefixes.optionBg or "mcfv_opt")
    for k = 1, #list do
        local item = list[k]
        local option = group.options[k]
        if option ~= nil and item ~= nil then
            UI.Tile(prefixBase .. string.format("_%d_%d", ctx.groupIndex, k),
                group, option, ctx.groupIndex, k, item[1], item[2], item[3], item[4], item[5], ctx.root)
        end
    end
end
local function GridList(n, dp, panelW)
    local w = tonumber(dp.fiveW) or 280
    local h = tonumber(dp.fiveH) or 164
    local gap = tonumber(dp.fiveGapX) or 20
    local y1 = tonumber(dp.fiveY) or 216
    local y2 = tonumber(dp.fiveRow2Y) or 392
    local x0 = math.floor((panelW - (3 * w + 2 * gap)) / 2 + 0.5)
    local list = {}
    if n == 5 then
        local row2W = 2 * w + gap
        local rx = math.floor((panelW - row2W) / 2 + 0.5)
        for k = 1, 5 do
            if k <= 3 then
                list[k] = { x0 + (k - 1) * (w + gap), y1, w, h, "five" }
            else
                list[k] = { rx + (k - 4) * (w + gap), y2, w, h, "five" }
            end
        end
        return list
    end
    for k = 1, n do
        local col, row = (k - 1) % 3, math.floor((k - 1) / 3)
        -- 两排间距 12，第二排底边 y=556，与食物竞技场 / 页脚按钮留足间距
        list[k] = { x0 + col * (w + gap), y1 + row * (h + 12), w, h, "five" }
    end
    return list
end
function M.Build(ctx)
    local group = ctx.group
    local dp = ctx.dp
    local gid = tostring(group.id or "")
    local options = group.options or {}
    local n = #options
    local panelW = tonumber(((ctx.cfg or {}).panel or {}).width) or 1120
    local list = {}
    if gid == "protect" or n == 5 or n == 6 then
        list = GridList(n, dp, panelW)
    elseif n == 4 and gid ~= "respawn" then
        local x0 = tonumber(dp.quadX) or 27
        local w = tonumber(dp.quadW) or 232
        local gap = tonumber(dp.quadGapX) or 46
        local y = tonumber(dp.quadY) or 264
        local h = tonumber(dp.quadH) or 244
        for k = 1, n do list[k] = { x0 + (k - 1) * (w + gap), y, w, h, "quad" } end
    elseif n == 3 then
        local w = tonumber(dp.triW) or 264
        local gap = tonumber(dp.triGapX) or 36
        local x0 = tonumber(dp.triX) or 128
        local y = tonumber(dp.triY) or 216
        local h = tonumber(dp.triH) or 310
        for k = 1, n do list[k] = { x0 + (k - 1) * (w + gap), y, w, h, "tri" } end
    else
        local w = tonumber(dp.duoW) or 380
        local h = tonumber(dp.duoH) or 300
        local gap = tonumber(dp.duoGapX) or 140
        local x0 = tonumber(dp.duoX) or 110
        local y = tonumber(dp.duoY) or 216
        for k = 1, n do list[k] = { x0 + (k - 1) * (w + gap), y, w, h, "duo" } end
    end
    Place(ctx, group, list)
end
function M.Refresh(ctx)
    if ctx.UI ~= nil and type(ctx.UI.RefreshTiles) == "function" then
        ctx.UI.RefreshTiles()
    end
end
Grid.DetailLayouts.survival_warroom = M
return M