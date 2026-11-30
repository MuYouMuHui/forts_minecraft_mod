-- [[MCF_enchant]] 附魔拓展模组根入口。
-- 引擎只认根 script.lua 里的全局函数（事件回调、跨模组调用入口都必须在顶层定义），
-- 具体实现放在 scripts/ 下，这里只做转发与生命周期装配。
dofile("scripts/forts.lua")
-- 路径层：与 _MCF 家族逐字一致的 sid.lua（跨模组目标解析在这里）
dofile(path .. "/sid.lua")
local SID = MCF_SID
-- 日志：优先写 log.txt；编辑器 / 离线环境没有日志接口时静默，绝不抛错
local function Diag(text)
    local line = "[MCF.Enchant] " .. tostring(text)
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        local ok = MCF_Invoke(MCFLog.Write, "", line, true)
        if ok then return end
    end
    if type(LogToFile) == "function" then
        pcall(LogToFile, line)
        return
    end
    if type(Log) == "function" then pcall(Log, line) end
end
-- 配置文件必须在本文件的顶层直接 dofile：引擎只允许"最外层脚本的装载期"
-- 调 dofile，再往下的嵌套（SID.Load 里的 dofile、Update / 回调里）都会被拒。
-- 读到的表挂到全局，后面装载的 scripts/* 直接取用。
local okEnch, enchCfg = MCF_Invoke(dofile, SID.Join("config/enchants.lua"))
if okEnch and type(enchCfg) == "table" then _G.MCF_ENCHANT_CONFIG = enchCfg end
local okUi, uiCfg = MCF_Invoke(dofile, SID.Join("config/ui.lua"))
if okUi and type(uiCfg) == "table" then _G.MCF_ENCHANT_UI = uiCfg end
-- 按依赖顺序装配：桥 -> 注册 -> 状态机 -> 面板
SID.Load("scripts/01_bridge.lua")
SID.Load("scripts/02_register.lua")
SID.Load("scripts/03_station.lua")
SID.Load("scripts/04_panel.lua")
-- 装配结果自检（缺件只记一行，不在运行期反复报错）
if type(MCFE) ~= "table" or type(MCFE.Bridge) ~= "table" then
    Diag("bridge module missing, aborted")
    return
end
-- ===== 跨模组调用入口（_MCF 的挖矿链按名调用）=====
-- 设备类型查询：返回 "enchant_table" / "anvil" / nil（书架没有界面）
function mcf_enchant_station_kind(name)
    if name == "enchanting_table" then return "enchant_table" end
    if name == "anvil" then return "anvil" end
    return nil
end
-- 开面板：坐标来自右键的方块格。
-- ★ 只登记请求，真正的控件建立放到本脚本的物理帧（P.FlushPending）：
--   这两个入口是在 _MCF 的右键回调链里被 CallScript 调到的，在回调里
--   AddSpriteControl 会被引擎丢弃 —— 日志表现是 ok=true 但 opened=false，
--   右键完全没有反应。_MCF_world 的 mcf_functions_open_* 用的是同一套延迟口径
--   （ST.RequestOpenAt 只记账，ST.ProcessPending 在物理帧里真建）。
function mcf_enchant_open_table(col, row)
    if type(MCFE.Panel) ~= "table" or type(MCFE.Panel.RequestOpen) ~= "function" then
        return false
    end
    local ok, queued = pcall(MCFE.Panel.RequestOpen, "table", col, row)
    return ok and queued == true
end
function mcf_enchant_open_anvil(col, row)
    if type(MCFE.Panel) ~= "table" or type(MCFE.Panel.RequestOpen) ~= "function" then
        return false
    end
    local ok, queued = pcall(MCFE.Panel.RequestOpen, "anvil", col, row)
    return ok and queued == true
end
-- 设备被挖掉：格内物品散落到地上（共同事件入口，由 _MCF 破坏链转发）
function mcf_enchant_block_broken(name, col, row, dropSeed)
    if type(MCFE.Station) ~= "table" then return false end
    local ok, done = pcall(MCFE.Station.BlockBroken, name, col, row, dropSeed)
    return ok and done == true
end
-- ===== 共同事件入口（各端同一物理帧执行同名函数）=====
-- payload 都不带客户端号：每个事件都是"绝对值覆盖"，各端重复执行结果一致。
-- 台面格写入：payload = "col|row|stack"（stack 空串 = 清格）。
-- stack 自身含 |（item|count|dur|ench），所以第三段取到行尾。
function MCF_EnchantTableSet(params)
    if type(params) ~= "string" then return false end
    local colS, rowS, stack = params:match("^([%-%d]+)|([%-%d]+)|(.*)$")
    if colS == nil then return false end
    local S = MCFE.Station
    local rec = S.TableState(colS, rowS, true)
    if rec == nil then return false end
    rec.item = S.UnpackStack(stack)
    rec.shelves = S.CountShelves(rec.col, rec.row)
    rec.serial = math.floor(tonumber(rec.serial) or 0) + 1
    rec.offers = (rec.item ~= nil) and S.BuildOffers(rec) or nil
    return true
end
-- 台面青金石写入：payload = "col|row|lapis"
function MCF_EnchantTableLapis(params)
    if type(params) ~= "string" then return false end
    local colS, rowS, countS = params:match("^([%-%d]+)|([%-%d]+)|([%-%d]+)$")
    if colS == nil then return false end
    local rec = MCFE.Station.TableState(colS, rowS, true)
    if rec == nil then return false end
    rec.lapis = math.max(0, math.floor(tonumber(countS) or 0))
    return true
end
-- 开台面：payload = "col|row|pid"（建记录 / 记主人 / 重算书架与档位）
function MCF_EnchantTableOpen(params)
    if type(params) ~= "string" then return false end
    local colS, rowS, pidS = params:match("^([%-%d]+)|([%-%d]+)|([%-%d]+)$")
    if colS == nil then return false end
    local ok, done = pcall(MCFE.Station.OpenTable, colS, rowS, pidS)
    return ok and done == true
end
-- 开铁砧：payload = "col|row|pid"
function MCF_EnchantAnvilOpen(params)
    if type(params) ~= "string" then return false end
    local colS, rowS, pidS = params:match("^([%-%d]+)|([%-%d]+)|([%-%d]+)$")
    if colS == nil then return false end
    local ok, done = pcall(MCFE.Station.OpenAnvil, colS, rowS, pidS)
    return ok and done == true
end
-- 确认附魔：payload = "col|row|pid|option"
function MCF_EnchantTableApply(params)
    if type(params) ~= "string" then return false end
    local colS, rowS, pidS, optS = params:match("^([%-%d]+)|([%-%d]+)|([%-%d]+)|([%-%d]+)$")
    if colS == nil then return false end
    local ok, done = pcall(MCFE.Station.ApplyTable, colS, rowS, pidS, optS)
    return ok and done == true
end
-- 关台面：payload = "col|row"（把台面物品交回主人背包后清记录）
function MCF_EnchantTableClose(params)
    if type(params) ~= "string" then return false end
    local colS, rowS = params:match("^([%-%d]+)|([%-%d]+)$")
    if colS == nil then return false end
    local S = MCFE.Station
    local rec = S.TableState(colS, rowS, false)
    if rec == nil then return false end
    S.ReturnAndClear(rec, "table")
    return true
end
-- 铁砧格写入：payload = "col|row|side|stack"
function MCF_EnchantAnvilSet(params)
    if type(params) ~= "string" then return false end
    local colS, rowS, side, stack = params:match("^([%-%d]+)|([%-%d]+)|(%a+)|(.*)$")
    if colS == nil then return false end
    if side ~= "left" and side ~= "right" then return false end
    local S = MCFE.Station
    local rec = S.AnvilState(colS, rowS, true)
    if rec == nil then return false end
    rec[side] = S.UnpackStack(stack)
    return true
end
-- 取出铁砧结果：payload = "col|row|pid"
function MCF_EnchantAnvilTake(params)
    if type(params) ~= "string" then return false end
    local colS, rowS, pidS = params:match("^([%-%d]+)|([%-%d]+)|([%-%d]+)$")
    if colS == nil then return false end
    local ok, done = pcall(MCFE.Station.TakeAnvil, colS, rowS, pidS)
    return ok and done == true
end
-- 关铁砧：payload = "col|row"
function MCF_EnchantAnvilClose(params)
    if type(params) ~= "string" then return false end
    local colS, rowS = params:match("^([%-%d]+)|([%-%d]+)$")
    if colS == nil then return false end
    local S = MCFE.Station
    local rec = S.AnvilState(colS, rowS, false)
    if rec == nil then return false end
    S.ReturnAndClear(rec, "anvil")
    return true
end
-- 设备被挖掉散落：走上面那个 CallScript 入口（破坏发生在共同事件内，
-- SendScriptEvent 在这层上下文里会被丢弃，所以不另开同名事件）。
-- 三叉戟忠诚回收：payload = "pid|dur|enchPack"（把飞回的三叉戟交还主人背包）
function MCF_EnchantTridentReturn(params)
    if type(params) ~= "string" then return false end
    local pidS, durS, pack = params:match("^([%-%d]+)|([%-%d]*)|([^|]*)$")
    local pid = tonumber(pidS)
    if pid == nil or pid <= 0 then return false end
    local dur = tonumber(durS)
    if dur ~= nil then dur = math.floor(dur) end
    local ench = nil
    if type(pack) == "string" and pack ~= "" and type(MCF_ENCH) == "table"
        and type(MCF_ENCH.Unpack) == "function" then
        ench = MCF_ENCH.Unpack(pack)
    end
    local cfg = MCFE.Register.Config()
    local t = (type(cfg) == "table" and type(cfg.Trident) == "table") and cfg.Trident or {}
    local item = type(t.item) == "string" and t.item or "trident"
    return MCFE.Bridge.GiveEnchanted(pid, item, 1, dur, ench) == true
end
-- 探针：别的模组（以及本家族的 MCF_Target）用 CallScript 调一下就知道本脚本已加载
function mcf_ping()
    return true
end
-- ===== 生命周期 =====
function Load(gameStart)
    Diag("load: " .. tostring(SID.Folder) .. " target="
        .. tostring(MCF_Target("_mcf")) .. "(" .. tostring(MCF_TargetHow("_mcf")) .. ")")
end
function Update(frame)
    if type(frame) == "number" then
        MCF_TargetRewarm(frame)
        MCFE.Bridge.SetFrame(frame)
    end
    if type(data) ~= "table" then return end
-- 同步结构只允许在 update 首帧建立（其余时机只读）
    MCFE.Station.OnFirstUpdate()
    MCFE.Register.Step(frame)
    MCFE.Bridge.FlushEvents()
-- 设备被挖时记下的待散落物品：物理帧上下文干净，生成才可靠
    MCFE.Station.FlushPending()
-- 右键登记的面板打开请求：在物理帧里才真正建控件（回调里建会被引擎丢弃）
    MCFE.Panel.FlushPending()
-- 面板镜像只在物理帧读共同 data（显示帧只画镜像）
    MCFE.Panel.Pull()
end
function OnUpdate(timeDelta)
    if type(data) ~= "table" then return end
    MCFE.Panel.OnFrame()
end
function OnKey(key, down)
    if type(IsConsoleActive) == "function" then
        local ok, active = pcall(IsConsoleActive)
        if ok and active == true then return false end
    end
    return MCFE.Panel.OnKey(key, down)
end
function OnRestart()
    MCFE.Panel.Destroy()
    MCFE.Station.ResetLocal()
    MCFE.Register.Reset()
    MCFE.Bridge.ResetEvents()
end
function Cleanup()
    MCFE.Panel.Destroy()
    MCFE.Station.ResetLocal()
    MCFE.Bridge.ResetEvents()
end
