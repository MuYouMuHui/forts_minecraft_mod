local __MCF_SCOPE = MCFModules.mode_bedwars -- 本机模块上下文
local BW = Grid.BedWars -- 模块表
-- 前置分片声明的共用依赖
local Cfg = __MCF_SCOPE.Cfg
local LogBoth = __MCF_SCOPE.LogBoth
local Source = __MCF_SCOPE.Source
local GridGrid = __MCF_SCOPE.GridGrid
-- HUD 提示（DynamicUI，3 秒后自动消失；目标模组缺失时静默）
local TOAST_ID = "MCF_BW_TOAST"
-- 已经拿到最终文案时用这个（不再查语言表）；key 有值才查表。
function BW.ToastText(text)
    if type(MCF_DynamicUI_Show) ~= "function" then return false end
    if type(text) ~= "string" or text == "" then return false end
-- 提示颜色可配置（config/mode.lua 的 BedWars.ToastColor），默认白色。
-- 任何一位取不到就退回 255（白色），配置写坏了也不会弹不出提示。
    local r, g, b, a = 255, 255, 255, 255
    local cfg = Cfg()
    local c = cfg.ToastColor
    if type(c) == "table" then
        r = tonumber(c[1]) or r
        g = tonumber(c[2]) or g
        b = tonumber(c[3]) or b
        a = tonumber(c[4]) or a
    end
    local colour = nil
    if type(Colour) == "function" then
        local okCol, value = MCF_Invoke(Colour, r, g, b, a)
        if okCol then colour = value end
    end
    local ok = MCF_Invoke(MCF_DynamicUI_Show, "HUD", TOAST_ID, text, 3, colour)
    return ok == true
end
function BW.Toast(key, fallback)
-- 中文环境由 MCF_DuiToast 取 lang/dui.lua 的宽字符词条；其它语言用英文兜底
    if type(MCF_DuiToast) == "function" then
        return MCF_DuiToast(key, TOAST_ID, fallback, 3, nil) == true
    end
    local text = fallback
    if type(MCF_DuiLang) == "function" then
        text = MCF_DuiLang(key, fallback)
    elseif type(MCF_Language) == "table" and type(MCF_Language.GetOr) == "function" then
        local got = MCF_Language.GetOr(key, nil)
        if type(got) == "string" and got ~= "" then text = got end
    end
    return BW.ToastText(text)
end
-- 拒绝原因 -> 语言 key / 中文兜底 / 英文兜底
local BREAK_DENY_TEXT = {
    own_bed = { key = "mcf_bw_no_break_own_bed", zh = "不能破坏自家的床",
                en = "You cannot break your own bed" },
    bedwars_no_break_bed = { key = "mcf_bw_no_break_bed", zh = "起床战争里不能破坏床",
                en = "Beds cannot be broken in Bed Wars" },
    bedwars_no_break_grass = { key = "mcf_bw_no_break_grass", zh = "起床战争里不能破坏草方块",
                en = "Grass blocks cannot be broken in Bed Wars" },
    bedwars_no_break_soil = { key = "mcf_bw_no_break_soil", zh = "起床战争里不能破坏泥土",
                en = "Dirt cannot be broken in Bed Wars" },
-- 需求：石头方块（含矿石 / 深板岩 / 黑曜石）玩家和 TNT 都拆不动
    bedwars_no_break_stone = { key = "mcf_bw_no_break_stone", zh = "起床战争里不能破坏石头方块",
                en = "Stone blocks cannot be broken in Bed Wars" },
-- BreakEnabled = false 时的旧理由（只有羊毛与床围可拆，其余都是地图骨架）
    bedwars_protected = { key = "mcf_bw_no_break_protected", zh = "这个方块不允许破坏",
                en = "This block cannot be broken" },
}
-- 挖不动时的屏幕提示：同一原因 50 帧（2 秒）内只弹一次，避免按住左键刷屏。
-- 纯本机表现（DynamicUI），不写任何共同状态。
local breakDenyAt = {}
function BW.NotifyBreakDenied(reason)
    if type(reason) ~= "string" then return false end
    local entry = BREAK_DENY_TEXT[reason]
    if entry == nil then return false end
    local frame = 0
    if type(Grid) == "table" and type(Grid.Utils) == "table" then
        frame = tonumber(Grid.Utils.frame) or 0
    end
    local at = breakDenyAt[reason]
    if at ~= nil and frame - at < 50 then return false end
    breakDenyAt[reason] = frame
-- 中文走宽字符表（每个拒绝原因一个词条），英文环境用 entry.en
    if type(MCF_DuiToast) == "function" then
        return MCF_DuiToast(entry.key, TOAST_ID, entry.en, 3, nil) == true
    end
    local text = entry.en
    if type(MCF_Lang) == "function" then
        local okText, got = MCF_Invoke(MCF_Lang, entry.key, entry.zh, entry.en)
        if okText and type(got) == "string" and got ~= "" then text = got end
    end
    return BW.ToastText(text)
end
-- 拆床：禁复活 / 字幕 / 判负
-- 需求：床被破坏后 ①不掉落 ②屏幕居中字幕 ③该队玩家死亡不复活并观战
-- ④对方队伍全部玩家死亡后结算（主动退出的人自动不算在检查条件里）
-- 共同状态：data.mcfBWBedsDown[team] = true —— 由 blocks/bed.lua 的
-- OnCellRemoved 在所有端各自调过来（拆床走共同方块事件，各端看到的一致）。
local SUBTITLE_NAME = "MCF_BW_BED_SUBTITLE"
local SUBTITLE_STYLE = "Title"
-- 长字幕用的次级样式：Title 是 35pt，俄语那种长句子会横跨整个屏幕。
-- 自动档：估算宽度超过"屏幕宽 × BedDownSubtitleMaxRatio"（默认 0.78）就换小一号；
-- 也能在 config/mode.lua 里把 BedDownSubtitleStyle 写死成 Title / Heading / Normal。
local SUBTITLE_STYLE_SMALL = "Heading"   -- Heading = 21pt：比 Title 小一档，仍然醒目
local SUBTITLE_MAX_RATIO = 0.78
local SUBTITLE_FRAMES = 175   -- 默认 7 秒（25 帧/秒）；可在 config/mode.lua 的 BedWars 里改
local SUBTITLE_FADE = 45      -- 默认末尾 45 帧淡出（≈1.8 秒）：SetControlAlpha 逐帧降到 0
local SUBTITLE_Y_RATIO = 0.30
-- 字幕再整体上抬 100 像素（比例定位偏低）。
-- 比例定位在换分辨率时会漂，所以这里用**绝对像素**再顶一次，而不是改比例：
-- 任何屏幕高度下都是"比原来高 100 像素"。
local SUBTITLE_Y_LIFT = 100
-- 读配置覆盖（都放在 config/mode.lua 的 Mode.config.BedWars 里，改完不用动代码）
local function SubtitleTuning()
    local cfg = Cfg()
    local ratio = tonumber(cfg.BedDownSubtitleYRatio) or SUBTITLE_Y_RATIO
    if ratio < 0.05 then ratio = 0.05 end
    if ratio > 0.95 then ratio = 0.95 end
    local sec = tonumber(cfg.BedDownSubtitleSeconds) or (SUBTITLE_FRAMES / 25)
    if sec < 1 then sec = 1 end
    if sec > 30 then sec = 30 end
    local frames = math.floor(sec * 25 + 0.5)
    local fade = tonumber(cfg.BedDownSubtitleFadeSeconds)
    if fade == nil then
        fade = SUBTITLE_FADE / 25
    end
    if fade < 0 then fade = 0 end
    local fadeFrames = math.floor(fade * 25 + 0.5)
    if fadeFrames > frames then fadeFrames = frames end
    -- 上抬像素：config 可覆盖（0 = 只按比例定位，退回旧行为）
    local lift = tonumber(cfg.BedDownSubtitleLiftPixels)
    if lift == nil then lift = SUBTITLE_Y_LIFT end
    if lift < 0 then lift = 0 end
    if lift > 2000 then lift = 2000 end
    return ratio, frames, fadeFrames, lift
end
BW.subtitleUntil = 0
BW.subtitleLeft = 0
BW.subtitleAlpha = 1
BW.subtitleFade = SUBTITLE_FADE
-- 切到屏幕坐标系做 UI，再切回原来的坐标系（否则控件会长在世界坐标系里）
local function WithScreenFrame(fn)
    if type(fn) ~= "function" then return false end
    local prev = 0
    if type(GetControlFrame) == "function" and type(SetControlFrame) == "function" then
        local okOld, old = MCF_Invoke(GetControlFrame)
        prev = (okOld and tonumber(old)) or 0
        MCF_Invoke(SetControlFrame, 0)   -- FRAME_SCREEN
    end
    local ok, a, b = MCF_Invoke(fn)
    if type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, prev)
    end
    if ok then return a, b end
    return false
end
-- 屏幕字幕：HUD 文字控件，水平居中 + 竖直 = 屏幕高度 × BedDownSubtitleYRatio
-- 再整体上抬 BedDownSubtitleLiftPixels 像素（默认 100，比例定位偏低）
-- 实机压在快捷栏 / 状态条上（太低），这里改成显式像素定位。
-- ★ 屏幕像素尺寸取自 load.lua 的 MCF_ScreenSize()（布局脚本探针实测）。
-- ★ 引擎没有"文本水平对齐"接口：量出真实控件宽度再算 X 布局脚本
-- （和 bedwars/experience.lua 的等级数字同一套做法）。
local function ScreenSize()
    if type(MCF_ScreenSize) == "function" then
        local okS, w, h = MCF_Invoke(MCF_ScreenSize)
        w = okS and tonumber(w) or nil
        h = okS and tonumber(h) or nil
        if w ~= nil and h ~= nil and w > 0 and h > 0 then return w, h end
    end
    return 1600, 900
end
-- 按实测宽度把字幕摆到屏幕正中；宽度变了才重下布局脚本
-- 文本宽度估算：Lua 的 #text 数的是字节（中文一个字 3 字节），
-- 必须自己数"字"：前导字节（非 10xxxxxx）才算一个字符。
-- Title 样式字号 35 → 汉字约 34px、ASCII 约 17px。
local function EstimateTextWidth(s)
    if type(s) ~= "string" or s == "" then return 0 end
    local w = 0
    for i = 1, #s do
        local b = string.byte(s, i)
        if b ~= nil and b < 0x80 then
            w = w + 17
        elseif b ~= nil and b >= 0xC0 then
            w = w + 34
        end
    end
    return w
end
-- 自动换小样式的阈值（屏幕宽的比例）：config 可覆盖，夹在 0.3 ~ 1.2 之间。
local function SubtitleSmallLimit()
    local r = tonumber(Cfg().BedDownSubtitleMaxRatio) or SUBTITLE_MAX_RATIO
    if r < 0.3 then r = 0.3 end
    if r > 1.2 then r = 1.2 end
    return r
end
-- 真实窗口宽：ScreenSize() 在"没打开背包"时会退回 config 的 1920，
-- 而 load.lua 的探针（MCF_ScreenSize）给的是引擎单位下的真实尺寸。
-- 两个都有时**取小的**：决定"字幕要不要换小样式"时，宁可信小的。
local function SubtitleScreenW(screenW)
    local sw = tonumber(screenW)
    if type(MCF_ScreenSize) == "function" then
        local ok, lw = MCF_Invoke(MCF_ScreenSize)
        lw = tonumber(lw)
        if ok and lw ~= nil and lw == lw and lw > 32 and (sw == nil or lw < sw) then sw = lw end
    end
    return sw
end
-- 当前是否俄语界面（MCF_Language 与引擎 Language() 同一份来源，两个都问一遍）。
local function IsRussianUi()
    if type(MCF_Language) == "table" and MCF_Language.current == "Russian" then return true end
    if type(Language) == "function" then
        local ok, name = MCF_Invoke(Language)
        if ok and type(name) == "string" then
            local s = string.lower(name)
            if string.find(s, "russ", 1, true) ~= nil or string.sub(s, 1, 2) == "ru" then
                return true
            end
        end
    end
    return false
end
-- 字幕样式选择：
-- · config 写了具体样式（非 auto）-> 听配置的，绝不自作主张；
-- · 俄语 -> **固定小一号**（俄文那句本来就长，不靠估算）；
-- · 其它语言按估算宽度自动挑：超过"屏幕宽 × 阈值"就用小一号。
-- 实测发现估算偏小时 FitSubtitleX 还会再兜一次。
local function SubtitleStyleFor(text, screenW)
    local forced = Cfg().BedDownSubtitleStyle
    if type(forced) == "string" and forced ~= "" and forced ~= "auto" then return forced end
    if IsRussianUi() then return SUBTITLE_STYLE_SMALL end
    local sw = SubtitleScreenW(screenW)
    if sw == nil or sw <= 32 then return SUBTITLE_STYLE end
    if EstimateTextWidth(text) > sw * SubtitleSmallLimit() then return SUBTITLE_STYLE_SMALL end
    return SUBTITLE_STYLE
end
function BW.FitSubtitleX()
    if (tonumber(BW.subtitleLeft) or 0) <= 0 then return false end
    if type(SetControlLayoutX) ~= "function" then return false end
    -- 引擎没有"文本水平对齐"接口，只能自己算 X：
    -- 优先用实测宽度（GetControlSize）；量不到就按字号估，下一帧再修。
    local w = nil
    if type(GetControlSize) == "function" then
        local okSize, size = MCF_Invoke(GetControlSize, "", SUBTITLE_NAME)
        w = (okSize and type(size) == "table") and tonumber(size.x) or nil
    end
    if w == nil or w <= 0 then
        w = EstimateTextWidth(BW.subtitleText)
        if w <= 0 then return false end
    end
    -- 实测宽度超限 -> 换小一号样式重建一次。
    -- 为什么还要这一步：建控件前的估算假设"字号 = 像素"，真实 UI 有缩放，
    -- 估算说"放得下"、实测却横跨整个屏幕（俄语长句就是这样）。
    -- 只做一次：BW.subtitleSmallDone 标记 + 重建后样式已变，不会来回抖；
    -- config 把样式写死（非 auto）时完全不插手。
    if not BW.subtitleSmallDone and BW.subtitleStyle == SUBTITLE_STYLE then
        local forced = Cfg().BedDownSubtitleStyle
        local auto = (forced == nil) or (forced == "") or (forced == "auto")
        local sw = SubtitleScreenW(ScreenSize())
        if auto and sw ~= nil and sw > 32 and w > sw * SubtitleSmallLimit() then
            BW.subtitleSmallDone = true
            local text = BW.subtitleText
            BW.subtitleStyle = SUBTITLE_STYLE_SMALL
            BW.ShowSubtitle(text)
            return true
        end
        BW.subtitleSmallDone = true   -- 已判定过：够放得下，不再重复量
    end
    local last = tonumber(BW.subtitleTextW)
    if last ~= nil and math.abs(last - w) <= 0.5 then return true end
    local script = string.format("(ScreenW-%.1f)/2", w)
    if BW.subtitleXScript == script then
        BW.subtitleTextW = w
        return true
    end
    BW.subtitleTextW = w
    BW.subtitleXScript = script
    WithScreenFrame(function()
        MCF_Invoke(SetControlLayoutX, "", SUBTITLE_NAME, script)
        if type(EvaluateLayoutScript) == "function" then
            MCF_Invoke(EvaluateLayoutScript, "", SUBTITLE_NAME, false)
        end
    end)
    return true
end
function BW.ShowSubtitle(text)
    if type(text) ~= "string" or text == "" then return false end
    if type(AddTextControl) ~= "function" then return false end
    local sw, sh = ScreenSize()
    -- 样式选择：长句（尤其俄语）自动降一档，避免横跨整个屏幕；config 可写死。
    local style = SubtitleStyleFor(text, sw)
    BW.subtitleStyle = style
    BW.subtitleSmallDone = nil
    local ratio, frames, fadeFrames, lift = SubtitleTuning()
    -- 竖直位置 = 屏幕高 × 比例 - 上抬像素（默认 100，见 SUBTITLE_Y_LIFT）
    local ty = math.floor(sh * ratio + 0.5) - lift
    if ty < 0 then ty = 0 end
    -- 横向定位：
    -- · 有 SetControlLayoutX 时 pos.x 给 0，位置完全交给布局脚本
    -- "(ScreenW-W)/2"（引擎按真实分辨率求值，换窗口不漂）；
    -- · 没有布局脚本时才退回手工估算的居中原点。
    local useScriptX = type(SetControlLayoutX) == "function"
    local px = 0
    if not useScriptX then
        local estW = EstimateTextWidth(text)
        px = math.max(0, math.floor((sw - estW) / 2 + 0.5))
    end
    local tl = (type(ANCHOR_TOP_LEFT) == "number") and ANCHOR_TOP_LEFT or 0
    BW.subtitleText = text
    BW.subtitleTextW = nil
    BW.subtitleXScript = nil
-- 床的破坏提示改成可配置的白色。
-- 建完控件后用 SetControlColour 染一次即可；配置缺失时按白色兜底。
    local subtitleColour = nil
    if type(Colour) == "function" then
        local sc = Cfg().BedDownSubtitleColor
        if type(sc) ~= "table" then sc = { 255, 255, 255, 255 } end
        local okC, col = MCF_Invoke(Colour,
            tonumber(sc[1]) or 255, tonumber(sc[2]) or 255,
            tonumber(sc[3]) or 255, tonumber(sc[4]) or 255)
        if okC then subtitleColour = col end
    end
    WithScreenFrame(function()
        -- 同名控件重复 AddTextControl 会因为重名报错，先删再建
        MCF_Invoke(DeleteControl, "", SUBTITLE_NAME)
        MCF_Invoke(AddTextControl, "", SUBTITLE_NAME, text, tl,
            { x = px, y = ty, z = 0 }, false, style)
        if subtitleColour ~= nil and type(SetControlColour) == "function" then
            MCF_Invoke(SetControlColour, "", SUBTITLE_NAME, subtitleColour)
        end
        -- 横向居中：交给引擎布局脚本 (ScreenW-W)/2（W = 控件真实宽度）。
        -- 实测宽度这一帧可能还没算好，FitSubtitleX 每帧会再修一次。
        if useScriptX then
            MCF_Invoke(SetControlLayoutX, "", SUBTITLE_NAME, "(ScreenW-W)/2")
        end
        if type(EvaluateLayoutScript) == "function" then
            MCF_Invoke(EvaluateLayoutScript, "", SUBTITLE_NAME, true)
        end
        if type(SetControlAlpha) == "function" then
            MCF_Invoke(SetControlAlpha, "", SUBTITLE_NAME, 1)
        end
    end)
    -- 纯倒计时：物理帧里每帧减 1（25 帧/秒）；秒数在 SubtitleTuning 里读配置。
    -- 不用 Grid.Utils.frame —— 那个字段不一定被维护，拿 0 当起点会让字幕立刻消失。
    BW.subtitleUntil = 0
    BW.subtitleLeft = frames
    BW.subtitleAlpha = 1
    BW.subtitleFade = fadeFrames
    BW.FitSubtitleX()
    return true
end
function BW.HideSubtitle()
    if type(DeleteControl) == "function" then
        WithScreenFrame(function()
            MCF_Invoke(DeleteControl, "", SUBTITLE_NAME)
        end)
    end
    BW.subtitleUntil = 0
    BW.subtitleLeft = 0
    BW.subtitleAlpha = 1
    BW.subtitleTextW = nil
    BW.subtitleXScript = nil
end
-- 拆床字幕文案：看的人属于哪队决定说哪句（需求里的四条文案）
-- 本片声明的共用依赖，供后续分片取用
__MCF_SCOPE.SUBTITLE_NAME = SUBTITLE_NAME
__MCF_SCOPE.SUBTITLE_FADE = SUBTITLE_FADE
__MCF_SCOPE.WithScreenFrame = WithScreenFrame
