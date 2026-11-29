-- 04_tooltip_render.lua —— 提示框渲染封装（**唯一实现**）
-- 背景：背包（scripts/player/ui/04_tooltip.lua）与 JEI（08_jei.lua）原来各写一套
-- 建框代码。结果是"底色换了锚点、文字没跟着走"：底板被删掉重建到新锚点，
-- 而文本控件因为删除时用错了 parent（拿根节点去删挂在底板下面的子控件），
-- 一直删不掉，随后 AddTextControl 因同名已存在而静默失败 —— 屏幕上就是
-- 一块没有字的黑色底板 + 一堆停在旧位置的旧文字。
-- 这个文件把"建 / 删 / 挪"收成一份，调用方只准备数据：
-- local spec = {
-- root = "MCFP_INV_TIP", -- 底板控件名（挂在根节点）
-- prefix = "MCFP_INV_TIP_", -- 子控件前缀（挂在底板下面）
-- rows = { -- 逐行内容，第 1 行通常是标题
-- { text = "金块", colour = {...}, style = "Normal", gap = 3 },
-- { text = "gold_block", colour = {...}, style = "Normal" },
-- { text = "9 个金锭压成一块。", colour = {...}, style = "Normal" },
-- },
-- bgColour = {...}, borderColour = {...},
-- padX = 9, padY = 7, lineHeight = 16,
-- minWidth = 128, maxWidth = 300,
-- z = 10, -- 底板层（文字 = z + 1）
-- mx = mouseX, my = mouseY, -- 位置按鼠标算
-- offsetX = 16, offsetY = 16,
-- hint = { forceRight = true }, -- 按格子列判定的结论（可选）
-- maxLines = 16, -- 删除时的扫描上限
-- }
-- local w, h, anchor, leftSide, x, y = TipRender.Build(spec)
-- 三条铁律（都是踩过的坑）：
-- 1) 锚点只用左上角。引擎创建子控件时拿**父控件的锚点**当坐标原点，
-- 底板一旦改成右上角对齐，子控件即使自己写 TOP_LEFT 也会整体被推到框右边
-- （"黑框在左、文字在右"）。方向靠坐标算，不靠锚点。
-- 2) 子控件必须挂在底板下面（parent = root）。挂在根节点上会被底板整块盖住，
-- 表现是"一块空白黑方块"。
-- 3) 建完必须用 ControlExists 核实。AddSpriteControl / AddTextControl 返回 void，
-- MCF_Invoke 因此永远返回 true —— 贴图名写错时控件其实没建出来，却被当成成功，
-- 后面的子控件全挂在不存在的父控件上，结果就是"悬浮后什么都不显示"。
local __MCF_SCOPE = MCFModules.inventory_ui -- 本机模块上下文
local R = {}
__MCF_SCOPE.TipRender = R
-- 描边 / 文本的固定后缀（对外可见：清理与自检都要用到）
R.SUFFIX_TITLE = "TITLE"
R.SUFFIX_ID = "ID"
R.SUFFIX_LINE = "LINE_"   -- + 序号
R.SUFFIX_BD = "BD_"       -- + 1..4 上/下/左/右
-- 底板 / 描边用的纯色贴图，以及它不可用时的兜底。
-- 两块都在 db/actors_sprites.lua 注册过；兜底是为了万一某个版本缺资源时
-- 提示框退化成"有底无描边"，而不是整块消失。
R.BASE_SPRITE = "MCFP_TIP_SOLID"
R.FALLBACK_SPRITE = "MCFP_SLOT"
-- ★ 只落盘（SubLogFile，见 ui/01_layout.lua）：提示框每帧重建，
-- tip place / panel widened / overflow corrected 这些诊断不能走裸 Log，
-- 一上控制台就是刷屏。
local function LogLine(msg)
    local text = "tip: " .. tostring(msg)
    if type(__MCF_SCOPE.SubLogFile) == "function" then
        __MCF_SCOPE.SubLogFile(text)
        return
    end
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        MCFLog.Write("[MCF.Players] ", text, true)
        return
    end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.Players] " .. text)
    end
end
-- 存在才删。parent 必须写对：子控件挂在底板下面，用根节点去删是删不掉的。
local function DelCtl(parent, name)
    if type(DeleteControl) ~= "function" then return false end
    if type(ControlExists) == "function" then
        local ok, exists = MCF_Invoke(ControlExists, parent, name)
        if ok and not exists then return false end
    end
    MCF_Invoke(DeleteControl, parent, name)
    return true
end
-- 控件真的在那儿吗？
-- 没有 ControlExists 的宿主（早期版本 / 测试桩）无法核实，按"建成功"处理，
-- 否则所有调用方都会以为失败。
local function ExistsIn(parent, name)
    if type(ControlExists) ~= "function" then return true end
    local ok, exists = MCF_Invoke(ControlExists, parent, name)
    if not ok then return true end
    return exists == true
end
local function SpanPx(text, style)
    local fn = __MCF_SCOPE.TextPx
    local sp = __MCF_SCOPE.StylePx
    local size = (type(sp) == "function") and sp(style) or 12
    if type(fn) == "function" then
        local ok, w = MCF_Invoke(fn, tostring(text or ""), size)
        if ok and type(w) == "number" then return w end
    end
    return #tostring(text or "") * 6
end
-- 逐字符估宽，一旦超预算就把尾巴换成 "…"。
-- 用于"折行也放不下"的兜底（不可断的长串），保证文字不会宽过预算。
local function TruncatePx(text, style, maxPx)
    text = tostring(text or "")
    if SpanPx(text, style) <= maxPx then return text end
    local ell = "…"
    local ellPx = SpanPx(ell, style)
    local out = ""
    if type(__MCF_SCOPE.UTF8_CHAR) == "string" then
        for ch in string.gmatch(text, __MCF_SCOPE.UTF8_CHAR) do
            if SpanPx(out .. ch, style) + ellPx > maxPx then break end
            out = out .. ch
        end
    end
    return out .. ell
end
-- 读回一个**已建**文字控件的真实排版宽度（像素）。量不到返回 nil。
-- 引擎要等控件建出来才给得出宽度（API: GetControlSize），所以这一步只能放在
-- 建行之后 —— 也是"估算字号偏小、文字冲出底板甚至冲出屏幕"的唯一可靠修法。
local function RealWidth(parent, name)
    if type(GetControlSize) ~= "function" then return nil end
    local ok, size = MCF_Invoke(GetControlSize, parent, name)
    if not ok or type(size) ~= "table" then return nil end
    local w = tonumber(size.x) or tonumber(size[1])
    if w == nil or w ~= w or w <= 0 then return nil end
    return w
end
-- 读回一行文字的**真实排版高度**（像素）。量不到返回 nil。
-- 为什么需要它：配置里的 tooltipLineHeight 是拍的（默认 16，实际字号由引擎按
-- style 决定）。框高按估的行高算，真实行高一高，最后一行就被底板下缘切掉 ——
-- 用户截图里"底部操作提示只剩上半截、框短了一截"就是这个。
local function RealHeight(parent, name)
    if type(GetControlSize) ~= "function" then return nil end
    local ok, size = MCF_Invoke(GetControlSize, parent, name)
    if not ok or type(size) ~= "table" then return nil end
    local h = tonumber(size.y) or tonumber(size[2])
    if h == nil or h ~= h or h <= 0 then return nil end
    return h
end
-- 把行按 maxPx 重折 + 截断，总行数不超过 limit。
-- 只在"实测比估算宽很多、底板顶到屏幕宽仍装不下"时用。
local function FitRows(src, maxPx, limit)
    local out = {}
    for i = 1, #src do
        local r = src[i]
        if type(r) == "table" then
            local pieces = { r.text }
            if SpanPx(r.text, r.style) > maxPx and type(__MCF_SCOPE.WrapText) == "function" then
                local ok, value = MCF_Invoke(__MCF_SCOPE.WrapText, r.text, r.style, maxPx)
                if ok and type(value) == "table" and #value > 0 then pieces = value end
            end
            for k = 1, #pieces do
                if #out >= limit then
                    local last = out[#out]
                    if type(last) == "table" and type(last.text) == "string"
                        and not string.find(last.text, "…", 1, true) then
                        last.text = last.text .. "…"
                    end
                    return out
                end
                local row = {}
                for key, value in pairs(r) do row[key] = value end
                row.text = TruncatePx(pieces[k], r.style, maxPx)
                row.realPx = nil
                row.gap = (k == 1) and (tonumber(r.gap) or 0) or 0
                out[#out + 1] = row
            end
        end
    end
    return out
end
-- 建一张纯色贴图控件，并核实它确实建出来了。
-- 贴图名无效时 AddSpriteControl 不会报错（返回 void），这里靠 ControlExists 兜住：
-- 先用 BASE_SPRITE，不在就删掉重建成 FALLBACK_SPRITE，还不在就如实返回 false。
local function Sprite(parent, name, anchor, size, pos)
    if type(AddSpriteControl) ~= "function" then return false end
    DelCtl(parent, name)   -- 同名残留先清掉，否则 Add 会静默失败
    MCF_Invoke(AddSpriteControl, parent, name, R.BASE_SPRITE, anchor, size, pos, false)
    if ExistsIn(parent, name) then return true end
    DelCtl(parent, name)
    MCF_Invoke(AddSpriteControl, parent, name, R.FALLBACK_SPRITE, anchor, size, pos, false)
    return ExistsIn(parent, name)
end
-- 建一行文字，并核实。字体按顺序试：请求的样式 -> Normal -> Fine。
-- "Fine"（tips 字体）对中文不一定有字形，会退化成"有框没字"，所以它排最后。
local function Text(parent, name, text, anchor, pos, style)
    if type(AddTextControl) ~= "function" then return false end
    local order = { style, "Normal", "Fine" }
    for i = 1, #order do
        local st = order[i]
        if type(st) == "string" and st ~= "" then
            DelCtl(parent, name)
            MCF_Invoke(AddTextControl, parent, name, tostring(text or ""), anchor, pos, false, st)
            if ExistsIn(parent, name) then return true end
        end
    end
    return false
end
-- 一条子控件要被删的两套前缀：
-- 留下的孤儿叫 "MCFP_INV_TIP_LINE_LINE_1"）。两套都扫，升级后才不会有老文字残留。
local function PrefixList(prefix)
    local list = { prefix }
    if type(prefix) == "string" and prefix ~= "" then
        list[#list + 1] = prefix .. R.SUFFIX_LINE
    end
    return list
end
-- 彻底删除一块提示框。spec 只需要 root / prefix / maxLines。
function R.Delete(spec)
    if type(spec) ~= "table" then return end
    local root = spec.root
    local prefix = spec.prefix
    if type(root) ~= "string" or root == "" then return end
    if type(prefix) ~= "string" or prefix == "" then prefix = root .. "_" end
    local n = math.max(tonumber(spec.maxLines) or 16, 1)
    local prefixes = PrefixList(prefix)
    return __MCF_SCOPE.RunScreen(function()
        for p = 1, #prefixes do
            local pfx = prefixes[p]
            -- 1) 子控件：挂在底板下面（parent = root）
            for i = 1, n do DelCtl(root, pfx .. R.SUFFIX_LINE .. i) end
            DelCtl(root, pfx .. R.SUFFIX_TITLE)
            DelCtl(root, pfx .. R.SUFFIX_ID)
            for i = 1, 4 do DelCtl(root, pfx .. R.SUFFIX_BD .. i) end
            -- 3) 兜底：异常路径可能把子控件留在了根节点上（父控件被删、子控件成孤儿）。
            -- 不兜这一遍，下次 Add* 会因同名失败，表现就是"框更新了、字没更新"。
            for i = 1, n do DelCtl("", pfx .. R.SUFFIX_LINE .. i) end
            DelCtl("", pfx .. R.SUFFIX_TITLE)
            DelCtl("", pfx .. R.SUFFIX_ID)
            for i = 1, 4 do DelCtl("", pfx .. R.SUFFIX_BD .. i) end
        end
        -- 2) 底板本身最后删（先删底板会让子控件成孤儿，只能靠上面那轮兜底）
        DelCtl("", root)
        return true
    end)
end
-- 只挪位置（内容与尺寸都没变时每帧走这条）。
-- 文字是底板的子控件，底板一动它们就跟着动 —— 位置的唯一真源。
function R.Move(spec, x, y)
    if type(spec) ~= "table" then return false end
    local root = spec.root
    if type(root) ~= "string" or root == "" then return false end
    if type(SetControlRelativePos) ~= "function" then return false end
    local z = tonumber(spec.z) or 10
    return __MCF_SCOPE.RunScreen(function()
        MCF_Invoke(SetControlRelativePos, "", root, { x = x, y = y, z = z })
        return true
    end) ~= nil
end
-- 按 spec 算出"该用什么尺寸 / 该摆在哪"，不建控件。
-- 返回 w, h, anchor, leftSide, x, y
-- anchor 恒为左上角；leftSide 只表示这一帧框翻到了鼠标左边。
function R.Measure(spec)
    spec = type(spec) == "table" and spec or {}
    local rows = spec.rows or {}
    local padX = tonumber(spec.padX) or 9
    local padY = tonumber(spec.padY) or 7
    local lineH = tonumber(spec.lineHeight) or 16
    local minW = tonumber(spec.minWidth) or 128
    local maxW = tonumber(spec.maxWidth) or 300
    local maxPx, gapTotal = 0, 0
    for i = 1, #rows do
        local r = rows[i]
        if type(r) == "table" then
            -- 行宽优先用"实测反馈"（TooltipLines 写入的 realPx，已按上一次
            -- 实测/估算比例校正）；没有才退回纯估算。
            local px = tonumber(r.realPx) or SpanPx(r.text, r.style)
            if px > maxPx then maxPx = px end
            gapTotal = gapTotal + (tonumber(r.gap) or 0)
        end
    end
    local contentH = __MCF_SCOPE.TipContentHeight(#rows, lineH, gapTotal)
    -- 屏幕边界统一走 TipScreenBounds：hint 里的实测值 > 现场探针 > 加载期缓存 > config。
    -- （原来直接调 ScreenSize()，只开商店 / 只开 JEI 时探针不在，就退回 1920，
    -- 于是 1366 的窗口右缘会把框裁掉。）
    local sw, sh = nil, nil
    if type(__MCF_SCOPE.TipScreenBounds) == "function" then
        sw, sh = __MCF_SCOPE.TipScreenBounds(spec.hint)
    end
    if sw == nil and type(__MCF_SCOPE.ScreenSize) == "function" then
        sw, sh = __MCF_SCOPE.ScreenSize()
    end
    -- 屏幕硬上限：配置把 tooltipWidth 写得比屏幕还大时也得放得下，
    -- 否则底板再宽也只能贴到屏幕边，右边那一截永远在画面外。
    if type(sw) == "number" and sw == sw and sw > 0 and maxW > sw - 2 then
        maxW = sw - 2
    end
    if maxW < 1 then maxW = 1 end
    if minW > maxW then minW = maxW end
    local w, h = __MCF_SCOPE.TipPanelSize(maxPx, contentH, padX, padY, minW, maxW)
    local x, y, leftSide = __MCF_SCOPE.PlaceTipRect(
        tonumber(spec.mx) or 0, tonumber(spec.my) or 0, w, h,
        tonumber(spec.offsetX) or 16, tonumber(spec.offsetY) or 16,
        sw, sh, __MCF_SCOPE.TipRightAllowed(), spec.hint)
    return w, h, __MCF_SCOPE.TipAnchorId(leftSide), leftSide == true, x, y
end
-- 只按**已知尺寸**算坐标（内容没变时用）：
-- 这时不该再量一次文字，更重要的是不能拿"空 rows 量出来的最小宽度"当真实宽度 ——
-- 往左展开时左缘 = 鼠标 - 偏移 - 宽，宽度算小了框就会盖住鼠标。
-- 返回 x, y, leftSide（含义同 PlaceTipRect）。
function R.PlaceFor(spec, w, h)
    spec = type(spec) == "table" and spec or {}
    local sw, sh = nil, nil
    if type(__MCF_SCOPE.TipScreenBounds) == "function" then
        sw, sh = __MCF_SCOPE.TipScreenBounds(spec.hint)
    end
    if sw == nil and type(__MCF_SCOPE.ScreenSize) == "function" then
        sw, sh = __MCF_SCOPE.ScreenSize()
    end
    return __MCF_SCOPE.PlaceTipRect(
        tonumber(spec.mx) or 0, tonumber(spec.my) or 0,
        tonumber(w) or 0, tonumber(h) or 0,
        tonumber(spec.offsetX) or 16, tonumber(spec.offsetY) or 16,
        sw, sh, __MCF_SCOPE.TipRightAllowed(), spec.hint)
end
-- 整块重建：底板 + 4 条描边 + 逐行文字。
-- 所有控件一律 ANCHOR_TOP_LEFT：底板在根节点里用左上角，子控件在底板的局部坐标系里
-- 也用左上角 —— 底板一动，文字必然跟着走，不存在"底板换了锚点、文字留在老位置"。
function R.Build(spec)
    spec = type(spec) == "table" and spec or {}
    local root = spec.root
    if type(root) ~= "string" or root == "" then return nil end
    local prefix = spec.prefix
    if type(prefix) ~= "string" or prefix == "" then prefix = root .. "_" end
    local rows = spec.rows or {}
    local padX = tonumber(spec.padX) or 9
    local padY = tonumber(spec.padY) or 7
    local lineH = tonumber(spec.lineHeight) or 16
    local z = tonumber(spec.z) or 10
    local w, h, anchor, leftSide, x, y = R.Measure(spec)
    R.Delete(spec)
    local realRows = rows          -- 最终真正建出来的行（可能被二次折行改过）
    local maxLines = math.max(1, tonumber(spec.maxLines) or 16)
    local okBuild, detail = __MCF_SCOPE.RunScreen(function()
        local aTL = __MCF_SCOPE.TipAnchorId(false)
        -- 建行 / 清行 / 量行都封成小函数：底板被实测放大后要重画描边，
        -- 文字太宽时还要重排一次，这些都得能重复调用。
        local function makeRows(list)
            local failed, ty = 0, padY + 1
            for i = 1, #list do
                local r = list[i]
                if type(r) == "table" then
                    ty = ty + (tonumber(r.gap) or 0)
                    local name = prefix .. R.SUFFIX_LINE .. i
                    local okText = Text(root, name, r.text, aTL,
                        { x = padX + 1, y = ty, z = z + 1 }, r.style or "Normal")
                    if okText and type(r.colour) == "table" then
                        __MCF_SCOPE.SetColour(root, name, r.colour)
                    elseif not okText then
                        failed = failed + 1
                    end
                    ty = ty + lineH
                end
            end
            return failed
        end
        local function dropRows()
            for i = 1, maxLines do
                DelCtl(root, prefix .. R.SUFFIX_LINE .. i)
            end
        end
        local function measureRows(list)
            local realMax, estMax = 0, 0
            for i = 1, #list do
                local r = list[i]
                if type(r) == "table" then
                    local est = SpanPx(r.text, r.style)
                    if est > estMax then estMax = est end
                    local rw = RealWidth(root, prefix .. R.SUFFIX_LINE .. i)
                    if rw ~= nil and rw > realMax then realMax = rw end
                end
            end
            return realMax, estMax
        end
        -- 底板：宽高至少 1px，否则某些版本会直接不建控件
        local made = Sprite("", root, aTL,
            { x = math.max(1, w), y = math.max(1, h), z = 0 },
            { x = x, y = y, z = z })
        if not made then
            return false, "base sprite missing: " .. tostring(R.BASE_SPRITE)
        end
        if type(SetControlColour) == "function" and type(spec.bgColour) == "table" then
            __MCF_SCOPE.SetColour("", root, spec.bgColour)
        end
        -- 4 条描边：底板外沿各 1px，全部相对底板的左上角。
        -- 底板宽度被实测放大时要按新宽度重画，所以封成函数。
        local strips = {
            { x = -1, y = -1, w = w + 2, h = 1 },
            { x = -1, y = h, w = w + 2, h = 1 },
            { x = -1, y = 0, w = 1, h = h },
            { x = w, y = 0, w = 1, h = h },
        }
        local function makeBorder(curW, curH)
            curH = tonumber(curH) or h
            strips[1].w = curW + 2
            strips[2].w = curW + 2
            -- 下描边跟着框高走：框被撑高之后不重画，下边框还留在老高度，
            -- 视觉上就是"框底少一截、文字压在框外"。
            strips[2].y = curH
            strips[3].h = curH
            strips[4].x = curW
            strips[4].h = curH
            for i = 1, 4 do
                local st = strips[i]
                local name = prefix .. R.SUFFIX_BD .. i
                local okBd = Sprite(root, name, aTL,
                    { x = math.max(1, st.w), y = math.max(1, st.h), z = z },
                    { x = st.x, y = st.y, z = z })
                if okBd and type(spec.borderColour) == "table" then
                    __MCF_SCOPE.SetColour(root, name, spec.borderColour)
                end
            end
        end
        makeBorder(w, h)
        -- 逐行文字（全部挂在底板下面，只写一次局部坐标）
        local failed = makeRows(realRows)
        -- 建完立即实测（GetControlSize）。CharPx 只是估算，真实排版常常更宽：
        -- 底板于是比自己的文字窄，长行被屏幕边缘裁掉 —— 用户看到的就是这个。
        -- 1) 回写"实测 / 估算"比例，供下一次排版定尺（TooltipLines 的 realPx）；
        -- 2) 底板不够宽 -> SetControlSize 撑到实测宽度 + 重画描边 + 按新宽度重摆；
        -- 3) 连屏幕都装不下 -> 按比例重折 / 截断一次，再量一遍。
        -- ★ 实测 / 纠正整段兜进 pcall：万一某个引擎接口在个别版本上出意外，
        -- 也只是“这一帧没纠正”，绝不能连累整块提示框消失。
        local okFix, fixErr = pcall(function()
            local realMax, estMax = measureRows(realRows)
            if realMax > 0 and estMax > 0 then
                local ratio = realMax / estMax
                local scale = (tonumber(__MCF_SCOPE.TipRealScale) or 1) * 0.5 + ratio * 0.5
                if scale < 0.6 then scale = 0.6 elseif scale > 2.5 then scale = 2.5 end
                __MCF_SCOPE.TipRealScale = scale
                local sw = nil
                if type(__MCF_SCOPE.TipScreenBounds) == "function" then
                    sw = __MCF_SCOPE.TipScreenBounds(spec.hint)
                elseif type(__MCF_SCOPE.ScreenSize) == "function" then
                    -- 注意：ScreenSize() 返回 (w, h)。必须用括号截断成 1 个值，
                    -- 否则 tonumber(w, h) 会把 h 当成进制 -> "base out of range" 报错。
                    sw = tonumber((__MCF_SCOPE.ScreenSize()))
                end
                local capW = tonumber(spec.maxWidth) or (realMax + 2 * padX + 2)
                if type(sw) == "number" and sw == sw and sw > 0 and capW > sw - 2 then capW = sw - 2 end
                if capW < 1 then capW = 1 end
                local needW = math.floor(realMax + 2 * padX + 2)
                if needW > capW then
                    -- 屏幕都装不下：按实测比例收紧折行预算，重排 + 逐行截断一次。
                    local budget = math.max(40, (capW - 2 * padX - 2) / ratio)
                    local again = FitRows(realRows, budget, maxLines)
                    if #again > 0 then
                        dropRows()
                        realRows = again
                        failed = makeRows(realRows)
                        local r2, e2 = measureRows(realRows)
                        if r2 > 0 then
                            realMax, estMax = r2, e2
                            needW = math.floor(realMax + 2 * padX + 2)
                        end
                    end
                    LogLine(string.format("tip overflow corrected: %s need=%d cap=%d ratio=%.2f rows=%d",
                        tostring(root), needW, capW, ratio, #realRows))
                end
                local newW = math.floor(realMax + 2 * padX + 2)
                local minW = tonumber(spec.minWidth) or 1
                if newW < minW then newW = minW end
                if newW > capW then newW = capW end
                if newW > w and type(SetControlSize) == "function" then
                    local size = { x = newW, y = math.max(1, h), z = 0 }
                    if type(Vec3) == "function" then size = Vec3(newW, math.max(1, h), 0) end
                    MCF_Invoke(SetControlSize, "", root, size)
                    makeBorder(newW, h)
                    -- 宽度变了：往左展开的左缘必须重算，否则框会盖住鼠标
                    local nx, ny = R.PlaceFor(spec, newW, h)
                    MCF_Invoke(SetControlRelativePos, "", root, { x = nx, y = ny, z = z })
                    LogLine(string.format("tip panel widened: %s %d -> %d (cap=%d)",
                        tostring(root), math.floor(w), newW, capW))
                    w, x, y = newW, nx, ny
                end
            end
        end)
        if not okFix then
            LogLine("post-build measure failed: " .. tostring(fixErr))
        end
        -- ★ 高度校正（v0.8.3）：行数在建行**之后**还可能变（上面 FitRows 重折会把
        -- 一行折成两三行），而 h 是建行**之前**按当时行数算出来的 —— 多出来的行就
        -- 被底板下缘切掉。实机 log 里那组
        --   tip overflow corrected: ... rows=4 / tip place: ... w=640 h=70
        -- 就是它：h=70 只够 3 行（3×16 + 2×7 + 2），却要画 4 行 ⇒ 最后一行
        -- （底部操作提示）只剩上半截，用户看到的是"框短了一截"。
        -- 修法：按"最终行数 × 实测行高"重算一次，只往大改（要缩小就让下一次
        -- 悬停重建去走 Measure 的正常路径）。
        -- 行高优先用 GetControlSize 量到的真实值：字号是引擎按 style 定的，
        -- 配置里的 tooltipLineHeight 只是估的；量到离谱值就退回配置值。
        local okFitH, fitHErr = pcall(function()
            local gapTotal = 0
            for i = 1, #realRows do
                local r = realRows[i]
                if type(r) == "table" then gapTotal = gapTotal + (tonumber(r.gap) or 0) end
            end
            local rowH = lineH
            for i = 1, #realRows do
                local rh = RealHeight(root, prefix .. R.SUFFIX_LINE .. i)
                if rh ~= nil and rh > rowH then rowH = rh end
            end
            -- 3 倍是安全阀：某个版本若把整块面板的高度当成行高返回，别把框撑到天上去。
            if rowH > lineH * 3 then rowH = lineH end
            local wantH = math.floor(
                __MCF_SCOPE.TipContentHeight(#realRows, rowH, gapTotal) + 2 * padY + 2)
            if wantH <= h then return end
            local oldH = h
            lineH, h = rowH, wantH
            dropRows()
            failed = makeRows(realRows)
            if type(SetControlSize) == "function" then
                local size = { x = math.max(1, w), y = math.max(1, h), z = 0 }
                if type(Vec3) == "function" then size = Vec3(math.max(1, w), math.max(1, h), 0) end
                MCF_Invoke(SetControlSize, "", root, size)
            end
            makeBorder(w, h)
            local nx, ny = R.PlaceFor(spec, w, h)
            MCF_Invoke(SetControlRelativePos, "", root, { x = nx, y = ny, z = z })
            x, y = nx, ny
            LogLine(string.format("tip panel taller: %s h %d -> %d rows=%d lineH=%d",
                tostring(root), math.floor(oldH), math.floor(h), #realRows, math.floor(lineH)))
        end)
        if not okFitH then
            LogLine("post-build height fix failed: " .. tostring(fitHErr))
        end
        -- 摆放自检：只在数值变化时记一行。排查"框出屏"先看这里 ——
        -- sw 是不是窗口的真实宽度、x + w 有没有越过它，一眼就能定位。
        local dbgW, dbgH = nil, nil
        if type(__MCF_SCOPE.TipScreenBounds) == "function" then
            dbgW, dbgH = __MCF_SCOPE.TipScreenBounds(spec.hint)
        end
        local sig = string.format("%s|%d|%d|%d|%d", tostring(root),
            math.floor(dbgW or 0), math.floor(dbgH or 0), math.floor(w), math.floor(x))
        if __MCF_SCOPE.TipPlaceLogged ~= sig then
            __MCF_SCOPE.TipPlaceLogged = sig
            LogLine(string.format("tip place: %s sw=%d sh=%d x=%d y=%d w=%d h=%d left=%s",
                tostring(root), math.floor(dbgW or 0), math.floor(dbgH or 0),
                math.floor(x), math.floor(y), math.floor(w), math.floor(h),
                tostring(leftSide)))
        end
        if failed > 0 then
            -- 单行失败不死整块框：少一行仍比"什么都没有"好。
            -- 但全失败说明字体/文本整体有问题，那就别留一个空黑框误导人。
            LogLine(string.format("%d/%d rows failed for %s", failed, #realRows, tostring(root)))
            if failed >= #realRows then
                return false, "all rows failed"
            end
        end
        return true
    end)
    if okBuild ~= true then
        LogLine("build failed for " .. tostring(root) .. ": " .. tostring(detail))
        R.Delete(spec)
        return nil
    end
    return w, h, anchor, leftSide, x, y
end
