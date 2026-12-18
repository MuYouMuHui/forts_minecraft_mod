-- scripts/load/08_detail_bedwars_loadout.lua —— 起床战争详情布局「出征配置」
-- 左侧：行商商店卡（360x340，x=28,y=216）
-- 右侧：选项卡区（x=408..1092，宽 684）
--   2 项：两列 333x300 y=216
--   3 项：三列 216x310 y=216
--   4/5/6 项：3 列网格 216x164（4 项按 2×2 居中，5 项上三下二，6 项 3×2）
Grid = Grid or {}
Grid.DetailLayouts = Grid.DetailLayouts or {}
local M = {}
local function ShopLines(ctx)
    local text = ctx.UI.Text("loadout_shop_desc", "村民商店：开局资源与可购装备")
    local lines = {}
    for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
        if line ~= "" then lines[#lines + 1] = line end
    end
    if #lines == 0 then lines[1] = text end
    return lines
end
function M.Build(ctx)
    local UI, dp = ctx.UI, ctx.dp
    local group, root, prefixes = ctx.group, ctx.root, ctx.prefixes
    local widget = prefixes.detailWidget or "mcfv_dtl"
    local shopX, shopY, shopW, shopH = 28, 216, 360, 340
    local shopHandle = UI.BuildPanel(widget .. "_shop", "card", shopX, shopY, shopW, shopH, 2, nil, false)
    local shost, sbx, sby, sax, say = UI.HostOf(shopHandle, root, shopX, shopY)
    local lines = ShopLines(ctx)
    ctx.shopLines = {}
    for i = 1, math.min(5, #lines) do
        local nm = widget .. "_shop_line_" .. tostring(i)
        local style = (i == 1) and "Normal" or "Readout"
        UI.AddText(nm, UI.FitTextPx(lines[i], style, 324),
            18 - sbx + sax, (18 + (i - 1) * 28) - sby + say, style, shost, 6)
        UI.RegisterClamp(nm, 324, style)
        ctx.shopLines[i] = nm
    end
    local options = group.options or {}
    local n = #options
    local list = {}
    local prefixBase = prefixes.optionBg or "mcfv_opt"
    local rx, rw = 408, 684
    local y0 = 216
    if n == 2 then
        local gap = 18
        local w, h = (rw - gap) / 2, 300
        for k = 1, n do list[k] = { rx + (k - 1) * (w + gap), y0, w, h, "duo" } end
    elseif n == 3 then
        local gap = 18
        local w, h = (rw - 2 * gap) / 3, 310
        for k = 1, n do list[k] = { rx + (k - 1) * (w + gap), y0, w, h, "tri" } end
    else
        local gap, gapY, w, h = 18, 12, (rw - 2 * 18) / 3, 164
        local y2 = 392
        if n == 4 then
            local x2 = rx + (rw - (2 * w + gap)) / 2
            for k = 1, n do
                local col, row = (k - 1) % 2, math.floor((k - 1) / 2)
                list[k] = { x2 + col * (w + gap), y0 + row * (y2 - y0), w, h, "five" }
            end
        elseif n == 5 then
            local x2 = rx + (rw - (2 * w + gap)) / 2
            for k = 1, n do
                if k <= 3 then
                    list[k] = { rx + (k - 1) * (w + gap), y0, w, h, "five" }
                else
                    list[k] = { x2 + (k - 4) * (w + gap), y2, w, h, "five" }
                end
            end
        else
            for k = 1, n do
                local col, row = (k - 1) % 3, math.floor((k - 1) / 3)
                list[k] = { rx + col * (w + gap), y0 + row * (h + gapY), w, h, "five" }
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
Grid.DetailLayouts.bedwars_loadout = M
return M