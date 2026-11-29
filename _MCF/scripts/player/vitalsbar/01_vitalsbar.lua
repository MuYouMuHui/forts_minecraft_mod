local __MCF_SCOPE = MCFModules.player_vitalsbar -- 本机模块上下文
-- player/vitalsbar.lua —— 快捷栏上方的三条状态（护甲 / 饱食度 / 生命）
MCFPlayers = MCFPlayers or {}
local P = MCFPlayers
local UI = P.UI
if UI == nil then return end
local Bar = {}
UI.VitalsBar = Bar
local ROOT = "MCFP_VITALS_ROOT"
-- 每行：数值键 / 控件名前缀 / 三态精灵名 / 行号 / 对齐方式配置键
local ROW = {
    {
        key = "armor", prefix = "MCFP_VB_ARMOR_", row = 0, alignKey = "armorAlign",
        spriteFull = "MCFP_HUD_ARMOR_FULL",
        spriteHalf = "MCFP_HUD_ARMOR_HALF",
        spriteEmpty = "MCFP_HUD_ARMOR_EMPTY",
    },
    {
        key = "health", prefix = "MCFP_VB_HEALTH_", row = 1, alignKey = "healthAlign",
        spriteFull = "MCFP_HUD_HEART_FULL",
        spriteHalf = "MCFP_HUD_HEART_HALF",
        spriteEmpty = "MCFP_HUD_HEART_EMPTY",
    },
    {
        key = "hunger", prefix = "MCFP_VB_HUNGER_", row = 1, alignKey = "hungerAlign",
        spriteFull = "MCFP_HUD_FOOD_FULL",
        spriteHalf = "MCFP_HUD_FOOD_HALF",
        spriteEmpty = "MCFP_HUD_FOOD_EMPTY",
        reverseKey = "hungerReverse",
    },
-- 伤害吸收（金心）：只在还有吸收点数时出现，夹在护甲与生命之间；
-- 出现时护甲排向上让位（行号由 Bar.RowIndex 动态计算）。
-- iconHp = 2：一颗金心固定 2 点（和红心同口径），4 点吸收只画 2 颗，
-- 不能拿吸收上限去平摊整排 10 格 —— 那样会把 4 点画成满排 10 颗。
-- bgSprite / maskBg：每颗金心底下垫红心同款的空心图标，且逐格遮罩 ——
-- 只有还存在的金心那一格才铺底衬，心被扣掉时连底衬一起销毁，不留空壳
    {
        key = "absorb", prefix = "MCFP_VB_ABSORB_", row = 1, alignKey = "absorbAlign",
        iconHp = 2, maskBg = true, bgSprite = "MCFP_HUD_HEART_EMPTY",
        spriteFull = "MCFP_HUD_HEART_GOLD_FULL",
        spriteHalf = "MCFP_HUD_HEART_GOLD_HALF",
        spriteEmpty = "MCFP_HUD_HEART_GOLD_EMPTY",
    },
    {
-- 水中窒息条（氧气泡）。row 0 = 最上面一排，默认右对齐 ——
-- 这样它正好压在「饱食度」那一排的上面（饱食度在 row 1 右侧）。
-- 满气时整排隐藏（和原版一样，只有开始缺氧才出现）。
        key = "air", prefix = "MCFP_VB_AIR_", row = 0, alignKey = "airAlign",
        reverseKey = "airReverse",
        spriteFull = "MCFP_HUD_AIR_FULL",
        spriteHalf = "MCFP_HUD_AIR_BURSTING",
        spriteEmpty = "MCFP_HUD_AIR_EMPTY",
        hideWhenFull = true,
    },
}
-- 默认布局（config.lua 的 Settings.VitalsBar 可以覆盖）
local DEFAULTS = {
    enabled = true,
-- 每行图标数（原版 10 个 = 20 点）
    icons = 10,
-- 图标边长（贴图是 64x64，16 = 正好 1/4，像素最干净；18 会插值发糊）
    iconSize = 16,
-- 图标水平间距：16 = 紧挨着（原版 HUD 的红心就是这样排的）
    iconPitch = 16,
-- 行间距（16 图标 + 2 空隙）
    rowPitch = 18,
-- 整块相对快捷栏顶边再往上抬多少（像素）
    gapAboveHotbar = 4,
-- 底排（生命 + 饱食度）往下挪多少像素（正数 = 下移），让它的下沿贴住快捷栏顶边。
-- 为什么不改 gapAboveHotbar：改它会让护甲排一起下移，在起床战争里会压到经验条上
-- （经验条占位 reserve = 14）。金心排出现时整块按同一节距往上叠，
-- 底排落点不变 —— 三排之间保持统一的 2px 间隙，不会出现"金心压到生命条上"
    row1Drop = 0,
-- 起床战争经验条的占位（像素）：0 = 按 config/experience.lua 的条高自动算，
-- >0 = 手动指定（想微调时只改这里，不用动经验条本身）。
    xpBarReserve = 0,
-- 左/右对齐时相对快捷栏边缘再往里缩多少（对齐到第一格/最后一格的格子边）
    edgeInset = 2,
-- 左对齐的两排（护甲 / 生命）整体再往左挪多少像素（正数 = 左移）。
    leftShift = 2,
-- 每行的水平对齐：left = 贴快捷栏左侧，right = 贴快捷栏右侧，center = 居中
    armorAlign = "left",
    healthAlign = "left",
    hungerAlign = "right",
-- 氧气条（与饱食度同一列、在它上面那一排）
    airAlign = "right",
-- 满气时隐藏氧气条（false = 永远显示）
    airHideWhenFull = true,
-- 氧气泡从右往左破（和饱食度消耗方向一致）
    airReverse = true,
-- 固定坐标；nil = 自动跟快捷栏对齐
    x = nil,
    y = nil,
-- 图标层级
    iconZ = 2,
-- 倒地时图标的透明度（1 = 不压暗）
    deadAlpha = 0.4,
    saturationBar = true,
    satBarHeight = 2,
    satBarGap = 2,
    hungerReverse = true,
-- 伤害吸收（金心）排的对齐方式（每颗 2 点，满吸 20 点 = 10 颗）
    absorbAlign = "left",
-- 诊断日志开关：false = 正常只写 log.txt 且同一条只写一次（默认）；
-- true = 每次 Build / 每次配置下发都完整输出一行（排查用）。
    verbose = false,
}
Bar.settings = DEFAULTS
Bar.built = false
Bar.actorId = nil
Bar.lastSprite = {}
Bar.lastAlpha = nil
local ANCHOR_TL = (type(ANCHOR_TOP_LEFT) == "number") and ANCHOR_TOP_LEFT or 0
local SAT_BG = "MCFP_VB_SAT_BG"
local SAT_FILL = "MCFP_VB_SAT_FILL"
local function MakeColour(r, g, b, a)
    if type(Colour) == "function" then
        local ok, col = MCF_Invoke(Colour, r, g, b, a)
        if ok and col ~= nil then return col end
    end
    return { r = r, g = g, b = b, a = a }
end
-- 本模块日志：正常情况下只写 log.txt（不刷控制台），同一条文案只打一次。
-- 以前每次 Build / ApplySettings 都无条件 Log 一行，一局下来控制台全被
-- "settings: ..." / "built: ..." 占满，真正的问题反而看不见。
-- 需要完整诊断时把 config/vitalsbar.lua 的 verbose 打开即可全部输出。
local logged = {}  -- 已经输出过的文案（去重，避免每帧重复）
local function VerboseOn()
    local s = Bar.settings
    return type(s) == "table" and s.verbose == true
end
local function SubLog(msg)
    local text = "[MCF.VitalsBar] " .. tostring(msg)
    if not VerboseOn() then
        if logged[text] then return end
        logged[text] = true
    end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, text)
        return
    end
    if type(Log) == "function" then MCF_Invoke(Log, text) end
end
-- 失败分支专用：一坏就逐帧刷屏，同样只写 log.txt 且同一条只写一次
local function SubLogFile(msg)
    SubLog(msg)
end
local function Num(value, fallback, minValue, maxValue)
    local n = tonumber(value)
    if n == nil or n ~= n then return fallback end
    if minValue ~= nil and n < minValue then n = minValue end
    if maxValue ~= nil and n > maxValue then n = maxValue end
    return n
end
local function Int(value, fallback, minValue, maxValue)
    local n = Num(value, fallback, minValue, maxValue)
    if n >= 0 then return math.floor(n + 0.5) end
    return math.floor(n - 0.5)
end
-- 控件坐标系是全局状态，进出必须还原（和 hotbar.lua 的 WithScreen 同款）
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
        SubLogFile("frame failed: " .. tostring(results[2]))
        return nil
    end
    return unpack(results, 2)
end
local function ExistsControl(parent, name)
    if type(ControlExists) ~= "function" then return false end
    local ok, exists = MCF_Invoke(ControlExists, parent, name)
    if not ok then return false end
    return exists == true
end
local function DeleteOne(parent, name)
    if type(DeleteControl) ~= "function" then return end
    MCF_Invoke(DeleteControl, parent, name)
end
local function SetSprite(parent, name, sprite)
    if type(SetControlSpriteByParent) == "function" then
        local ok = MCF_Invoke(SetControlSpriteByParent, parent, name, sprite)
        if ok then return true end
    end
    if type(SetControlSprite) == "function" then
        local ok = MCF_Invoke(SetControlSprite, name, sprite)
        if ok then return true end
    end
    return false
end
-- 布局脚本：交给引擎在真实分辨率下求值（ScreenW / ScreenH / W / H）
local function ApplyLayout(name, xScript, yScript)
    if type(SetControlLayoutX) == "function" and xScript ~= nil then
        MCF_Invoke(SetControlLayoutX, "", name, xScript)
    end
    if type(SetControlLayoutY) == "function" and yScript ~= nil then
        MCF_Invoke(SetControlLayoutY, "", name, yScript)
    end
    if type(EvaluateLayoutScript) == "function" then
        MCF_Invoke(EvaluateLayoutScript, "", name, true)
    end
end
-- 快捷栏几何：状态条的对齐基准
local HOTBAR_ATLAS_W = 182
local HOTBAR_ATLAS_H = 22
-- 起床战争经验条要占的高度（像素）。数值从 config/experience.lua 推，
-- 不写死：条高 + 条底间隙 + 与状态行之间再留 2px 呼吸位。
-- 结果 reserve 恒为 0 —— 生命 / 饱食度整排压在经验条上）。
local function BedWarsXpReserve()
    if type(Grid) ~= "table" or type(Grid.Mode) ~= "table" then return 0 end
    local s = Bar.settings or DEFAULTS
    -- 手动指定优先（config/vitalsbar.lua 的 xpBarReserve > 0）
    local manual = Num(s.xpBarReserve, 0, 0, 200)
    if manual > 0 then return manual end
    local okMode, mode = MCF_Invoke(Grid.Mode.Current)
    if not okMode or tostring(mode) ~= "bedwars" then return 0 end
    local cfg = Grid.ExpConfig
    if type(cfg) ~= "table" or cfg.Enabled == false then return 0 end
    -- 经验条只在"这一局真的布了商店村民"时才画，状态行跟着它一起让位
    if type(data) ~= "table" or type(data.mcfBWVillagers) ~= "table"
        or #data.mcfBWVillagers == 0 then
        return 0
    end
    local bar = (type(cfg.Bar) == "table") and cfg.Bar or {}
    local barH = math.max(1, tonumber(bar.height) or 10)
    local gap = math.max(0, tonumber(bar.gapAboveHotbar) or 2)
    return barH + gap + 2
end
local function HotbarGeom()
    local hb = UI.Hotbar
    local s = (type(hb) == "table" and type(hb.settings) == "table") and hb.settings or nil
    local out = {
        scale = 2,
        bottomMargin = 18,
        x = nil,
        y = nil,
    }
    if s ~= nil then
        out.scale = Int(s.scale, 2, 1, 8)
        out.bottomMargin = Num(s.bottomMargin, 18, 0, 1000)
        out.x = Num(s.x, nil, -100000, 100000)
        out.y = Num(s.y, nil, -100000, 100000)
    end
    out.width = HOTBAR_ATLAS_W * out.scale
    out.height = HOTBAR_ATLAS_H * out.scale
    return out
end
-- 一行图标的像素宽度
local function RowWidth(s, count)
    return (count - 1) * s.iconPitch + s.iconSize
end
-- 某一行的左上角 x（相对根控件）：left = 贴左边缘，right = 贴右边缘
local function RowOriginX(align, rowWidth, rootWidth, inset)
    local free = rootWidth - rowWidth
    if free < 0 then free = 0 end
    if align == "right" then return free - inset end
    if align == "center" then return free * 0.5 end
    return inset
end
-- 数值读取：一律读共享 data（Vitals），护甲值是现算的
local function ReadValues(actor)
    local V = P.Vitals
    local out = { armor = 0, armorMax = 20, hunger = 0, hungerMax = 20,
                  saturation = 0, satMax = 20,
                  health = 0, healthMax = 20, dead = false,
                  air = 0, airMax = 20,
                  absorb = 0, absorbMax = 0 }
    if V == nil then return out end
    local s = V.settings or {}
    out.armorMax = Num(s.armorMax, 20, 1, 1000)
    out.hungerMax = Num(s.hungerMax, 20, 1, 1000)
    out.healthMax = Num(s.healthMax, 20, 1, 1000)
-- 氧气上限就是"憋气多少秒"，默认 10 秒 = 10 个气泡 × 1 秒
    out.airMax = Num(s.airSeconds, 10, 0.5, 1000)
    out.air = out.airMax
    out.satMax = math.min(out.hungerMax, Num(s.saturationMax, out.hungerMax, 1, 1000))
    if actor == nil then return out end
-- 图标永远停在 Build 时设置的 spriteEmpty，表现是"三排全是空图标"。
-- 而外层 OnUpdate 的 MCF_Invoke 把这个错误吞了，日志里一个字都看不到。
    local okV, v = MCF_Invoke(V.Get, actor)
    if okV and type(v) == "table" then
        out.health = Num(v.hp, out.healthMax, 0, out.healthMax)
        out.hunger = Num(v.hunger, out.hungerMax, 0, out.hungerMax)
        out.saturation = Num(v.saturation, 0, 0, out.satMax)
        out.dead = v.dead == true
-- 伤害吸收（金心）：cur/max 都来自共享生命记录
        out.absorb = Num(v.absorbHp, 0, 0, 1000)
        out.absorbMax = Num(v.absorbMax, 0, 0, 1000)
    elseif not okV then
        SubLogFile("V.Get failed: " .. tostring(v))
    end
    local okA, armor = MCF_Invoke(V.Armor, actor)
    if okA then
        out.armor = Num(armor, 0, 0, out.armorMax)
    else
        SubLogFile("V.Armor failed: " .. tostring(armor))
    end
-- 氧气是本机表现字段（V.TrackAir 写在 actor 上），不进 data 同步
    local airMax = tonumber(actor.airMax)
    if airMax ~= nil and airMax == airMax and airMax > 0 then
        out.airMax = airMax
    end
    local air = tonumber(actor.air)
    if air ~= nil and air == air then
        out.air = Num(air, out.airMax, 0, out.airMax)
    end
    return out
end
-- 第 i 个图标的【上层】该显示什么
local function IconState(row, index, cur, max, count, reverse)
    local slot = index
    if reverse then slot = count - index + 1 end
-- row.iconHp 给定时按"每颗固定点数"画（金心 2 点/颗），否则按 上限 / 格数 平摊
    local perIcon = row.iconHp
    if perIcon == nil then perIcon = max / count end
    local remaining = cur - (slot - 1) * perIcon
    local eps = 1e-6
    if remaining >= perIcon - eps then return row.spriteFull end
    if remaining > eps then return row.spriteHalf end
    return "MCFP_EMPTY"
end
-- 这一行是否从右往左填（只有配了 reverseKey 的行才可能反向）
function Bar.rowReverse(r)
    if type(r) ~= "table" or type(r.reverseKey) ~= "string" then return false end
    local s = Bar.settings or DEFAULTS
    return s[r.reverseKey] == true
end
-- 气泡破碎动画
-- hud_air_full 之后间隔 5 帧换成 hud_air_bursting，
-- 再间隔 10 帧换成 hud_air_empty；氧气走得慢，所以看上去是一个气泡
-- "裂开 → 浮走" 再消失，而不是整排同时变。
-- 每个图标各自记"开始破裂的帧号"（左往右第 index 个 → Bar.airBurst[index]）。
local AIR_BURST_HOLD = 5      -- 满气泡还要保持几帧
local AIR_BURST_FRAMES = 10   -- 破裂中那张图持续几帧
local function AirIconSprite(r, index, cur, max, count, frame, reverse)
    local perIcon = max / count
    if perIcon <= 0 then return r.spriteEmpty end
-- 反向排列时，屏幕右边的气泡对应编号 1（和饱食度一样从右边开始破）
    local slot = index
    if reverse == true then slot = count - index + 1 end
    local remaining = cur - (slot - 1) * perIcon
    local eps = 1e-6
    local burst = Bar.airBurst
    if burst == nil then
        burst = {}
        Bar.airBurst = burst
    end
    if remaining >= perIcon - eps then
-- 这个气泡是满的：清掉动画记录（回氧后重新开始）
        burst[index] = nil
        return r.spriteFull
    end
    if burst[index] == nil then burst[index] = frame end
    local age = frame - burst[index]
-- 破裂动画进行中：告诉 OnFrame 这帧要逐帧刷新，别按"每 2 帧"跳着走，
-- 否则 5 / 10 帧的节奏会被拉成 10 / 20 帧。
    if age < AIR_BURST_HOLD + AIR_BURST_FRAMES then Bar.airBursting = true end
    if age < AIR_BURST_HOLD then return r.spriteFull end
    if age < AIR_BURST_HOLD + AIR_BURST_FRAMES then return r.spriteHalf end
    return r.spriteEmpty
end
-- 伤害吸收排是否激活（决定多一行、护甲排是否上移）
Bar.absorbActive = false
-- 某一行的实际行号：吸收金心出现时护甲 0 / 金心 1 / 生命+饱食度 2；
-- 没有吸收时回到护甲 0 / 生命+饱食度 1。返回负数 = 这一行不显示。
function Bar.RowIndex(r)
    if type(r) ~= "table" then return 0 end
    if r.key == "absorb" then
        return Bar.absorbActive and 1 or -1
    end
    if r.row >= 1 then
        return Bar.absorbActive and (r.row + 1) or r.row
    end
    return r.row
end
-- 设置吸收排激活状态（Build / OnFrame 用）
function Bar.SetAbsorbActive(on)
    Bar.absorbActive = (on == true)
    return Bar.absorbActive
end
-- 构建 / 销毁
function Bar.Destroy()
    WithScreen(function()
        local count = Int(Bar.settings.icons, 10, 1, 40)
        for i = 1, #ROW do
            local r = ROW[i]
            for k = 1, count do
                DeleteOne(ROOT, r.prefix .. "BG_" .. k)
                DeleteOne("", r.prefix .. "BG_" .. k)
                DeleteOne(ROOT, r.prefix .. k)
                DeleteOne("", r.prefix .. k)
            end
        end
        DeleteOne("", ROOT)
        DeleteOne(ROOT, SAT_BG)
        DeleteOne(ROOT, SAT_FILL)
        DeleteOne("", SAT_BG)
        DeleteOne("", SAT_FILL)
    end)
    Bar.built = false
    Bar.actorId = nil
    Bar.lastSprite = {}
    Bar.lastAlpha = nil
    Bar.lastSatW = nil
    Bar.lastSatVisible = nil
    Bar.lastSatRev = nil
    Bar.lastShakeY = nil
    Bar.lastAirVisible = nil
    Bar.airBurst = {}
    Bar.lastAirShake = nil
    Bar.bgShown = nil
    Bar.iconBase = nil
    Bar.iconOff = nil
    Bar.satBase = nil
    if type(_G) == "table" and type(_G.MCFShake) == "table"
        and type(_G.MCFShake.HudReset) == "function" then
        MCF_Invoke(_G.MCFShake.HudReset)
    end
    return true
end
function Bar.Build(actor)
    local s = Bar.settings
    if s.enabled == false or actor == nil then
        Bar.Destroy()
        return false
    end
-- 行数按当前吸收点数定：Build 也可能由"换人 / 经验条变化"触发，
-- 不能只信上一次 OnFrame 留下的 Bar.absorbActive
    local preValues = ReadValues(actor)
    Bar.SetAbsorbActive((preValues.absorb or 0) > 0)
    Bar.Destroy()
    local count = Int(s.icons, 10, 1, 40)
    Bar.iconBase = {}
    Bar.iconOff = {}
    Bar.satBase = nil
    local ok = WithScreen(function()  -- 处理vitalsbar中的回调逻辑 ok为调用成功标记
        if type(AddSpriteControl) ~= "function" then return false end
        local g = HotbarGeom()
        local rowW = RowWidth(s, count)
        local width = g.width
-- 行数按实际行号算：有吸收金心时 = 3 行（护甲 / 金心 / 生命+饱食度）
        local rows = 1
        for i = 1, #ROW do
            local ri = Bar.RowIndex(ROW[i])
            if ri + 1 > rows then rows = ri + 1 end
        end
        local height = rows * s.rowPitch
-- 某一行的竖直偏移：底排（生命 + 饱食度）按 row1Drop 贴住快捷栏；
-- 金心排出现时整块按同一节距往上叠（多出来的每一排也吃同一个 row1Drop），
-- 这样三排之间间距一致、底排落点与没有金心时完全相同
        local absorbActive = Bar.absorbActive == true
        local function RowY(rowIdx)
            local drop = s.row1Drop or 0
            if absorbActive or rowIdx >= 1 then
                return rowIdx * s.rowPitch + drop
            end
            return rowIdx * s.rowPitch
        end
-- 根控件：透明底（MCFP_EMPTY），只为拿一个可定位的父控件
        local rootOk = MCF_Invoke(AddSpriteControl, "", ROOT, "MCFP_EMPTY",
            ANCHOR_TL, { x = width, y = height, z = 0 }, { x = 0, y = 0, z = 0 }, false)
        if not rootOk or not ExistsControl("", ROOT) then
-- 兜底：纯白 8x8（被上层图标盖住，看不见）
            MCF_Invoke(AddSpriteControl, "", ROOT, "MCF_GRID_TEX",
                ANCHOR_TL, { x = width, y = height, z = 0 }, { x = 0, y = 0, z = 0 }, false)
        end
        if not ExistsControl("", ROOT) then return false end
-- 定位：x 跟着快捷栏走（宽度一样，所以左边缘完全重合），
-- y 贴在快捷栏顶边上方的 gapAboveHotbar 处
        local xScript
        if s.x ~= nil then
            xScript = string.format("%.1f", s.x)
        elseif g.x ~= nil then
-- 快捷栏被配置成固定 x：直接用它，保证左边缘对齐
            xScript = string.format("%.1f", g.x)
        else
-- 和 hotbar.lua 完全同一条公式（引擎按真实分辨率求值）
            xScript = "(ScreenW-W)/2"
        end
        local yScript
        -- 起床战争：经验条贴在快捷栏正上方，状态条（生命 / 护甲）必须整体上移让位，
        -- 否则两者会叠在一起。其它模式 reserve = 0，位置保持原样。
        local reserve = BedWarsXpReserve()
        Bar.buildReserve = reserve
        if s.y ~= nil then
            yScript = string.format("%.1f", s.y - reserve)
        elseif g.y ~= nil then
-- 快捷栏固定 y：本块底边 = 快捷栏顶边 - 上抬量
            yScript = string.format("%.1f", g.y - s.gapAboveHotbar - reserve - height)
        else
            yScript = string.format("ScreenH-H-%.1f",
                g.bottomMargin + g.height + s.gapAboveHotbar + reserve)
        end
        ApplyLayout(ROOT, xScript, yScript)
-- 图标：每行各自定横向起点（左对齐 / 右对齐 / 居中）
-- 第 0 行（最上）= 护甲，最底行（贴快捷栏）= 生命 + 饱食度
        for i = 1, #ROW do
            local r = ROW[i]
            local rowIdx = Bar.RowIndex(r)
-- 行号为负 = 这一行当前不显示（吸收金心未激活）
            if rowIdx >= 0 then
            local y = RowY(rowIdx)
-- 对齐键缺失时按左对齐兜底，避免漏掉 leftShift 让整排往右偏
            local rowAlign = s[r.alignKey]
            if type(rowAlign) ~= "string" then rowAlign = "left" end
-- 左对齐的两排（护甲 / 生命）整体左移 leftShift：
-- edgeInset 决定"相对快捷栏边缘缩多少"，这里再叠加一个
-- 独立的左移量，右对齐的饱食度排不参与。
            local insetX = s.edgeInset
            if rowAlign == "left" then
                insetX = insetX - s.leftShift
                if insetX < -32 then insetX = -32 end
            end
            local baseX = RowOriginX(rowAlign, rowW, width, insetX)
            for k = 1, count do
                local x = baseX + (k - 1) * s.iconPitch
-- 两层结构：底层永远铺"空心"，上层盖"满/半"
                local bgName = r.prefix .. "BG_" .. k
                local fgName = r.prefix .. k
                if Bar.iconBase ~= nil then
                    Bar.iconBase[bgName] = { x = x, y = y, z = s.iconZ + 0.5 }
                    Bar.iconBase[fgName] = { x = x, y = y, z = s.iconZ }
                end
-- 底层：空心（金心排用红心同款空心做底衬，逐格显示 / 隐藏）
                local bgSprite = r.spriteEmpty
                if type(r.bgSprite) == "string" then bgSprite = r.bgSprite end
                local okBg = MCF_Invoke(AddSpriteControl, ROOT, bgName, bgSprite,
                    ANCHOR_TL, { x = s.iconSize, y = s.iconSize, z = 0 },
                    { x = x, y = y, z = s.iconZ + 0.5 }, false)
                if not okBg or not ExistsControl(ROOT, bgName) then
                    MCF_Invoke(AddSpriteControl, ROOT, bgName, "MCFP_EMPTY",
                        ANCHOR_TL, { x = s.iconSize, y = s.iconSize, z = 0 },
                        { x = x, y = y, z = s.iconZ + 0.5 }, false)
                end
-- 金心排的底衬默认全关，等 Refresh 按"还剩几颗金心"逐格打开
                if r.maskBg == true and type(ShowControl) == "function" then
                    MCF_Invoke(ShowControl, ROOT, bgName, false)
                end
-- 上层：满/半/透明
                local okFg = MCF_Invoke(AddSpriteControl, ROOT, fgName, "MCFP_EMPTY",
                    ANCHOR_TL, { x = s.iconSize, y = s.iconSize, z = 0 },
                    { x = x, y = y, z = s.iconZ }, false)
                if not okFg or not ExistsControl(ROOT, fgName) then
                    MCF_Invoke(AddSpriteControl, ROOT, fgName, "MCFP_EMPTY",
                        ANCHOR_TL, { x = s.iconSize, y = s.iconSize, z = 0 },
                        { x = x, y = y, z = s.iconZ }, false)
                end
            end
            end
        end
-- 饱腹条：饱食度那一行图标正上方的一条细金条
-- 底轨深灰、填充金色；宽度随 saturation / satMax 缩放
        if s.saturationBar ~= false then
            local insetSat = s.edgeInset
            if s.hungerAlign == "left" then
                insetSat = insetSat - s.leftShift
                if insetSat < -32 then insetSat = -32 end
            end
            local satX = RowOriginX(s.hungerAlign, rowW, width, insetSat)
            local satH = math.max(1, s.satBarHeight)
-- 饱腹条贴着"饱食度那一行"的上沿：行号 / 落点跟着同一套 RowY 走
            local hungerIdx = 1
            for hi = 1, #ROW do
                if ROW[hi].key == "hunger" then hungerIdx = Bar.RowIndex(ROW[hi]) end
            end
            local satY = RowY(hungerIdx) - s.satBarGap - satH
            MCF_Invoke(AddSpriteControl, ROOT, SAT_BG, "MCF_GRID_TEX", ANCHOR_TL,
                { x = rowW, y = satH, z = 0 },
                { x = satX, y = satY, z = s.iconZ + 0.4 }, false)
            MCF_Invoke(AddSpriteControl, ROOT, SAT_FILL, "MCF_GRID_TEX", ANCHOR_TL,
                { x = rowW, y = satH, z = 0 },
                { x = satX, y = satY, z = s.iconZ + 0.3 }, false)
            if type(SetControlColour) == "function" then
                MCF_Invoke(SetControlColour, ROOT, SAT_BG, MakeColour(18, 18, 22, 170))
                MCF_Invoke(SetControlColour, ROOT, SAT_FILL, MakeColour(255, 200, 60, 235))
            end
            Bar.satBase = { x = satX, y = satY, z = s.iconZ + 0.3, w = rowW }
        end
        return true
    end)
    if not ok or not ExistsControl("", ROOT) then
        SubLog("build failed (root control missing)")
        Bar.Destroy()
        return false
    end
    Bar.built = true
    Bar.actorId = actor.id
    Bar.lastSprite = {}
    Bar.lastAlpha = nil
    Bar.lastSatW = nil
    Bar.lastSatVisible = nil
    Bar.lastSatRev = nil
    Bar.lastAirVisible = nil
    Bar.airBurst = {}
    Bar.lastAirShake = nil
    Bar.bgShown = {}
    Bar.Refresh(actor, true)
-- 重建一次就写一行，正常一局只会出现一两次；同一条文案去重后不会刷屏
    SubLog(string.format("built: %d icons per row, %dpx", count, s.iconSize))
    return true
end
-- 本片声明的共用依赖，供后续分片取用
__MCF_SCOPE.P = P
__MCF_SCOPE.Bar = Bar
__MCF_SCOPE.ROOT = ROOT
__MCF_SCOPE.ROW = ROW
__MCF_SCOPE.DEFAULTS = DEFAULTS
__MCF_SCOPE.SAT_BG = SAT_BG
__MCF_SCOPE.SAT_FILL = SAT_FILL
__MCF_SCOPE.SubLog = SubLog
__MCF_SCOPE.Num = Num
__MCF_SCOPE.Int = Int
__MCF_SCOPE.WithScreen = WithScreen
__MCF_SCOPE.ExistsControl = ExistsControl
__MCF_SCOPE.SetSprite = SetSprite
__MCF_SCOPE.BedWarsXpReserve = BedWarsXpReserve
__MCF_SCOPE.ReadValues = ReadValues
__MCF_SCOPE.RowIndex = Bar.RowIndex
__MCF_SCOPE.IconState = IconState
__MCF_SCOPE.AirIconSprite = AirIconSprite
