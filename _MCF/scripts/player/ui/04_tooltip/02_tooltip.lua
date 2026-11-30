local __MCF_SCOPE = MCFModules.inventory_ui -- 本机模块上下文
-- 前置分片声明的共用依赖
local __MCF_SCOPE = __MCF_SCOPE.__MCF_SCOPE
-- 一段文字的估算宽度（像素）
function __MCF_SCOPE.TextPx(text, size)
    local w = 0
    for ch in string.gmatch(text, __MCF_SCOPE.UTF8_CHAR) do
        w = w + __MCF_SCOPE.CharPx(ch, size)
    end
    return w
end
-- 按像素宽度折行。
function __MCF_SCOPE.WrapParagraph(text, size, maxPx)
-- 先拆成字符 + 宽度，后面反复用
    local chars, widths = {}, {}
    local total = 0
    for ch in string.gmatch(text, __MCF_SCOPE.UTF8_CHAR) do
        chars[#chars + 1] = ch
        widths[#widths + 1] = __MCF_SCOPE.CharPx(ch, size)
        total = total + widths[#widths]
    end
    if total <= maxPx or #chars == 0 then return { text } end
    local out = {}
    local start = 1  -- 本行第一个字符下标
    local lineW = 0  -- 本行已占宽度
    local lastSpace = nil  -- 本行最后一个空格的下标
    local i = 1
    while i <= #chars do
        local ch, cw = chars[i], widths[i]
        if lineW + cw > maxPx and i > start then
-- 需要断行：优先断在最近的空格（英文），否则断在当前字符前
            local cut = i - 1
            if ch ~= " " and lastSpace ~= nil and lastSpace > start then
-- 空格太靠前就别用它断，否则一行只剩一两个词
                local prefixW = 0
                for k = start, lastSpace - 1 do prefixW = prefixW + widths[k] end
                if prefixW >= maxPx * 0.5 then cut = lastSpace - 1 end
            end
            local piece = table.concat(chars, "", start, cut)
            out[#out + 1] = (piece:gsub("%s+$", ""))
-- 下一行从 cut+1 开始，跳过行首空格
            start = cut + 1
            while start <= #chars and chars[start] == " " do start = start + 1 end
-- 重算本行已占宽度（start..i-1）
            lineW = 0
            lastSpace = nil
            for k = start, i - 1 do
                lineW = lineW + widths[k]
                if chars[k] == " " then lastSpace = k end
            end
        else
            lineW = lineW + cw
            if ch == " " then lastSpace = i end
            i = i + 1
        end
    end
    if start <= #chars then
        out[#out + 1] = (table.concat(chars, "", start):gsub("%s+$", ""))
    end
    if #out == 0 then out[1] = "" end
    return out
end
-- 带 "\n" 的多段文字 -> 逐行数组
function __MCF_SCOPE.WrapText(text, style, maxPx)
    local size = __MCF_SCOPE.StylePx(style)
    local out = {}
    local start = 1
    local n = #text
    while start <= n + 1 do
        local nl = string.find(text, "\n", start, true)
        local piece
        if nl == nil then
            piece = string.sub(text, start)
            start = n + 2
        else
            piece = string.sub(text, start, nl - 1)
            start = nl + 1
        end
        piece = piece:gsub("\r", "")
        if piece ~= "" then
            local wrapped = __MCF_SCOPE.WrapParagraph(piece, size, maxPx)
            for k = 1, #wrapped do out[#out + 1] = wrapped[k] end
        end
        if nl == nil then break end
    end
    return out
end
-- 物品简介（物品系统是权威来源，玩家模块的 itemDescriptions 只作缓存兜底）
function __MCF_SCOPE.DescriptionOf(item)
    local desc = nil
    if type(__MCF_SCOPE.P.DescriptionOf) == "function" then desc = __MCF_SCOPE.P.DescriptionOf(item) end
    if (type(desc) ~= "string" or desc == "") and type(__MCF_SCOPE.UI.itemDescriptions[item]) == "string" then
        desc = __MCF_SCOPE.UI.itemDescriptions[item]
    end
    return desc
end
-- 提示框**内容**的唯一生成器 —— 背包与 JEI 都调它。
-- 上一版只合并了"渲染层"（建框 / 描边 / 锚点），内容仍各写一套，
-- 结果同一个铁斧在背包里有"工具·斧·等级3"和底部操作提示，在 JEI 里没有 ——
-- 用户看到的就是"JEI 的简介少了一截"。现在内容也只留这一份。
-- entry：物品数据表。字段（全部可选，缺省即"不显示对应行"）
-- item 物品 id（必填）
-- count 数量（给了才显示"数量 n / m"）
-- worn 是否已穿戴
-- showHint 是否显示底部操作提示（背包 true；JEI 传 false 也行，默认跟随配置）
-- label 覆盖标题（缺省查物品系统）
-- desc 覆盖简介（缺省查物品系统）
-- maxLines 行数上限（缺省 TIP_MAX_LINES）
-- opts：可选微调
-- wrapPx 折行宽度（缺省按 tooltipWidth 算，与渲染层同一算式）
-- lineGap 分段间距
-- langFormat / langPick 语言函数（缺省 MCFPlayers）
function __MCF_SCOPE.TooltipLines(entry, opts)
    entry = type(entry) == "table" and entry or {}
    opts = type(opts) == "table" and opts or {}
    local s = __MCF_SCOPE.UI.settings
    local item = entry.item
    if type(item) ~= "string" or item == "" then return {} end
    local maxLines = tonumber(opts.maxLines) or tonumber(entry.maxLines)
        or __MCF_SCOPE.TIP_MAX_LINES
-- 折行宽度：留 10px 余量。CharPx 只是估算，真实字宽可能略大，
-- 不留余量的话中文行会贴着边框甚至顶出去。
-- 走共享算式 TipWrapWidth()：背包 / JEI / 商店三处折行预算必须是同一个数，
-- 而且都被屏幕宽度夹住（配置写飞了也不会宽过屏幕）。
    local maxPx = tonumber(opts.wrapPx) or __MCF_SCOPE.TipWrapWidth()
    local lineGap = tonumber(opts.lineGap) or tonumber(s.tooltipLineGap) or 3
-- 配色走通用层（MCFActors.Settings.Tooltip > Settings.Inventory），两处取同一份。
    local function C(key)
        return __MCF_SCOPE.TooltipColour(key, s[key])
    end
    local function LF(fmtZh, fmtEn, ...)
        local fn = opts.langFormat
        if type(fn) ~= "function" then
            fn = (type(MCFPlayers) == "table" and type(MCFPlayers.LangFormat) == "function")
                and MCFPlayers.LangFormat or nil
        end
        if fn ~= nil then
            local ok, text = MCF_Invoke(fn, fmtZh, fmtEn, ...)
            if ok and type(text) == "string" then return text end
        end
        return string.format(fmtZh, ...)
    end
    local function LP(zh, en)
        local fn = opts.langPick
        if type(fn) ~= "function" then
            fn = (type(MCFPlayers) == "table" and type(MCFPlayers.LangPick) == "function")
                and MCFPlayers.LangPick or nil
        end
        if fn ~= nil then
            local ok, text = MCF_Invoke(fn, zh, en)
            if ok and type(text) == "string" then return text end
        end
        return zh
    end
    local lines = {}
-- 逐行入队：**所有**行都先按像素量一遍，超宽就折行。
-- 以前只有简介折行，标题 / 属性 / 价格 / 底部操作提示都是原样推入 —— 长提示行
-- 于是冲出底板、被屏幕边缘裁掉（用户反馈的"鼠标悬浮信息超出屏幕"）。
-- 折完仍超宽的单行（不可断的长串）用 "…" 收尾，绝不把文字留在框外。
    local scale = tonumber(__MCF_SCOPE.TipRealScale) or 1
    local function clampPx(text, size)
        if __MCF_SCOPE.TextPx(text, size) <= maxPx then return text end
        local ell = "…"
        local ellPx = __MCF_SCOPE.TextPx(ell, size)
        local out = ""
        for ch in string.gmatch(text, __MCF_SCOPE.UTF8_CHAR) do
            if __MCF_SCOPE.TextPx(out .. ch, size) + ellPx > maxPx then break end
            out = out .. ch
        end
        if type(__MCF_SCOPE.SubLogFile) == "function" then
-- 正文保持英文：日志窄接口拒绝非 ANSI 字符（见 scripts/log.lua 的说明）
            __MCF_SCOPE.SubLogFile("tip: line too wide, truncated: " .. tostring(text))
        end
        return out .. ell
    end
    local function pushOne(text, colour, style, gap)
        lines[#lines + 1] = {
            text = text,
            colour = colour,
            style = style,
            gap = tonumber(gap) or 0,
-- 估算行宽 × 实测比例：TipRender.Measure 优先用它定底板宽度，
-- 这样"估算偏小"不会再让底板比自己的文字窄。
            realPx = __MCF_SCOPE.TextPx(text, __MCF_SCOPE.StylePx(style)) * scale,
        }
    end
    local function push(text, colour, style, gap)
        if text == nil or text == "" then return end
        style = style or s.tooltipStyle
        local size = __MCF_SCOPE.StylePx(style)
        local wrapped = { text }
        if __MCF_SCOPE.TextPx(text, size) > maxPx then
            local pieces = __MCF_SCOPE.WrapText(text, style, maxPx)
            if type(pieces) == "table" and #pieces > 0 then wrapped = pieces end
        end
        for i = 1, #wrapped do
            if #lines >= maxLines then
-- 行数预算用尽：给最后一条可见行补 "…"，明确"后面还有内容"，
-- 而不是静默丢掉半句。
                local last = lines[#lines]
                if type(last) == "table" and type(last.text) == "string"
                    and not string.find(last.text, "…", 1, true) then
                    last.text = last.text .. "…"
                end
                return
            end
            local piece = clampPx(wrapped[i], size)
            if piece ~= "" then
                pushOne(piece, colour, style, i == 1 and gap or 0)
            end
        end
    end
-- 1) 标题：中文名（白色）。给了 label 就用它，否则问物品系统。
    local title = entry.label
    if type(title) ~= "string" or title == "" then
        title = __MCF_SCOPE.ItemLabel(item)
    end
    push(title, C("tooltipTitleColour"), s.tooltipTitleStyle)
-- 2) 数量 / 堆叠上限（只有给了 count 才显示：JEI 是"物品图鉴"，没有槽位数量）
-- ★ 物品 id 那行灰字删掉了（用户反馈"名字下面怎么多了一行"）：原始 id 只有
-- 对配置时才用得上，平时看着就是一行多余的灰字。要对配置看 lang / items 配置。
    local count = math.floor(tonumber(entry.count) or 0)
    if count > 0 and type(__MCF_SCOPE.P.MaxStackOf) == "function" then
        local okStack, maxStack = MCF_Invoke(__MCF_SCOPE.P.MaxStackOf, item)
        maxStack = (okStack and tonumber(maxStack)) or 1
        if maxStack > 1 then
            push(LF("数量 %d / %d", "Count %d / %d", count, maxStack),
                C("tooltipSubColour"), s.tooltipStyle)
        elseif count > 1 then
            push(LF("数量 %d", "Count %d", count),
                C("tooltipSubColour"), s.tooltipStyle)
        end
    end
-- 4) 属性行：工具 / 护具各给一行关键词
-- 工具：工具 · 斧 · 等级 3（tier 和 _MCF 的 TierSpeed 下标同一套）
-- 护具：护具 · 头盔 · 防御 3
    local P = __MCF_SCOPE.P
    if type(P.ToolOf) == "function" then
        local okTool, tool, tier = MCF_Invoke(P.ToolOf, item)
        if okTool and tool ~= nil then
            local toolName = LP(
                ({ pickaxe = "镐", axe = "斧", shovel = "锹", shears = "剪刀" })[tool] or tostring(tool),
                ({ pickaxe = "Pickaxe", axe = "Axe", shovel = "Shovel", shears = "Shears" })[tool] or tostring(tool))
            push(LF("工具 · %s · 等级 %d", "Tool · %s · Tier %d", toolName, tonumber(tier) or 0),
                C("tooltipAttrColour"), s.tooltipStyle, 1)
        end
    end
    if type(P.ArmorOf) == "function" then
        local okArmor, armor = MCF_Invoke(P.ArmorOf, item)
        if okArmor and type(armor) == "table" then
            local slotName = tostring(armor.armor)
            if type(P.ArmorSlotLabel) == "function" then
                local okSlot, label = MCF_Invoke(P.ArmorSlotLabel, armor.armor)
                if okSlot and type(label) == "string" and label ~= "" then slotName = label end
            end
            push(LF("护具 · %s · 防御 %d", "Armor · %s · Defense %d",
                    slotName, tonumber(armor.defense) or 0),
                C("tooltipAttrColour"), s.tooltipStyle, 1)
        end
    end
-- 4.4a) 耐久行（原版数值）：只要物品有耐久定义就显示 —— 实例的 entry.dur
-- 只在扣过耐久后才落到槽位上，没写的（新合成 / 刚买到 / 惰性初始化没跑到）
-- 一律按满耐久显示，不能因为 dur 还没落盘就把整行吞掉。
-- JEI 图鉴没有实例，同样按满耐久显示上限值（与图鉴习惯一致）。
    local maxDur = nil
    if type(P.MaxDurOf) == "function" then maxDur = P.MaxDurOf(item) end
-- 起床战争局禁用耐久系统：整行不显示（床战里工具护甲当无限耐久用）
    local durOff = false
    if type(P.DurabilityDisabled) == "function" then durOff = P.DurabilityDisabled() == true end
    if (maxDur or 0) > 0 and not durOff then
        local curDur = tonumber(entry.dur) or maxDur
        if curDur < 0 then curDur = 0 end
        if curDur > maxDur then curDur = maxDur end
        push(LF("耐久 %d / %d", "Durability %d / %d", math.floor(curDur), maxDur),
            C("tooltipAttrColour"), s.tooltipStyle, 1)
    end
-- 4.4a-2) 附魔行：entry.ench（数字等级表）-> "锋利 III"。
-- 附魔书（ench_book_*）词条 inherent 于物品 id：带 _<n> 后缀按后缀，满级裸 id 按词条上限。
-- ★ 以前满级书走默认 1 级，UI 上"海之眷顾"满级书会显示成 Ⅰ 级。
-- ★ 颜色按词条本身语义上色（火焰附加 = 橙、精准采集 = 淡青…），等级越高颜色越深：
--   基色表与加深算法都在 sid.lua 的 MCF_ENCH.COLOURS / ColourOf（全家族共用一份），
--   这里只消费。以前整段用同一个淡蓝（tooltipAttrColour），一排附魔看着完全一样。
    do
        local ench = type(entry) == "table" and entry.ench or nil
-- 容器 / 背包条目里的词条是包串，先解成等级表再走下面的渲染
        if type(ench) == "string" and type(MCF_ENCH) == "table"
            and type(MCF_ENCH.Unpack) == "function" then
            ench = MCF_ENCH.Unpack(ench)
        end
        local itemStr = tostring(item or "")
        if ench == nil and string.find(itemStr, "^ench_book_", 1) ~= nil
            and type(MCF_ENCH) == "table" and MCF_ENCH.Has ~= nil then
-- 等级版附魔书 id 是 ench_book_<词条>_<等级>（见 _MCF_enchant 的 02_register）：
-- 先试带等级段的形态，再退回满级版的 ench_book_<词条>。
            local enchId = nil
            local lv = 1
            local body = string.sub(itemStr, #("ench_book_") + 1)
            local base, digits = string.match(body, "^(.+)_(%d+)$")
            if base ~= nil and MCF_ENCH.Has(base) then
                enchId = base
                lv = math.floor(tonumber(digits) or 1)
            elseif MCF_ENCH.Has(body) then
                enchId = body
-- 满级版 id 不带等级后缀，等级取词条上限（默认 1 会把满级书显示成 Ⅰ 级）
                if type(MCF_ENCH.MaxLevel) == "function" then
                    lv = math.floor(tonumber(MCF_ENCH.MaxLevel(body)) or 1)
                end
            end
            if enchId ~= nil then
                local instLv = (type(entry) == "table") and MCF_ENCH.Get(entry, enchId) or nil
                if instLv ~= nil then lv = math.max(lv, math.floor(tonumber(instLv) or 1)) end
                ench = { [enchId] = lv }
            end
        end
        if type(ench) == "table" and type(MCF_ENCH) == "table"
            and type(MCF_ENCH.List) == "function" and type(MCF_ENCH.Line) == "function" then
            local enchLines = MCF_ENCH.List(ench)
            local colourOf = (type(MCF_ENCH.ColourOf) == "function") and MCF_ENCH.ColourOf or nil
            for i = 1, (enchLines ~= nil and #enchLines or 0) do
                local text = MCF_ENCH.Line(enchLines[i].id, enchLines[i].level)
                if text ~= nil then
-- 锋利补一行实际增伤，玩家不用去猜等级换算
                    if enchLines[i].id == "sharpness" then
                        local bonus = math.floor(0.5 * (tonumber(enchLines[i].level) or 0) + 0.5)
                        if bonus > 0 then
                            text = text .. LF("（攻击伤害 +%d）", " (+%d damage)", bonus)
                        end
                    end
                    local col = nil
                    if colourOf ~= nil then
                        local okCol, value = MCF_Invoke(colourOf,
                            enchLines[i].id, enchLines[i].level)
                        if okCol and type(value) == "table" then col = value end
                    end
                    push(text, col or C("tooltipAttrColour"), s.tooltipStyle, 1)
                end
            end
        end
    end
-- 4.4b) 药水：效果名按药水自身的颜色渲染。
-- 颜色取原版 CustomPotionColor（见 modules/potions/09_colour.lua），
-- 这样"这瓶蓝色的是什么效果"不用再去记色表 —— 文字颜色就是药水颜色。
    do
        local potions = MCFModules ~= nil and MCFModules.potions or nil
        local PT = (type(potions) == "table") and potions.Potions or nil
        if type(PT) == "table" and type(PT.ColourOfItem) == "function"
            and PT.IsPotion(item) then
            local base = PT.BaseOf(item)
            local col = PT.ColourOfItem(item)
            local label = nil
            -- 短 id -> 显示名（复用物品表的中文名，去掉"药水"后缀）
            if type(__MCF_SCOPE.P.LabelOf) == "function" then
                local okL, full = MCF_Invoke(__MCF_SCOPE.P.LabelOf, item)
                if okL and type(full) == "string" and full ~= "" then
                    -- "迅捷药水" -> "迅捷"；"迅捷喷溅药水" -> "迅捷"
                    -- "神龟药水 II" 这类带罗马数字的统一折成"神龟药水 II"
                    label = full
                    label = label:gsub("喷溅药水$", "")
                    label = label:gsub("药水(%s*I+)$", " %1")
                    if not label:match("I+$") then
                        label = label:gsub("药水$", "")
                    else
                        label = label:gsub("药水%s*", "药水 ")
                    end
                end
            end
            if type(label) == "string" and label ~= "" and type(col) == "table" then
                local kind = PT.KindOf(item)
                local kindTag = ""
                if kind == "splash" then
                    kindTag = LP(" · 喷溅", " · Splash")
                end
                push(label .. kindTag, col, s.tooltipStyle, 1)
            end
        end
    end
-- 4.4) 弩：已装填状态行（绿字）
-- 用户需求："已装填的弩应显示'已装填'状态行"。光看简介看不出手里这把上没上膛，
-- 得靠手持贴图 / 背包图标才知道 —— 提示框里直接给一行文字更省事。
-- 读的是**装填标记本身**（按背包槽记录，见 vitals/07_ranged.lua 的
-- CrossbowIsLoaded），所以和图标、和"发射不扣箭"是同一个事实来源。
-- slot 由调用方传（opts.slot）：JEI 是图鉴、没有槽位，就不显示这一行。
-- ★ "crossbow_loaded" 物品本身就是已装填状态（装填状态写在物品上），
--   所以空弦弩走 CrossbowIsLoaded 查共同记录、已装填弩直接命中。
    if item == "crossbow" or item == "crossbow_loaded" then
        local slot = tonumber(opts.slot) or tonumber(entry.slot)
        local actor = (type(__MCF_SCOPE.CurrentActor) == "function")
            and __MCF_SCOPE.CurrentActor() or nil
        local pid = nil
        if type(actor) == "table" then pid = tonumber(actor.playerId or actor.id) end
        local V = (type(__MCF_SCOPE.P) == "table") and __MCF_SCOPE.P.Vitals or nil
        if pid ~= nil and slot ~= nil and type(V) == "table"
            and type(V.CrossbowIsLoaded) == "function" then
            local okL, loaded = MCF_Invoke(V.CrossbowIsLoaded, pid, slot)
            if okL and loaded == true then
                push(LP("已装填 · 按右键发射（不消耗箭矢）",
                        "Loaded · right-click to fire (no arrow spent)"),
                    C("tooltipWornColour"), s.tooltipStyle, 1)
            end
        end
    end
-- 4.5) 起床战争：这件东西在村民商店的价钱（需求：床战里物品信息显示"经验购买"一行绿字）
-- 只在床战局显示；价目表就是 config/bedwars_shop.lua 的 SKUs（同一份数据，
-- 改了商店价格这里自动跟着变）。背包 / JEI 悬停框共用这一份 TooltipLines。
-- 绿色直接复用现成的 tooltipWornColour（130,220,150），不新增配置键。
    if type(Grid) == "table" and type(Grid.BedWarsShopConfig) == "table" then
        local inBedWars = false
        if type(Grid.Mode) == "table" and type(Grid.Mode.Current) == "function" then
            local okMode, mode = MCF_Invoke(Grid.Mode.Current)
            inBedWars = okMode and tostring(mode) == "bedwars"
        end
        local skus = inBedWars and Grid.BedWarsShopConfig.SKUs or nil
        if type(skus) == "table" then
            for i = 1, #skus do
                local sku = skus[i]
                if type(sku) == "table" and type(sku.grant) == "table"
                    and sku.grant.item == item then
                    push(LF("经验购买 %d 级", "Buy with %d Lv",
                            math.floor(tonumber(sku.price) or 0)),
                        C("tooltipWornColour"), s.tooltipStyle, 1)
                    break
                end
            end
        end
    end
-- 4.6) 调用方追加行（容器面板经 mcf_api_TooltipRows 传"等级不足"红字进来）。
-- 放在这里 = 紧跟在"经验购买"行之后，与背包里看到的行序完全一致；
-- 内容仍由本函数统一排版 / 折行 / 配色，调用方不能自己拼文本。
    if type(opts.extraAfterPrice) == "table" then
        for i = 1, #opts.extraAfterPrice do
            local extra = opts.extraAfterPrice[i]
            if type(extra) == "table" and type(extra.text) == "string" then
                push(extra.text, __MCF_SCOPE.ColourValue(extra.colour, nil),
                    s.tooltipStyle, tonumber(extra.gap) or 0)
            end
        end
    end
-- 5) 简介（配置里的 "\n" 保留成段落，超宽再按像素折行）
    local desc = entry.desc
    if type(desc) ~= "string" or desc == "" then
        desc = __MCF_SCOPE.DescriptionOf(item)
    end
    -- 方块介绍：新注册方块的介绍 key 写在 Blocks 定义里，
    -- 物品配置表没有简介时回退到这里（需求：为注册方块补充介绍 + 三语）。
    if (type(desc) ~= "string" or desc == "")
        and type(Blocks) == "table" and type(Blocks.Find) == "function" then
        local okDef, blockDef = MCF_Invoke(Blocks.Find, item)
        if okDef and type(blockDef) == "table" and type(blockDef.description_key) == "string"
            and type(MCF_Language) == "table" and type(MCF_Language.GetOr) == "function" then
            local text = MCF_Language.GetOr(blockDef.description_key, nil)
            if type(text) == "string" and text ~= "" then desc = text end
        end
    end
    if type(desc) == "string" and desc ~= "" then
        local wrapped = __MCF_SCOPE.WrapText(desc, s.tooltipStyle, maxPx)
        for i = 1, #wrapped do
            push(wrapped[i], C("tooltipTextColour"), s.tooltipStyle,
                i == 1 and lineGap or 0)
        end
    end
-- 6) 已穿戴标记（绿色）
    if entry.worn == true then
        push(LP("已穿戴 · 左键脱下", "Worn · left-click to unequip"),
            C("tooltipWornColour"), s.tooltipStyle, lineGap)
    end
-- 7) 底部操作提示（暗灰）。JEI 不是可操作的槽位，传 entry.showHint=false 即可关掉；
-- 调用方也可用 entry.hintText 直接覆盖文案（JEI 作弊模式用它写自己的操作提示）。
    if type(entry.hintText) == "string" and entry.hintText ~= "" then
        push(entry.hintText, C("tooltipHintColour"), s.tooltipStyle, lineGap)
    elseif entry.showHint ~= false and type(s.tooltipHint) == "string" and s.tooltipHint ~= "" then
        local hint = s.tooltipHint
        if hint == "左键拿起 / 右键拖动逐个放（Shift 平分）" then
            hint = LP("左键拿起 / 右键拖动逐个放（Shift 平分）",
                "Left-click: pick up / Right-drag: one per slot (Shift: split evenly)")
        elseif hint == "左键拿起 / 右键拿一半" then
            hint = LP("左键拿起 / 右键拿一半", "Left-click: pick up / Right-click: half")
        end
        push(hint, C("tooltipHintColour"), s.tooltipStyle, lineGap)
    end
    return lines
end
-- 内容签名：物品 / 数量 / 是否穿戴 / 行文本 / 行颜色。变了才重建控件。
function __MCF_SCOPE.TooltipSignature(lines)
    local parts = {}
    for i = 1, #lines do
        local ln = lines[i]
        local col = type(ln.colour) == "table" and table.concat(ln.colour, ",") or tostring(ln.colour)
        parts[#parts + 1] = (ln.text or "") .. "|" .. col .. "|" .. tostring(ln.style) .. "|" .. tostring(ln.gap)
    end
    return table.concat(parts, "\n")
end
function __MCF_SCOPE.DeleteTipLines()
    __MCF_SCOPE.TipRender.Delete(__MCF_SCOPE.TipSpec(nil))
    __MCF_SCOPE.UI.tipLineCount = 0
end
function __MCF_SCOPE.HideTooltip()
    local hasAny = __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.TIP) or __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.TIP_TEXT)
        or __MCF_SCOPE.ExistsControl(__MCF_SCOPE.TIP, __MCF_SCOPE.TIP_BD .. 1)
        or (tonumber(__MCF_SCOPE.UI.tipLineCount) or 0) > 0
    if not hasAny then
        __MCF_SCOPE.UI.tipText = nil
        __MCF_SCOPE.UI.tipKey = nil
        __MCF_SCOPE.UI.tipCheap = nil
        __MCF_SCOPE.UI.tipAnchor = nil
        return
    end
-- 整块清理走封装：先按 (底板, 子控件) 删，再删底板，最后按根节点兜一遍。
-- 只删底板会把文字留成孤儿，下一次 Add* 因同名失败 —— 那就是"框动了字不动"。
    __MCF_SCOPE.TipRender.Delete(__MCF_SCOPE.TipSpec(nil))
    __MCF_SCOPE.DeleteOne(__MCF_SCOPE.TIP, __MCF_SCOPE.TIP_TEXT)
    __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.TIP_TEXT)
    __MCF_SCOPE.DeleteOne(__MCF_SCOPE.TIP, "MCFP_INV_TIP_BG")
    __MCF_SCOPE.DeleteOne("", "MCFP_INV_TIP_BG")
    __MCF_SCOPE.UI.tipText = nil
    __MCF_SCOPE.UI.tipKey = nil
    __MCF_SCOPE.UI.tipCheap = nil
    __MCF_SCOPE.UI.tipAnchor = nil
    __MCF_SCOPE.UI.tipW = 0
    __MCF_SCOPE.UI.tipH = 0
end
__MCF_SCOPE.UI.HideTooltip = __MCF_SCOPE.HideTooltip
-- 从槽号推出"这一格该往哪边展开"的提示表。
-- 列判定用配置里的 columns（默认 9）：第 5 列起往左展开。
-- 同时给出格子右缘的屏幕 x，让 PlaceTipRect 还能做一次真实的空间检查
-- （框特别宽时，第 4 列也可能放不下）。
-- 护具槽（"armorN"）是竖排，永远第一列，不翻转。
function __MCF_SCOPE.TipHintForSlot(slot)
    local s = __MCF_SCOPE.UI.settings
    local hint = { forceRight = false }
    if type(slot) ~= "number" then return hint end
    local cols = math.max(1, math.floor(tonumber(s.columns) or 9))
    local mainCount = math.floor(tonumber(s.mainCount) or (cols * (tonumber(s.rows) or 3)))
    local col
    if slot <= mainCount then
        col = ((slot - 1) % cols) + 1
    else
        -- 快捷栏单行：列号就是它在这一行里的位置
        col = ((slot - mainCount - 1) % cols) + 1
    end
    hint.forceRight = __MCF_SCOPE.TipCellRightAligned(col, cols)
    if type(__MCF_SCOPE.SlotRect) == "function" then
        local ok, x, _, w = MCF_Invoke(__MCF_SCOPE.SlotRect, slot)
        if ok and type(x) == "number" and type(w) == "number" then
            hint.cellRight = x + w
        end
    end
    return hint
end
-- 提示框数据表：背包这一侧唯一需要准备的东西。
-- 返回的表直接喂给 TipRender.Build / Delete —— 建框、描边、逐行文字、锚点、
-- 贴边翻转全在封装里，这里不再有第二份实现。
-- rows 为空 / spec 为 nil 时只用于"删除"（root / prefix / maxLines 仍生效）。
function __MCF_SCOPE.TipSpec(lines, mx, my, hint)
    local s = __MCF_SCOPE.UI.settings
    local spec = {
        root = __MCF_SCOPE.TIP,
        -- 子控件前缀必须写成「底板名 + 下划线」，**不能**直接用 TIP_LINE。
        -- TIP_LINE 自己已经以 "LINE_" 结尾（= "MCFP_INV_TIP_LINE_"），再拼上报文
        -- 用的后缀 "LINE_" 就成了 "MCFP_INV_TIP_LINE_LINE_1"：一方面和外部按
        -- TIP_LINE .. "1" 做的存在性判断对不上（那一步永远为假，每帧都白重建一次），
        prefix = __MCF_SCOPE.TIP .. "_",
        maxLines = __MCF_SCOPE.TIP_MAX_LINES,
        bgColour = __MCF_SCOPE.TooltipColour("tooltipBgColour", s.tooltipBgColour),
        borderColour = __MCF_SCOPE.TooltipColour("tooltipBorderColour", s.tooltipBorderColour),
        padX = s.tooltipPaddingX,
        padY = s.tooltipPaddingY,
        lineHeight = s.tooltipLineHeight,
        minWidth = s.tooltipMinWidth,
        maxWidth = s.tooltipWidth,
        z = s.tooltipZ,
        offsetX = s.tooltipOffsetX,
        offsetY = s.tooltipOffsetY,
        mx = mx,
        my = my,
        hint = hint,
        rows = lines or {},
    }
    return spec
end
-- 逐行建文字控件 —— 已并入 TipRender，这里只保留名字给旧调用方（不再单独建框）。
local function TipEmitLines(lines, padX, padY, lineHeight)
    __MCF_SCOPE.UI.tipLineCount = #lines
    return 0
end
function __MCF_SCOPE.UI.UpdateTooltip(slot, mx, my)
    local s = __MCF_SCOPE.UI.settings
    local actor = __MCF_SCOPE.CurrentActor()
    local entry = slot and __MCF_SCOPE.EntryForKey(actor, slot) or nil
    if not s.showTooltips or entry == nil or (tonumber(entry.count) or 0) <= 0 then
        __MCF_SCOPE.HideTooltip()
        return
    end
-- 按"格子列"决定往哪边展开：9 列背包里第 5~9 列一律贴到鼠标**左边**展开，
-- 第 1~4 列贴右边。用格子而不是鼠标 x —— 同一个格子里鼠标乱动不会来回翻。
    local hint = __MCF_SCOPE.TipHintForSlot(slot)
-- 廉价 key：提示内容只取决于 item / count / worn（其余是静态配置，改配置要重开）。
-- 展开方向也进 key：换了列（方向变了）就重走一遍完整计算。
-- ★ 弩的"已装填"也进 key：站桩悬停时装填完成 / 发射，内容会多一行 / 少一行，
--   不进 key 就会被上面的快路径挡掉，提示框一直停在旧内容（这次的需求就是
--   让这一行真的能出来）。
    local loadedFlag = false
    if (entry.item == "crossbow" or entry.item == "crossbow_loaded")
        and type(slot) == "number" then
        local V = (type(__MCF_SCOPE.P) == "table") and __MCF_SCOPE.P.Vitals or nil
        local pid = (type(actor) == "table") and tonumber(actor.playerId or actor.id) or nil
        if pid ~= nil and type(V) == "table" and type(V.CrossbowIsLoaded) == "function" then
            local okL, l = MCF_Invoke(V.CrossbowIsLoaded, pid, slot)
            loadedFlag = okL and l == true
        end
    end
    local enchKey = type(entry) == "table" and entry.ench or nil
    if type(enchKey) == "table" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Pack) == "function" then
        enchKey = MCF_ENCH.Pack(enchKey)
    end
    local cheap = tostring(entry.item) .. "#" .. tostring(math.floor(tonumber(entry.count) or 0))
        .. "#" .. tostring(entry.worn == true)
        .. "#" .. tostring(hint.forceRight == true)
        .. "#" .. tostring(loadedFlag)
        .. "#" .. tostring(entry.dur or "")
        .. "#" .. tostring(enchKey or "")
    if cheap == __MCF_SCOPE.UI.tipCheap and __MCF_SCOPE.UI.tipKey ~= nil
        and __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.TIP)
        and (tonumber(__MCF_SCOPE.UI.tipLineCount) or 0) > 0
        and __MCF_SCOPE.ExistsControl(__MCF_SCOPE.TIP, __MCF_SCOPE.TIP_LINE .. "1") then
-- 内容和方向都没变：只挪位置（每帧一次，不重建）。
        local ok = __MCF_SCOPE.PlaceTipWhenAnchored(__MCF_SCOPE.UI.tipW, __MCF_SCOPE.UI.tipH,
            mx, my, __MCF_SCOPE.UI.tipAnchor, hint)
        if ok then return end
    end
    __MCF_SCOPE.UI.tipCheap = cheap
-- 槽号要传进去：弩的"已装填"状态行按槽判断（JEI 没有槽，自然就没有这一行）。
    local lines = __MCF_SCOPE.TooltipLines(entry, { slot = slot })
    if #lines == 0 then
-- 内容为空 = 这个 item 连标题都拼不出来，属于配置错误。只报一次，免得每帧刷屏。
        local bad = tostring(entry.item)
        if __MCF_SCOPE.UI.tipEmptyFor ~= bad then
            __MCF_SCOPE.UI.tipEmptyFor = bad
            if type(__MCF_SCOPE.SubLogFile) == "function" then
-- 正文保持英文：日志窄接口拒绝非 ANSI 字符（见 scripts/log.lua 的说明）
                __MCF_SCOPE.SubLogFile("tip: empty content, hover hidden: " .. bad)
            end
        end
        __MCF_SCOPE.HideTooltip()
        return
    end
    __MCF_SCOPE.UI.tipEmptyFor = nil
    local key = __MCF_SCOPE.TooltipSignature(lines)
    local spec = __MCF_SCOPE.TipSpec(lines, mx, my, hint)
-- 尺寸 / 坐标全由封装算：内容变了、控件丢了就走这一条重建。
    local panelW, panelH, anchor, _, x, y = __MCF_SCOPE.TipRender.Measure(spec)
    local needRebuild = __MCF_SCOPE.UI.tipKey ~= key
        or __MCF_SCOPE.UI.tipAnchor ~= anchor
        or not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.TIP)
    if needRebuild then
        local bw, bh, banchor, _, bx, by = __MCF_SCOPE.TipRender.Build(spec)
        if bw == nil then return end
        panelW, panelH, anchor, x, y = bw, bh, banchor, bx, by
        __MCF_SCOPE.UI.tipKey = key
        __MCF_SCOPE.UI.tipAnchor = anchor
        __MCF_SCOPE.UI.tipW = panelW
        __MCF_SCOPE.UI.tipH = panelH
-- 行数必须记下来：廉价的"内容没变"快路径、以及 HideTooltip 的"还有没有东西要删"
-- 都靠它判断。以前只有旧的 TipEmitLines 会写这个字段，重构后没人赋值，
-- 结果快路径永远进不去 —— 每帧整块重建。
        __MCF_SCOPE.UI.tipLineCount = #lines
    else
-- 内容没变：只沿用上一帧的尺寸，不做任何 SetControlSize / 染色，
-- 避免每帧触发引擎的布局重算（SetControlText 也有同样的问题）。
        panelW = __MCF_SCOPE.UI.tipW or panelW
        panelH = __MCF_SCOPE.UI.tipH or panelH
    end
-- 定位：每帧只挪底板（文字是底板的子控件，必然跟着走）。
-- 刚 Build 过时坐标已经写对，下面的 Move 只是把同一处再写一遍，开销可忽略。
    if not __MCF_SCOPE.PlaceTipWhenAnchored(panelW, panelH, mx, my,
        __MCF_SCOPE.UI.tipAnchor, hint) then
        __MCF_SCOPE.TipRender.Move(spec, x, y)
    end
end
function __MCF_SCOPE.HideHover()
    if not __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.HOVER) then
        __MCF_SCOPE.UI.hoverSlot = nil
        return
    end
    __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.HOVER)
    __MCF_SCOPE.UI.hoverSlot = nil
end
__MCF_SCOPE.UI.HideHover = __MCF_SCOPE.HideHover
-- 悬停高亮：统一按矩形画，背包格 / 合成格 / 结果槽都能用。
-- key 只用来判断"是不是换了目标"，可以是槽号（1..36）或 "craft1" 这种字符串。
