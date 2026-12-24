-- scripts/load/09_detail_bloodmoon_command.lua —— 血月筑城详情布局「守夜指挥台」
-- 内容区 y=216..556 按组 id 排布：
--   formation(2)   左右并排 380x300
--   waves/bloodmoon/prep(3)  三列 264x310（world 群系组已整组移除）
--   difficulty(5)  上三下二 280x164 居中
-- 当前配置摘要并入顶部组信息带右侧（x=620..1070，单行实时刷新）。
Grid = Grid or {}
Grid.DetailLayouts = Grid.DetailLayouts or {}
local M = {}
local function SummaryText(ctx)
    local UI = ctx.UI
    local DV = Grid.DetailVote
    local parts = {}
    if DV ~= nil and type(DV.Groups) == "function" then
        local ok, groups = pcall(DV.Groups)
        if ok and type(groups) == "table" then
            for i = 1, #groups do
                local g = groups[i]
                local choice = (type(DV.LocalVote) == "function") and DV.LocalVote(g.id) or nil
                local name = choice
                if type(DV.OptionText) == "function" and choice ~= nil then
                    name = DV.OptionText(g.id, choice)
                end
                if name == nil or name == "" then
                    local opts = g.options or {}
                    if opts[1] ~= nil and type(DV.OptionText) == "function" then
                        name = DV.OptionText(g.id, opts[1].id)
                    end
                end
                if name ~= nil and name ~= "" then
                    parts[#parts + 1] = tostring(name)
                end
            end
        end
    end
    local head = UI.Text("command_summary", "当前配置")
    if #parts == 0 then return head end
    return head .. "：" .. table.concat(parts, " / ")
end
local SUMMARY_X, SUMMARY_Y, SUMMARY_W = 620, 162, 450
function M.Build(ctx)
    local UI = ctx.UI
    local group, root, prefixes = ctx.group, ctx.root, ctx.prefixes
    local widget = prefixes.detailWidget or "mcfv_dtl"
    local sumName = widget .. "_cmd_summary"
    -- 摘要挂在组信息带中心片内部，避免被信息带底图盖住
    local gh = UI.groupHeaderParts or {}
    local bandHost = gh.host or root
    local offX, offY = tonumber(gh.offX) or 0, tonumber(gh.offY) or 0
    UI.AddText(sumName, UI.FitTextPx(SummaryText(ctx), "Readout", SUMMARY_W),
        SUMMARY_X + offX, SUMMARY_Y + offY, "Readout", bandHost, 6)
    UI.RegisterClamp(sumName, SUMMARY_W, "Readout")
    ctx.summaryName = sumName
    local options = group.options or {}
    local n = #options
    local gid = tostring(group.id or "")
    local panelW = tonumber(((ctx.cfg or {}).panel or {}).width) or 1120
    local list = {}
    local prefixBase = prefixes.optionBg or "mcfv_opt"
    if gid == "formation" or n == 2 then
        local w, h, gap = 380, 300, 140
        local x0 = (panelW - (2 * w + gap)) / 2
        for k = 1, n do list[k] = { x0 + (k - 1) * (w + gap), 216, w, h, "duo" } end
    elseif n == 5 or gid == "difficulty" then
        local w, h, gap = 280, 164, 20
        local x0 = (panelW - (3 * w + 2 * gap)) / 2
        local x2 = (panelW - (2 * w + gap)) / 2
        for k = 1, n do
            if k <= 3 then
                list[k] = { x0 + (k - 1) * (w + gap), 216, w, h, "five" }
            else
                list[k] = { x2 + (k - 4) * (w + gap), 392, w, h, "five" }
            end
        end
    else
        local w, h, gap = 264, 310, 36
        local x0 = (panelW - (3 * w + 2 * gap)) / 2
        for k = 1, n do list[k] = { x0 + (k - 1) * (w + gap), 216, w, h, "tri" } end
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
    local UI = ctx.UI
    if ctx.summaryName ~= nil then
        UI.SetText(ctx.summaryName, UI.FitTextPx(SummaryText(ctx), "Readout", SUMMARY_W))
    end
    if type(UI.RefreshTiles) == "function" then UI.RefreshTiles() end
end
Grid.DetailLayouts.bloodmoon_command = M
return M