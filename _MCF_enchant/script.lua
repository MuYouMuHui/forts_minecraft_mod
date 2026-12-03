-- [[MCF_enchant]] 附魔拓展模组根入口。
-- 引擎只认根 script.lua 里的全局函数（事件回调、跨模组调用入口都必须在顶层定义），
-- 具体实现放在 scripts/ 下，这里只做转发与生命周期装配。
-- 附魔台 / 铁砧的**界面与交互**在 _MCF_world 的功能站框架里（station/87_ench.lua），
-- 与箱子 / 熔炉 / 酿造台共用同一份光标、Shift、拖动、双击、数字键、Q、悬停与提示框实现。
-- 本模组只负责：物品与方块注册、词条表、三叉戟、经验球。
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
-- 读到的表挂到全局，界面侧（_MCF_world 的 87_ench.lua）也从这里取设备参数。
local okEnch, enchCfg = MCF_Invoke(dofile, SID.Join("config/enchants.lua"))
if okEnch and type(enchCfg) == "table" then _G.MCF_ENCHANT_CONFIG = enchCfg end
-- 按依赖顺序装配：桥 -> 注册。状态机与界面已整体迁到功能站框架。
SID.Load("scripts/01_bridge.lua")
SID.Load("scripts/02_register.lua")
-- 把本模组真实根路径报给核心：附魔遮罩（glint）特效文件全在 effects/ 下，
-- 由本模组自报可以避开"核心解析 _mcf_enchant 时先拿到本地兜底路径"的问题，
-- 工坊编号安装（目录名是数字）与本地文件夹开发两种形态都能直接拼出特效路径。
local function PublishGlintRoot()
    if type(MCF_Target) ~= "function" or type(MCF_CallScript) ~= "function" then
        return false
    end
    local target = MCF_Target("_mcf")
    if type(target) ~= "string" or target == "" then return false end
-- 装载早期 _MCF 可能还没探通，MCF_Target 会先给本地兜底路径；工坊编号形态下
-- 只认引擎探通（ping/static）的核心实例，等帧 1/5/20... 重探后再报。
    if SID.IsWorkshopId == true then
        local how = type(MCF_TargetHow) == "function" and MCF_TargetHow("_mcf") or nil
        if how ~= "ping" and how ~= "static" then return false end
    end
-- 报给核心的是**特效文件系统根**（不是 CallScript 的 mods/<id> 脚本名）：
-- 工坊编号形态下 SID.ModPath 就是 ../../../workshop/content/410900/<id>，
-- 与 _MCF 自己生成护甲特效的根路径同一口径，SpawnEffectEx 才能找到文件。
    local root = SID.ModPath
    if type(root) ~= "string" or root == "" then return false end
    local ok, res = MCF_Invoke(MCF_CallScript, target, -1,
        "mcf_glint_set_root", { root }, false)
    return ok and res == true
end
local glintRootReady = false
PublishGlintRoot()
-- 装配结果自检（缺件只记一行，不在运行期反复报错）
if type(MCFE) ~= "table" or type(MCFE.Bridge) ~= "table" then
    Diag("bridge module missing, aborted")
    return
end
-- ===== 跨模组调用入口 =====
-- 设备类型查询：功能站框架没认出来时由这里兜底（方块名 -> 界面类型）。
-- 正常路径是 _MCF_world 的 mcf_functions_station_kind 先命中它自己注册的映射。
function mcf_enchant_rules() -- 世界包读取同一套附魔台与铁砧配置
    local cfg = MCFE.Register.Config()
    if not cfg then return nil end
    return { Table = cfg.Table, Anvil = cfg.Anvil }
end
function mcf_enchant_station_kind(name)
    if name == "enchanting_table" then return "enchant_table" end
    if name == "anvil" then return "anvil" end
    return nil
end
-- 设备被挖掉：物品散落由功能站框架处理（station/87_ench.lua 的 EnchOnBroken），
-- 这里保留同名入口只为兼容旧调用点，实际转给 world。
function mcf_enchant_block_broken(name, col, row, dropSeed)
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then
        return false
    end
    local ok, n = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), -1,
        "mcf_functions_on_block_broken", { name, col, row, dropSeed }, nil)
    return ok and tonumber(n) ~= nil
end
-- 三叉戟忠诚回收：payload = "pid|dur|enchPack"（把飞回的三叉戟交还主人背包）
-- 这条与界面无关，仍由本模组自己在共同事件里做。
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
    -- 耐久不能留空：跨脚本参数按连续数组 unpack，中间缺一段会把后面的附魔包
    -- 整段截掉 —— 飞回来的三叉戟就会变成一把干净的三叉戟。缺省按配置满耐久。
    if dur == nil then dur = math.floor(tonumber(t.durability) or 0) end
    return MCFE.Bridge.GiveEnchanted(pid, item, 1, dur, ench) == true
end
-- 探针：别的模组（以及本家族的 MCF_Target）用 CallScript 调一下就知道本脚本已加载
function mcf_ping()
    return true
end
-- ===== 生命周期 =====
function Load(gameStart)
    Diag("load: " .. tostring(SID.Folder) .. " root=" .. tostring(SID.ModPath)
        .. " target=" .. tostring(MCF_Target("_mcf")) .. "(" .. tostring(MCF_TargetHow("_mcf")) .. ")")
    -- 装载期目标可能还没探通：每个新局再报一次，保证遮罩特效根始终是真实路径
    PublishGlintRoot()
end
function Update(frame)
    if type(frame) == "number" then
        MCF_TargetRewarm(frame)
        if glintRootReady ~= true and (frame == 1 or frame == 5 or frame == 20
            or frame == 60 or frame == 150 or frame == 400) then
            glintRootReady = PublishGlintRoot()
        end
        MCFE.Bridge.SetFrame(frame)
    end
    if type(data) ~= "table" then return end
    MCFE.Register.Step(frame)
    MCFE.Bridge.FlushEvents()
end
function OnUpdate(timeDelta)
    -- 本模组不再持有任何界面控件，显示帧没有要做的事
    return
end
function OnKey(key, down)
    -- 界面按键全部由功能站框架处理（它已经能看到附魔台 / 铁砧面板）
    return false
end
function OnRestart()
    MCFE.Register.Reset()
    MCFE.Bridge.ResetEvents()
end
function Cleanup()
    MCFE.Register.Reset()
    MCFE.Bridge.ResetEvents()
end
