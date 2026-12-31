-- player/buffbar.lua —— 左侧 BUFF 列表 + 身上的火焰标识
-- 用户需求（m01087）：
-- · 有 BUFF 时在左侧列出：图标 / 名称 / 总时长 / 剩余倒计时；
-- · 岩浆里要真的着火，而且身上要看得出在烧（火焰叠加层）。
-- 设计：
-- · 列表是屏幕坐标系（SetControlFrame 0）里的固定列，锚在屏幕左上往下一段，
-- 不跟人物走；每行 = 一个图标控件 + 一个文字控件，控件只建一次，
-- 之后每帧只改"贴图 / 文字 / 显隐"，变化才写引擎。
-- · 火焰叠加层是世界坐标系（SetControlFrame 1）里的一块贴图，从人物脚底往上
-- 盖住整个人，随 BUFF 剩余时间逐帧换图（8 帧像素火焰，见 FireSprites）。
-- 不用 effects/ 的部件系统：那套是"人物贴图拼装"，加一块进去要改 rig 的绘制。
MCFPlayers = MCFPlayers or {}
local P = MCFPlayers
local BB = {}
P.BuffBar = BB
local DEFAULTS = {
    enabled = true,
    x = 10,                -- 列表左侧距屏幕左边
    y = 104,               -- 列表顶部距屏幕上边
    maxRows = 8,           -- 最多显示几条
    rowH = 28,             -- 行高
    iconSize = 24,         -- 图标边长
    textGap = 6,           -- 图标到文字的间距
    textW = 168,           -- 文字控件宽度
    prefix = "MCFP_BUFF_",
    z = -600,              -- 屏幕控件层级（比血条更靠前）
    showTotal = true,      -- 文字里是否带"总时长"
-- 倒计时文本：不足 timeMinThreshold 秒按 "12s"，达到后按 "3min"；
-- 单位后缀可改（本地化 / 美化用），数值一律取整，一秒变一次
    timeMinThreshold = 60, -- 切到分钟显示的阈值（秒）
    timeMinSuffix = "min", -- 分钟单位后缀
    timeSecSuffix = "s",   -- 秒单位后缀
    fireOverlay = true,    -- 是否画身上的火焰
-- 火焰叠加层（贴着人物烧的那块）：
    fireTheme = "vanilla", -- 贴图主题："vanilla" 原版 MC 生物着火 / "campfire" 篝火
    fireSwapFrames = 8,    -- 换图间隔（显示帧）；8 张 × 8 帧 ≈ 1.07 秒一轮（原版 MC 一轮 1.6 秒）
    fireWidth = 0.90,      -- 宽度（格）：1 格 = 128 像素；比一格略窄，免得糊到隔壁方块
    fireHeight = 2.20,     -- 高度（格）：从脚底往上，火苗正好舔到肩头/头顶
    fireLift = 0.0,        -- 沿"上"方向再抬几格（想让火苗离脚远一点就调大）
    fireAdditive = false,  -- 叠加混合（发光感）；像素火默认关，开了会偏亮
    fireZ = -190,          -- 火焰世界层级：比方块(-210)/遮罩更靠前，和选框(-195)一个档
}
BB.settings = DEFAULTS
BB.built = false
BB.rows = 0
BB.frame = 0
BB.lastIcon = {}
BB.lastText = {}
BB.lastShow = {}
local ROOT = "MCFP_BB_ROOT"
local FIRE_A = "MCFP_BB_FIRE_A"
local FIRE_B = "MCFP_BB_FIRE_B"
-- 火焰贴图（8 帧循环）：
-- vanilla = 原版 MC「生物着火」贴图 block/fire_0.png（16x512 → 8 帧 128x128）
-- campfire = 桌面的 campfire_fire1..8.png
-- 两套都是硬边像素、alpha 只有 0/255，铺在身上不会有半透明光晕。
local FIRE_SPRITES_VANILLA = {
    "MCF_FX_FIRE_0", "MCF_FX_FIRE_1", "MCF_FX_FIRE_2", "MCF_FX_FIRE_3",
    "MCF_FX_FIRE_4", "MCF_FX_FIRE_5", "MCF_FX_FIRE_6", "MCF_FX_FIRE_7",
}
local FIRE_SPRITES_CAMPFIRE = {
    "MCF_FX_CAMP_0", "MCF_FX_CAMP_1", "MCF_FX_CAMP_2", "MCF_FX_CAMP_3",
    "MCF_FX_CAMP_4", "MCF_FX_CAMP_5", "MCF_FX_CAMP_6", "MCF_FX_CAMP_7",
}
local ANCHOR_TL = ANCHOR_TOP_LEFT or 0
-- 当前配置选中的那套火焰贴图
local function FireSprites()
    local theme = BB.settings.fireTheme
    if type(theme) == "string" and string.lower(theme) == "campfire" then
        return FIRE_SPRITES_CAMPFIRE
    end
    return FIRE_SPRITES_VANILLA
end
local function Num(v, fallback, lo, hi)
    local n = tonumber(v)
    if n == nil or n ~= n then return fallback end
    if lo ~= nil and n < lo then n = lo end
    if hi ~= nil and n > hi then n = hi end
    return n
end
local function SubLog(msg)
    if type(Log) == "function" then
        MCF_Invoke(Log, "[MCF.BuffBar] " .. tostring(msg))
    end
end
local function WithScreen(fn)
    if type(fn) ~= "function" then return nil end
    local previous = nil
    if type(GetControlFrame) == "function" then
        local ok, value = MCF_Invoke(GetControlFrame)
        if ok then previous = value end
    end
    if type(SetControlFrame) == "function" then MCF_Invoke(SetControlFrame, 0) end
    local results = { MCF_Invoke(fn) }
    if previous ~= nil and type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, previous)
    end
    if not results[1] then
        SubLog("screen frame failed: " .. tostring(results[2]))
        return nil
    end
    return unpack(results, 2)
end
-- 世界坐标系：方块渲染用的就是 frame 1，坐标 = 格子左上角（世界像素）
local function WithWorld(fn)
    if type(fn) ~= "function" then return nil end
    local previous = nil
    if type(GetControlFrame) == "function" then
        local ok, value = MCF_Invoke(GetControlFrame)
        if ok then previous = value end
    end
    if type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, (FRAME_WORLD ~= nil) and FRAME_WORLD or 1)
    end
    local results = { MCF_Invoke(fn) }
    if previous ~= nil and type(SetControlFrame) == "function" then
        MCF_Invoke(SetControlFrame, previous)
    end
    if not results[1] then
        SubLog("world frame failed: " .. tostring(results[2]))
        return nil
    end
    return unpack(results, 2)
end
local function Exists(parent, name)
    if type(ControlExists) ~= "function" then return false end
    local ok, exists = MCF_Invoke(ControlExists, parent, name)
    return ok and exists == true
end
-- API 里有两个版本：
-- SetControlSprite(name, sprite) —— 只有 2 个参数
-- SetControlSpriteByParent(parent, name, sprite) —— 3 个参数，parent 用来定位同名控件
-- 旧写法把 3 个参数喂给 2 参数的那个：多出来的参数被引擎丢掉，
-- 于是变成 SetControlSprite(parent, name)，也就是"把 parent 控件的贴图设成控件名"，
-- 引擎当然找不到名为 MCFP_BUFF_IC_1 的贴图 → 控制台刷
-- `error loading texture MCFP_BUFF_IC_1.jpg`，同时图标一个都不换（根控件还被画成灰块）。
-- 现在的顺序：先按 parent+name 精确改（正确做法），再退回 2 参数版。
local function SetSprite(parent, name, sprite)
    if type(name) ~= "string" or type(sprite) ~= "string" then return false end
    if type(SetControlSpriteByParent) == "function" then
        local ok, res = MCF_Invoke(SetControlSpriteByParent, parent, name, sprite)
        if ok and res ~= false then return true end
    end
    if type(SetControlSprite) == "function" and (parent == "" or parent == nil) then
        local ok, res = MCF_Invoke(SetControlSprite, name, sprite)
        if ok and res ~= false then return true end
    end
    return false
end
local function SetText(parent, name, text)
    if type(name) ~= "string" or type(text) ~= "string" then return false end
    if type(SetControlText) ~= "function" then return false end
    local ok, res = MCF_Invoke(SetControlText, parent, name, text)
    return ok and res ~= false
end
local function SetHidden(parent, name, hidden)
    if type(ShowControl) ~= "function" then return false end
    local ok, res = MCF_Invoke(ShowControl, parent, name, not hidden)
    return ok and res ~= false
end
local function RelPos(parent, name, x, y, z)
    if type(SetControlRelativePos) ~= "function" then return false end
    if type(Vec3) == "function" then
        return MCF_Invoke(SetControlRelativePos, parent, name, Vec3(x, y, z))
    end
    return MCF_Invoke(SetControlRelativePos, parent, name, { x = x, y = y, z = z })
end
-- 配置：config/buffbar.lua -> Settings.BuffBar
function BB.ApplySettings(cfg)
    local s = {}
    for k, v in pairs(DEFAULTS) do s[k] = v end
    if type(cfg) == "table" then
        s.enabled = (cfg.enabled ~= false)
        s.showTotal = (cfg.showTotal ~= false)
        s.fireOverlay = (cfg.fireOverlay ~= false)
        s.x = Num(cfg.x, s.x, -4096, 4096)
        s.y = Num(cfg.y, s.y, -4096, 4096)
        s.maxRows = math.floor(Num(cfg.maxRows, s.maxRows, 1, 16))
        s.rowH = Num(cfg.rowH, s.rowH, 12, 128)
        s.iconSize = Num(cfg.iconSize, s.iconSize, 8, 128)
        s.textGap = Num(cfg.textGap, s.textGap, 0, 256)
        s.textW = Num(cfg.textW, s.textW, 32, 1024)
        s.z = Num(cfg.z, s.z, -100000, 100000)
        s.fireSwapFrames = math.floor(Num(cfg.fireSwapFrames, s.fireSwapFrames, 1, 120))
        s.fireZ = Num(cfg.fireZ, s.fireZ, -100000, 100000)
        s.fireWidth = Num(cfg.fireWidth, s.fireWidth, 0.1, 8)
        s.fireHeight = Num(cfg.fireHeight, s.fireHeight, 0.1, 16)
        s.fireLift = Num(cfg.fireLift, s.fireLift, -8, 8)
        s.fireAdditive = (cfg.fireAdditive == true)
        s.timeMinThreshold = Num(cfg.timeMinThreshold, s.timeMinThreshold, 1, 3600)
        if type(cfg.timeMinSuffix) == "string" and cfg.timeMinSuffix ~= "" then
            s.timeMinSuffix = cfg.timeMinSuffix
        end
        if type(cfg.timeSecSuffix) == "string" and cfg.timeSecSuffix ~= "" then
            s.timeSecSuffix = cfg.timeSecSuffix
        end
        if type(cfg.fireTheme) == "string" and cfg.fireTheme ~= "" then
            local theme = string.lower(cfg.fireTheme)
            if theme == "campfire" or theme == "篝火" then s.fireTheme = "campfire"
            else s.fireTheme = "vanilla" end
        end
        if type(cfg.prefix) == "string" and cfg.prefix ~= "" then s.prefix = cfg.prefix end
    end
    BB.settings = s
-- 只有真建过控件才去动引擎：装载期就调 Destroy 会平白切一次控制帧
    if BB.built then BB.Destroy() end
    return s
end
-- 建 / 拆
function BB.Destroy()
    local s = BB.settings
    local rows = tonumber(BB.rows) or 0
    if type(DeleteControl) == "function" then
        WithScreen(function()
            for i = 1, rows do
                MCF_Invoke(DeleteControl, ROOT, s.prefix .. "IC_" .. i)
                MCF_Invoke(DeleteControl, ROOT, s.prefix .. "TX_" .. i)
            end
            MCF_Invoke(DeleteControl, "", ROOT)
        end)
        WithWorld(function()
            MCF_Invoke(DeleteControl, "", FIRE_A)
            MCF_Invoke(DeleteControl, "", FIRE_B)
        end)
    end
    BB.built = false
    BB.rows = 0
    BB.lastIcon = {}
    BB.lastText = {}
    BB.lastShow = {}
    BB.fireOn = false
-- 火焰控件的尺寸 / 锚点缓存也要清，否则下次 Build 会以为"还是那块"
    BB.fireW, BB.fireH, BB.fireSprite = nil
    BB.fireX, BB.fireY, BB.fireZ = nil
end
function BB.Build(actor)
    local s = BB.settings
    if type(AddSpriteControl) ~= "function" then return false end
    local rows = math.floor(Num(s.maxRows, 8, 1, 16))
    local rowH = Num(s.rowH, 28, 12, 128)
    local iconSize = Num(s.iconSize, 24, 8, 128)
    local gap = Num(s.textGap, 6, 0, 256)
    local width = iconSize + gap + Num(s.textW, 168, 32, 1024)
    local height = rows * rowH
    local hasText = (type(AddTextControl) == "function")
    local built = 0
    WithScreen(function()
-- 同名残留先删，否则 Add 因重名失败
        if type(DeleteControl) == "function" then
            for i = 1, rows do
                MCF_Invoke(DeleteControl, ROOT, s.prefix .. "IC_" .. i)
                MCF_Invoke(DeleteControl, ROOT, s.prefix .. "TX_" .. i)
            end
            MCF_Invoke(DeleteControl, "", ROOT)
        end
-- 根控件：透明底，只为拿一个可定位、可整体显隐的父控件
        local okRoot = MCF_Invoke(AddSpriteControl, "", ROOT, "MCFP_EMPTY", ANCHOR_TL,
            { x = width, y = height, z = 0 }, { x = s.x, y = s.y, z = s.z }, false)
        if not okRoot or not Exists("", ROOT) then
            MCF_Invoke(AddSpriteControl, "", ROOT, "MCF_GRID_TEX", ANCHOR_TL,
                { x = width, y = height, z = 0 }, { x = s.x, y = s.y, z = s.z }, false)
            if not Exists("", ROOT) then return end
        end
        for i = 1, rows do
            local rowY = (i - 1) * rowH
            local iconName = s.prefix .. "IC_" .. i
            local okIcon = MCF_Invoke(AddSpriteControl, ROOT, iconName, "MCFP_EMPTY", ANCHOR_TL,
                { x = iconSize, y = iconSize, z = 0 }, { x = 0, y = rowY, z = 0 }, false)
            if okIcon and Exists(ROOT, iconName) then
                built = built + 1
            end
            if hasText then
                MCF_Invoke(AddTextControl, ROOT, s.prefix .. "TX_" .. i, "",
                    ANCHOR_TL, { x = iconSize + gap, y = rowY + math.floor(iconSize * 0.2), z = 0 },
                    false, "Readout")
            end
            if type(ShowControl) == "function" then
                MCF_Invoke(ShowControl, ROOT, iconName, false)
                if hasText then
                    MCF_Invoke(ShowControl, ROOT, s.prefix .. "TX_" .. i, false)
                end
            end
        end
    end)
    if built == 0 then
        SubLog("build failed (no icon control)")
        return false
    end
    BB.built = true
    BB.rows = rows
    BB.hasText = hasText
    BB.lastIcon = {}
    BB.lastText = {}
    BB.lastShow = {}
    SubLog(string.format("built: %d rows, icon %dpx, at (%d,%d)", rows, iconSize, s.x, s.y))
    return true
end
-- 倒计时文本：达到阈值按分钟、否则按秒；剩余秒数向上取整，仍在生效时绝不显示 0s
-- 取整后同一秒内文本不变，控件只在跨秒时写一次引擎
local function FormatDuration(seconds)
    local s = BB.settings
    local n = Num(seconds, 0, 0, 36000)
    local threshold = Num(s.timeMinThreshold, 60, 1, 3600)
    if n >= threshold then
        local m = math.floor(n / 60)
        if m < 1 then m = 1 end
        return string.format("%d%s", m, tostring(s.timeMinSuffix or "min"))
    end
    local sec = math.ceil(n - 1e-9)
    if sec < 1 then sec = 1 end
    return string.format("%d%s", sec, tostring(s.timeSecSuffix or "s"))
end
BB.FormatDuration = FormatDuration
-- 每帧刷新列表
local function ActiveList(actor)
    if P.Buffs == nil or type(P.Buffs.Active) ~= "function" then return {} end
    local ok, list = MCF_Invoke(P.Buffs.Active, actor)
    if ok and type(list) == "table" then return list end
    return {}
end
function BB.Refresh(actor)
    local s = BB.settings
    if not BB.built or not Exists("", ROOT) then
        BB.built = false
        return false
    end
    local list = ActiveList(actor)
    local rows = math.floor(Num(s.maxRows, 8, 1, 16))
    WithScreen(function()
        for i = 1, rows do
            local entry = list[i]
            local show = (entry ~= nil)
            if show then
                local rec = entry.rec
                local sprite = (type(rec) == "table" and type(rec.icon) == "string")
                    and rec.icon or "MCFP_BUFF_DEFAULT"
                if BB.lastIcon[i] ~= sprite then
                    if SetSprite(ROOT, s.prefix .. "IC_" .. i, sprite) then
                        BB.lastIcon[i] = sprite
                    end
                end
                local left = Num(entry.remaining, 0, 0, 3600)
                local total = tonumber(entry.total)
                if total == nil then
                    total = (type(rec) == "table") and Num(rec.seconds, left, 0, 3600) or left
                end
                total = Num(total, left, 0, 3600)
                local langNow = nil
                if type(Language) == "function" then
                    local okL, lv = MCF_Invoke(Language)
                    if okL and type(lv) == "string" then langNow = lv end
                end
                local name = nil
                if type(rec) == "table" then
                    if langNow == "Russian" and type(rec.nameRu) == "string" then name = rec.nameRu end
                    if name == nil and langNow ~= nil and langNow ~= "Chinese" and type(rec.nameEn) == "string" then name = rec.nameEn end
                    if name == nil and type(rec.name) == "string" then name = rec.name end
                end
                if name == nil then name = tostring(entry.id) end
                local text
                if s.showTotal ~= false and total > 0 then
                    text = string.format("%s  %s / %s", name,
                        FormatDuration(left), FormatDuration(total))
                else
                    text = string.format("%s  %s", name, FormatDuration(left))
                end
                if BB.lastText[i] ~= text then
                    if SetText(ROOT, s.prefix .. "TX_" .. i, text) then
                        BB.lastText[i] = text
                    end
                end
            end
            if BB.lastShow[i] ~= show then
                SetHidden(ROOT, s.prefix .. "IC_" .. i, not show)
                SetHidden(ROOT, s.prefix .. "TX_" .. i, not show)
                BB.lastShow[i] = show
            end
        end
    end)
    -- 图标是正方形贴图，按行高缩放到位（图标贴图统一 64x64，这里只调控件尺寸）
    return true
end
-- 身上的火焰
-- 用户反馈（m00003）：「玩家着火时身上的贴图有问题」。
-- 旧实现：把 128x128 的火焰按"格子"铺满脚下一格 + 上面一格（两整格），
-- 贴图本身还带软 alpha 光晕 —— 于是看起来是一大坨半透明橙色方块，
-- 而且位置锁在格子左上角，人物走动时整块火跟着格子一下一下地跳。
-- 现在：
-- · 只画一块，尺寸按人物（fireWidth x fireHeight，单位=格），从脚底往上盖住身体；
-- · 位置直接跟 actor.x / actor.y 连续走，不再对齐格子；
-- · 锚点随纵轴方向翻转（反重力地图里人物倒挂，火要从脚底往另一侧长）；
-- · 贴图换成 8 帧硬边像素火焰（原版 MC 生物着火 / 篝火两套主题）。
local function FireActive(actor)
    if BB.settings.fireOverlay == false then return false end
    if P.Buffs == nil or type(P.Buffs.Has) ~= "function" then return false end
    local ok, has = MCF_Invoke(P.Buffs.Has, actor, "fire")
    return ok and has == true
end
-- 1 格 = 多少世界单位（人物自己的网格单位，兜底 128）
local function FireUnit(actor)
    local cs = 128
    if type(MCFActors) == "table" and type(MCFActors.Control) == "table"
        and type(MCFActors.Control.UnitOf) == "function" then
        local ok, u = MCF_Invoke(MCFActors.Control.UnitOf, actor)
        if ok and type(u) == "number" and u > 0 then cs = u end
    elseif type(actor.unit) == "number" and actor.unit > 0 then
        cs = actor.unit
    end
    return cs
end
-- 世界 +y 在屏幕上的方向（±1）：普通重力 -1，反重力地图 +1。
-- 和 worldbar.lua / attackbar.lua 用的是同一个符号，偏移量一律乘上它。
local function UpSign()
    if type(MCFActors) == "table" and type(MCFActors.UpSign) == "function" then
        local ok, v = MCF_Invoke(MCFActors.UpSign)
        if ok and (v == 1 or v == -1) then return v end
    end
    return -1
end
local function KillFire()
    if type(DeleteControl) ~= "function" then
        BB.fireOn = false
        return false
    end
    WithWorld(function()
        MCF_Invoke(DeleteControl, "", FIRE_A)
        MCF_Invoke(DeleteControl, "", FIRE_B)
    end)
    BB.fireOn = false
    BB.fireW, BB.fireH, BB.fireSprite = nil
    BB.fireX, BB.fireY, BB.fireZ = nil
    return true
end
function BB.DrawFire(actor)
    local s = BB.settings
    if type(AddSpriteControl) ~= "function" then return false end
    if FireActive(actor) ~= true then
        if BB.fireOn == true then KillFire() end
        return false
    end
    local ax, ay = tonumber(actor.x), tonumber(actor.y)
    if ax == nil or ay == nil then return false end
    local unit = FireUnit(actor)
    local up = UpSign()
    local w = unit * Num(s.fireWidth, 0.90, 0.1, 8)
    local h = unit * Num(s.fireHeight, 2.20, 0.1, 16)
    local lift = unit * Num(s.fireLift, 0, -8, 8)
    local z = Num(s.fireZ, -190, -100000, 100000)
    local frames = FireSprites()
    local swap = math.floor(Num(s.fireSwapFrames, 8, 1, 120))
    local frame = math.floor((BB.frame or 0) / swap)
    local sprite = frames[(frame % #frames) + 1]
-- 位置一律用"左上角"算（和 worldbar.lua / attackbar.lua 一致，不依赖锚点换算）：
-- 普通重力 up = -1：火从脚底往上长 -> 左上角 y = 脚底 - 高度
-- 反重力 up = +1：人物倒挂，火从脚底往世界 +y 长 -> 左上角 y = 脚底
    local px = ax - w * 0.5
    local base = ay + up * lift
    local py = (up == 1) and base or (base - h)
    local rebuild = (BB.fireOn ~= true) or (BB.fireW ~= w) or (BB.fireH ~= h)
        or not Exists("", FIRE_A)
    WithWorld(function()
        if rebuild then
            if type(DeleteControl) == "function" then
                MCF_Invoke(DeleteControl, "", FIRE_A)
                MCF_Invoke(DeleteControl, "", FIRE_B)
            end
            MCF_Invoke(AddSpriteControl, "", FIRE_A, sprite, ANCHOR_TL,
                { x = w, y = h, z = 0 }, { x = px, y = py, z = z }, true)
            if s.fireAdditive == true and type(SetSpriteAdditive) == "function" then
                MCF_Invoke(SetSpriteAdditive, "", FIRE_A, true)
            end
            BB.fireW, BB.fireH, BB.fireSprite = w, h, sprite
            BB.fireX, BB.fireY, BB.fireZ = px, py, z
        else
            if BB.fireX ~= px or BB.fireY ~= py or BB.fireZ ~= z then
                RelPos("", FIRE_A, px, py, z)
                BB.fireX, BB.fireY, BB.fireZ = px, py, z
            end
            if BB.fireSprite ~= sprite then
                if SetSprite("", FIRE_A, sprite) then BB.fireSprite = sprite end
            end
        end
        if BB.fireOn ~= true and type(ShowControl) == "function" then
            MCF_Invoke(ShowControl, "", FIRE_A, true)
        end
    end)
    BB.fireOn = true
    return true
end
-- 远端玩家身上的火（需求 m00003）
-- FIRE_A 那一块只服务"被操控的人"。别人（scripts/player/remote.lua 的 ghost）
-- 在本机没有本地物理，之前根本不判断岩浆，身上自然也不会冒火。
-- vitals/03_revive.lua 的 V.TrackGhostLava 已经给 ghost 补上了 inLava 判定和
-- "fire" BUFF；这里负责把它们画出来：每个 pid 复用一块控件（池子不删只隐藏），
-- 位置/尺寸算法和 DrawFire 完全一致（同一条 up 符号、同一套 fireWidth/Height）。
local GHOST_FIRE_MAX = 16
BB.ghostFire = BB.ghostFire or {}  -- pid -> { name=, w=, h=, sprite=, x=, y=, z=, on= }
local function GhostFireName(pid)
    return "MCFP_BB_GFIRE_" .. tostring(pid)
end
-- 收掉全部 ghost 火焰控件（关掉叠加 / 自己倒地 / 重开界面时用）
function BB.ClearGhostFires()
    local any = false
    for _, st in pairs(BB.ghostFire) do
        if type(st) == "table" and st.on == true then
            any = true
            break
        end
    end
    if not any then return false end
    WithWorld(function()
        for _, st in pairs(BB.ghostFire) do
            if type(st) == "table" and st.on == true then
                if type(DeleteControl) == "function" then
                    MCF_Invoke(DeleteControl, "", st.name)
                end
                st.on = false
                st.w, st.h, st.sprite = nil, nil, nil
            end
        end
    end)
    return true
end
-- 每显示帧画一次所有"正在烧"的 ghost；返回画了几个人
function BB.DrawGhostFires()
    local s = BB.settings
    if s.enabled ~= true or s.fireOverlay == false or type(AddSpriteControl) ~= "function" then
        BB.ClearGhostFires()
        return 0
    end
    local remote = (P ~= nil) and P.Remote or nil
    local ghosts = (type(remote) == "table") and remote.ghosts or nil
    if type(ghosts) ~= "table" or type(P.Buffs) ~= "table"
        or type(P.Buffs.Has) ~= "function" then
        BB.ClearGhostFires()
        return 0
    end
    local frames = FireSprites()
    local swap = math.floor(Num(s.fireSwapFrames, 8, 1, 120))
    local frame = math.floor((BB.frame or 0) / swap)
    local sprite = frames[(frame % #frames) + 1]
    local up = UpSign()
    local pids = {}
    for pid in pairs(ghosts) do pids[#pids + 1] = pid end
    table.sort(pids, function(a, b) return tostring(a) < tostring(b) end)
    local drawn, keep = 0, {}
    for i = 1, #pids do
        local pid = pids[i]
        local g = ghosts[pid]
        local actor = (type(g) == "table") and g.actor or nil
        if type(actor) == "table" and drawn < GHOST_FIRE_MAX
            and g.down ~= true and g.parked ~= true then
            local okH, has = MCF_Invoke(P.Buffs.Has, actor, "fire")
            local ax, ay = tonumber(actor.x), tonumber(actor.y)
            if okH and has == true and ax ~= nil and ay ~= nil then
                local unit = FireUnit(actor)
                local w = unit * Num(s.fireWidth, 0.90, 0.1, 8)
                local h = unit * Num(s.fireHeight, 2.20, 0.1, 16)
                local lift = unit * Num(s.fireLift, 0, -8, 8)
                local z = Num(s.fireZ, -190, -100000, 100000)
                local px = ax - w * 0.5
                local base = ay + up * lift
                local py = (up == 1) and base or (base - h)
                local st = BB.ghostFire[pid]
                if type(st) ~= "table" then
                    st = { name = GhostFireName(pid), on = false }
                    BB.ghostFire[pid] = st
                end
                WithWorld(function()
                    local rebuild = (st.on ~= true) or st.w ~= w or st.h ~= h
                        or not Exists("", st.name)
                    if rebuild then
                        if type(DeleteControl) == "function" then
                            MCF_Invoke(DeleteControl, "", st.name)
                        end
                        MCF_Invoke(AddSpriteControl, "", st.name, sprite, ANCHOR_TL,
                            { x = w, y = h, z = 0 }, { x = px, y = py, z = z }, true)
                        if s.fireAdditive == true and type(SetSpriteAdditive) == "function" then
                            MCF_Invoke(SetSpriteAdditive, "", st.name, true)
                        end
                        st.w, st.h, st.sprite = w, h, sprite
                        st.x, st.y, st.z = px, py, z
                    else
                        if st.x ~= px or st.y ~= py or st.z ~= z then
                            RelPos("", st.name, px, py, z)
                            st.x, st.y, st.z = px, py, z
                        end
                        if st.sprite ~= sprite then
                            if SetSprite("", st.name, sprite) then st.sprite = sprite end
                        end
                    end
                    if st.on ~= true and type(ShowControl) == "function" then
                        MCF_Invoke(ShowControl, "", st.name, true)
                    end
                end)
                st.on = true
                keep[pid] = true
                drawn = drawn + 1
            end
        end
    end
-- 这一帧没画到的（火灭了 / 人走了 / 倒地了）：把控件删掉，别留一块火在原地
    local stale = false
    for pid, st in pairs(BB.ghostFire) do
        if type(st) == "table" and st.on == true and keep[pid] ~= true then stale = true end
    end
    if stale then
        WithWorld(function()
            for pid, st in pairs(BB.ghostFire) do
                if type(st) == "table" and st.on == true and keep[pid] ~= true then
                    if type(DeleteControl) == "function" then
                        MCF_Invoke(DeleteControl, "", st.name)
                    end
                    st.on = false
                    st.w, st.h, st.sprite = nil, nil, nil
                end
            end
        end)
    end
    return drawn
end
-- 显示帧入口（由 modules/players/script/05_skins.lua 的 OnUpdate 调用）
function BB.OnFrame(actor, timeDelta)
    local s = BB.settings
    if s.enabled ~= true then
        if BB.built then BB.Destroy() end
        BB.ClearGhostFires()
        return
    end
    BB.frame = (BB.frame or 0) + 1
    if type(actor) ~= "table" or actor.dead == true or actor.vitalsDown == true then
        if BB.built then BB.Destroy() end
        -- 自己倒地不看自己了，但别人身上的火该照常画
        BB.DrawGhostFires()
        return
    end
    if not BB.built or not Exists("", ROOT) then
        BB.Build(actor)
        if not BB.built then return end
    end
    BB.Refresh(actor)
    BB.DrawFire(actor)
    BB.DrawGhostFires()   -- 远端玩家身上的火焰（需求 m00003）
end
function BB.IsVisible()
    return BB.built and Exists("", ROOT)
end
