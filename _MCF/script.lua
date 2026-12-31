-- 按依赖顺序装配功能脚本；局部依赖显式保存在本机模块上下文。
dofile("scripts/forts.lua")
dofile(path .. "/sid.lua")
MCFModules = MCFModules or {} -- 本机代码依赖，不写入共同 data
MCFModules.core_entry = {} -- 本模块原有文件级局部变量
local SID = MCF_SID -- 当前主包路径
-- 附魔遮罩特效根路径：由 _MCF_enchant 装载时用自己真实的脚本根上报。
-- 工坊订阅版里 _MCF 自己解析 "_mcf_enchant" 可能先拿到本地兜底路径，
-- 而特效文件只在附魔模组目录下 —— 让附魔模组自报最可靠（本地 / 工坊编号通用）。
local mcfGlintRootFromMod = nil
function mcf_glint_set_root(root)
    if type(root) ~= "string" or root == "" then return false end
-- 统一成引擎资源路径：_MCF_enchant 传来的是它装载期的 path（可能带反斜杠），
-- 这里只做格式归一，保留实际目录层级（工坊的 ../../../workshop/... 也原样保留）。
    root = string.gsub(root, "\\", "/")
    root = string.gsub(root, "/+$", "")
    if string.sub(root, -4) == ".lua" then
        root = string.gsub(root, "/[^/]+%.lua$", "")
    end
    if root == "" then return false end
    mcfGlintRootFromMod = root
    return true
end
function mcf_glint_root()
    return mcfGlintRootFromMod
end
SID.Load("script/01_bootstrap.lua")
SID.Load("script/02_world_api.lua")
SID.Load("script/03_input_api.lua")
SID.Load("script/05_dim_api.lua")
SID.Load("script/06_structure_api.lua")
SID.Load("script/07_blueprint_api.lua")
-- 临时复活点：右键床登记的跨端事件入口
-- 引擎只认根 script.lua 里的全局函数，所以这个入口必须留在这里。
-- params = "pid|team|col|row|serial"，所有端（含本机）在同一共同帧写 data.mcfBedSpawns
function MCF_BedSpawn(params)
    if type(Blocks) ~= "table" or type(Blocks.BedSpawn) ~= "table" then return false end
    if type(Blocks.BedSpawn.OnEvent) ~= "function" then return false end
    local ok, applied = MCF_Invoke(Blocks.BedSpawn.OnEvent, params)
    return ok and applied == true
end
-- 黑夜调试光开关：所有端（含发起者）在同一共同帧写 data.mcfNightLights，
-- params = "pid|on|serial"（on: 1 开 / 0 关；serial = 发起端世界序号）。
function MCF_NightLight(params)
    if type(MCFNight) ~= "table" or type(MCFNight.OnLightEvent) ~= "function" then return false end
    local ok, applied = MCF_Invoke(MCFNight.OnLightEvent, params)
    return ok and applied == true
end
-- 黑夜调试跳时广播：所有端（含发起者）在同一共同帧写 data.mcfNightDebugOffset，
-- params = "offsetMilli|targetHour|serial"
function MCF_NightDebug(params)
    if type(MCFNight) ~= "table" or type(MCFNight.OnDebugEvent) ~= "function" then return false end
    local ok, applied = MCF_Invoke(MCFNight.OnDebugEvent, params)
    return ok and applied == true
end
-- 跳过投票预设：所有端在同一共同帧写 data，params 是预设 id
function MCF_PresetSkip(params)
    if type(Grid) ~= "table" or type(Grid.Preset) ~= "table" then return false end
    if type(Grid.Preset.Apply) ~= "function" then return false end
    local ok, applied = MCF_Invoke(Grid.Preset.Apply, params)
    return ok and applied == true
end
-- 传送门使用事件入口（根脚本包装）：实现放在 script/07，事件名必须在这里可见
function MCF_PortalUse(params)
    if type(MCF_PortalUse_Impl) ~= "function" then
        if type(Grid) == "table" and type(Grid.Utils) == "table"
            and type(Grid.Utils.LogBoth) == "function" then
            MCF_Invoke(Grid.Utils.LogBoth,
                "[MCF.Blueprint] event MCF_PortalUse impl missing params=" .. tostring(params))
        end
        return false
    end
    return MCF_PortalUse_Impl(params)
end
-- 门户成形 / 拆除对账事件入口（根脚本包装）：实现放在 script/07
function MCF_PortalSync(params)
    if type(MCF_PortalSync_Impl) ~= "function" then
        if type(Grid) == "table" and type(Grid.Utils) == "table"
            and type(Grid.Utils.LogBoth) == "function" then
            MCF_Invoke(Grid.Utils.LogBoth,
                "[MCF.Blueprint] event MCF_PortalSync impl missing params=" .. tostring(params))
        end
        return false
    end
    return MCF_PortalSync_Impl(params)
end
-- 自然村民交互事件入口（根脚本包装）：实现放在 scripts/mobs/villager.lua
function MCF_VillagerOpen(params)
    if type(MCFVillagers) ~= "table" or type(MCFVillagers.OnOpen) ~= "function" then return false end
    local ok, applied = MCF_Invoke(MCFVillagers.OnOpen, params)
    return ok and applied == true
end
function MCF_VillagerClose(params)
    if type(MCFVillagers) ~= "table" or type(MCFVillagers.OnClose) ~= "function" then return false end
    local ok, applied = MCF_Invoke(MCFVillagers.OnClose, params)
    return ok and applied == true
end
function MCF_VillagerBuy(params)
    if type(MCFVillagers) ~= "table" or type(MCFVillagers.OnBuy) ~= "function" then return false end
    local ok, applied = MCF_Invoke(MCFVillagers.OnBuy, params)
    return ok and applied == true
end
-- 村民交易音效广播（本机预检失败 / 其它端事件）：全端在玩家位置播放
function MCF_VillagerSound(params)
    if type(MCFVillagers) ~= "table" or type(MCFVillagers.OnSound) ~= "function" then return false end
    local ok, applied = MCF_Invoke(MCFVillagers.OnSound, params)
    return ok and applied == true
end
-- 环境动物 / 怪物音效广播（挤奶 / 下蛋等一次性事件）：全端按同一 token 去重播放
function MCF_EntitySound(params)
    if type(Grid) ~= "table" or type(Grid.Sound) ~= "table"
        or type(Grid.Sound.OnEntitySound) ~= "function" then return false end
    local ok, applied = MCF_Invoke(Grid.Sound.OnEntitySound, params)
    return ok and applied == true
end
-- 手动生成动物共同事件入口：params = "dim|x|y"。引擎只认根脚本的全局函数，
-- 实现放在 scripts/mobs/animals.lua。
function MCF_SpawnAnimal(params)
    if type(MCFAnimals) ~= "table" or type(MCFAnimals.OnSpawnEvent) ~= "function" then return false end
    local ok, applied = MCF_Invoke(MCFAnimals.OnSpawnEvent, params)
    return ok and applied == true
end
-- 生物受击共同事件入口：params = "mob_id|伤害|击退方向"。
-- 扣血写在共同 data 上，各端读同一份记录，所以不会互相打脸也不会重复结算。
function MCF_MobHit(params)
    if type(MCFMob) ~= "table" or type(MCFMob.OnHitEvent) ~= "function" then return false end
    local ok, applied = MCF_Invoke(MCFMob.OnHitEvent, params)
    return ok and applied == true
end
-- 怪物手动生成共同事件入口：params = "维度|世界x|世界y"（Y 键只发落点）。
-- 与动物分开一个事件名，避免两套生成的载荷格式互相干扰。
function MCF_SpawnMonster(params)
    if type(MCFMonsters) ~= "table" or type(MCFMonsters.OnSpawnEvent) ~= "function" then return false end
    local ok, applied = MCF_Invoke(MCFMonsters.OnSpawnEvent, params)
    return ok and applied == true
end
-- 血月筑城刷怪共同事件入口：params = "kind|x|y|hpMulx1000|wave|kit|tool"
function MCF_BmSpawn(params)
    if type(Grid) ~= "table" or type(Grid.Bloodmoon) ~= "table"
        or type(Grid.Bloodmoon.OnSpawnEvent) ~= "function" then return false end
    local ok, applied = MCF_Invoke(Grid.Bloodmoon.OnSpawnEvent, params)
    return ok and applied == true
end
-- 血月筑城补给站购买共同事件入口：params = "shopId|pid"
function MCF_BmBuy(params)
    if type(Grid) ~= "table" or type(Grid.Bloodmoon) ~= "table"
        or type(Grid.Bloodmoon.OnBuyEvent) ~= "function" then return false end
    local ok, applied = MCF_Invoke(Grid.Bloodmoon.OnBuyEvent, params)
    return ok and applied == true
end
-- 血月筑城单格拆墙共同事件入口：params = "col|row|mobId|unlock|frame|stamp|typeId"
function MCF_BmBlockHit(params)
    if type(Grid) ~= "table" or type(Grid.Bloodmoon) ~= "table"
        or type(Grid.Bloodmoon.OnBlockHitEvent) ~= "function" then return false end
    local ok, applied = MCF_Invoke(Grid.Bloodmoon.OnBlockHitEvent, params)
    return ok and applied == true
end
-- 血月筑城范围拆墙兼容入口：params = "c1,r1;c2,r2|dmg"（仅兼容协议，当前无发送方）
function MCF_BmBlockSlam(params)
    if type(Grid) ~= "table" or type(Grid.Bloodmoon) ~= "table"
        or type(Grid.Bloodmoon.OnBlockSlamEvent) ~= "function" then return false end
    local ok, applied = MCF_Invoke(Grid.Bloodmoon.OnBlockSlamEvent, params)
    return ok and applied == true
end
-- 血月筑城垫方块共同事件入口：params = "col|row|blockName|mobId|tower|frame|stamp"
function MCF_BmBlockPlace(params)
    if type(Grid) ~= "table" or type(Grid.Bloodmoon) ~= "table"
        or type(Grid.Bloodmoon.OnBlockPlaceEvent) ~= "function" then return false end
    local ok, applied = MCF_Invoke(Grid.Bloodmoon.OnBlockPlaceEvent, params)
    return ok and applied == true
end
-- 血月筑城僵尸放置点燃 TNT 共同事件入口：params = "col|row|mobId|frame|stamp"
function MCF_BmTntPlace(params)
    if type(Grid) ~= "table" or type(Grid.Bloodmoon) ~= "table"
        or type(Grid.Bloodmoon.OnTntPlaceEvent) ~= "function" then return false end
    local ok, applied = MCF_Invoke(Grid.Bloodmoon.OnTntPlaceEvent, params)
    return ok and applied == true
end
-- 血月筑城僵尸拾取方块共同事件入口：params = "mobId"
function MCF_BmItemPickup(params)
    if type(Grid) ~= "table" or type(Grid.Bloodmoon) ~= "table"
        or type(Grid.Bloodmoon.OnItemPickupEvent) ~= "function" then return false end
    local ok, applied = MCF_Invoke(Grid.Bloodmoon.OnItemPickupEvent, params)
    return ok and applied == true
end
-- 血月筑城调试共同事件入口：params = "gold|phase|bloodmoon|clear|boss|max"
function MCF_BmDebug(params)
    if type(Grid) ~= "table" or type(Grid.Bloodmoon) ~= "table"
        or type(Grid.Bloodmoon.OnDebugEvent) ~= "function" then return false end
    local ok, applied = MCF_Invoke(Grid.Bloodmoon.OnDebugEvent, params)
    return ok and applied == true
end
-- 起床战争风暴陷阱吹飞共同事件：params = "pid|kx|ky|speed|lift"
function MCF_BW_TrapBlow(params)
    if type(Grid) ~= "table" or type(Grid.BedWarsTraps) ~= "table"
        or type(Grid.BedWarsTraps.OnBlowEvent) ~= "function" then return false end
    local ok, applied = MCF_Invoke(Grid.BedWarsTraps.OnBlowEvent, params)
    return ok and applied == true
end
-- 自然结构落成回调（_MCF_world 经 CallScript 调）：参数是 houses 表
function mcf_villagers_house(spec)
    if type(MCFVillagers) ~= "table" or type(MCFVillagers.OnHouseSpec) ~= "function" then return false end
    local ok, applied = MCF_Invoke(MCFVillagers.OnHouseSpec, spec)
    return ok and applied == true
end
-- 药水饮用共同事件：params = "pid|seq|slot|item|scale"
-- 引擎只认根脚本里的全局函数，所以入口必须留在这里；实现放在 modules/potions。
function MCF_PotionDrink(params)
    if type(MCFPotions) ~= "table" or type(MCFPotions.OnDrink) ~= "function" then return false end
    local ok, applied = MCF_Invoke(MCFPotions.OnDrink, params)
    return ok and applied == true
end
-- 牛奶饮用共同事件：params = "pid|seq|slot"；共同扣奶桶、返空桶并清空全部 BUFF
function MCF_MilkDrink(params)
    if type(MCFMilk) ~= "table" or type(MCFMilk.OnDrink) ~= "function" then return false end
    local ok, applied = MCF_Invoke(MCFMilk.OnDrink, params)
    return ok and applied == true
end
-- 药水落点共同事件：params = "pid|base|kind|x|y|frame"
function MCF_PotionImpact(params)
    if type(MCFPotions) ~= "table" or type(MCFPotions.OnImpact) ~= "function" then return false end
    local ok, applied = MCF_Invoke(MCFPotions.OnImpact, params)
    return ok and applied == true
end
-- 玻璃瓶装水音效广播：params = "pid"。水方块不变，没有方块编辑事件可搭，
-- 所以由装水端发一次，各端在共同帧按同一份玩家坐标各播一声。
function MCF_BottleFill(params)
    if type(Grid) ~= "table" or type(Grid.Sound) ~= "table" then return false end
    if type(Grid.Sound.BottleFillAtPid) ~= "function" then return false end
    local pid = tonumber(tostring(params or ""):match("^(%d+)$"))
    if pid == nil or pid <= 0 then return false end
    local ok, played = MCF_Invoke(Grid.Sound.BottleFillAtPid, pid)
    return ok and played == true
end
-- 附魔台成功音效广播：params = "pid"。settleEnchantment 只在发起端执行，
-- 其他客户端不会走到那段结算代码，所以必须由发起端发共同事件，各端各播一次。
function MCF_EnchantSuccess(params)
    if type(Grid) ~= "table" or type(Grid.Sound) ~= "table" then return false end
    if type(Grid.Sound.EnchantAtPid) ~= "function" then return false end
    local pid = tonumber(tostring(params or ""):match("^(%d+)$"))
    if pid == nil or pid <= 0 then return false end
    local ok, played = MCF_Invoke(Grid.Sound.EnchantAtPid, pid)
    return ok and played == true
end
-- 铁砧成功音效广播：params = "dim|col|row"，按铁砧所在格播放。
function MCF_AnvilSuccess(params)
    if type(Grid) ~= "table" or type(Grid.Sound) ~= "table" then return false end
    if type(Grid.Sound.AnvilUseAt) ~= "function" then return false end
    local d, c, r = tostring(params or ""):match("^(%-?%d+)|(%-?%d+)|(%-?%d+)$")
    if d == nil or c == nil or r == nil then return false end
    local ok, played = MCF_Invoke(Grid.Sound.AnvilUseAt,
        tonumber(d), tonumber(c), tonumber(r))
    return ok and played == true
end
-- 沙子 / 铁砧下落（旧包）：params = "dim|col|row|name"（逐格移动，2026-12-04 起停用）
-- 保留入口只为兼容旧客户端 / 旧存档里排队的包：新模型不逐格搬方块，直接忽略。
function MCF_GravityMove(params)
    if type(Grid) ~= "table" or type(Grid.Gravity) ~= "table" then return false end
    if type(Grid.Gravity.OnMove) ~= "function" then return false end
    local ok, applied = MCF_Invoke(Grid.Gravity.OnMove, params)
    return ok and applied == true
end
-- 沙子 / 铁砧落地（旧包）：params = "dim|col|row|fall|name"，只保留落地音效
function MCF_GravityLand(params)
    if type(Grid) ~= "table" or type(Grid.Gravity) ~= "table" then return false end
    if type(Grid.Gravity.OnLand) ~= "function" then return false end
    local ok, applied = MCF_Invoke(Grid.Gravity.OnLand, params)
    return ok and applied == true
end
-- 沙子 / 铁砧开始下落（新包）：params = "id|dim|col|row|name"
-- 各端建一张跟随贴图并摘掉起点格（房间广播，toSelf=false）
function MCF_GravityBegin(params)
    if type(Grid) ~= "table" or type(Grid.Gravity) ~= "table" then return false end
    if type(Grid.Gravity.OnBegin) ~= "function" then return false end
    local ok, applied = MCF_Invoke(Grid.Gravity.OnBegin, params)
    return ok and applied == true
end
-- 沙子 / 铁砧落地结算（新包）：params = "id|dim|col|startRow|endRow|name|fall|hitPid"
-- 全端按同一个 endRow 静默写入 + 命中名单掩埋 / 扣血
function MCF_GravitySettle(params)
    if type(Grid) ~= "table" or type(Grid.Gravity) ~= "table" then return false end
    if type(Grid.Gravity.OnSettle) ~= "function" then return false end
    local ok, applied = MCF_Invoke(Grid.Gravity.OnSettle, params)
    return ok and applied == true
end
-- 酿造台格子同步：载荷 = "col|row|slot|count|item|extra|client"
-- 引擎只认根脚本里的全局函数，所以入口必须留在这里；真正的应用在世界侧，
-- 经一个 CallScript 转交（data.mcfBrewing 在世界侧那份 data 上）。
-- 进度与 active 不在包内：各端按同一份共同帧自己推进。
MCFBrewPending = MCFBrewPending or {}
-- 交给世界侧应用；失败就留队列，由物理帧重试（嵌套调用期可能整条丢掉）
local function BrewPush(params)
    if type(params) ~= "string" or params == "" then return false end
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then
        return false
    end
    local ok, applied = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), -1,
        "mcf_functions_brew_apply", { params }, nil)
    return ok and applied == true
end
function MCF_BrewSet(params)
    if type(params) ~= "string" or params == "" then return false end
    if BrewPush(params) then return true end
    MCFBrewPending[#MCFBrewPending + 1] = params
    return false
end
-- 物理帧排空待应用的格子同步；积压过多就整批丢弃，避免队头堵死
function MCF_BrewPump(frame)
    local n = #MCFBrewPending
    if n == 0 then return 0 end
    local list = MCFBrewPending
    MCFBrewPending = {}
    local sent = 0
    local i
    for i = 1, #list do
        if not BrewPush(list[i]) then
            MCFBrewPending[#MCFBrewPending + 1] = list[i]
        else
            sent = sent + 1
        end
    end
    if #MCFBrewPending > 64 then
        MCFBrewPending = {}
        if type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF.Brew] backlog dropped")
        end
    end
    return sent
end
-- 熔炉槽位同步：载荷 = "col|row|slot|count|item|dur|client"
-- 与酿造台同一条链路（根脚本收事件 -> CallScript 转世界侧应用）。
-- 需求 2026-12-04：放料 / 熔炼 / 取出一律广播；每次改动三格全发（绝对值），
-- 重复覆盖允许，漏发不允许 —— 收端按绝对值幂等覆盖，多发只是多一次同值写入。
MCFFurnacePending = MCFFurnacePending or {}
local function FurnacePush(params)
    if type(params) ~= "string" or params == "" then return false end
    if type(MCF_CallScript) ~= "function" or type(MCF_Target) ~= "function" then
        return false
    end
    local ok, applied = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), -1,
        "mcf_functions_furnace_apply", { params }, nil)
    return ok and applied == true
end
function MCF_FurnaceSlotSet(params)
    if type(params) ~= "string" or params == "" then return false end
    if FurnacePush(params) then return true end
    MCFFurnacePending[#MCFFurnacePending + 1] = params
    return false
end
function MCF_FurnacePump(frame)
    local n = #MCFFurnacePending
    if n == 0 then return 0 end
    local list = MCFFurnacePending
    MCFFurnacePending = {}
    local sent = 0
    local i
    for i = 1, #list do
        if FurnacePush(list[i]) then
            sent = sent + 1
        else
            MCFFurnacePending[#MCFFurnacePending + 1] = list[i]
        end
    end
    if #MCFFurnacePending > 128 then
        MCFFurnacePending = {}
        if type(LogToFile) == "function" then
            MCF_Invoke(LogToFile, "[MCF.Furnace] backlog dropped")
        end
    end
    return sent
end
-- _MSF 设置回调：框架按 CallScript(根脚本, "MCF_MSFOnSetting", { payload }) 调这里。
-- 只把值落到本机透视模块（纯表现），不写共同 data。
function MCF_MSFOnSetting(payload)
    if type(MCF_MSF) ~= "table" or type(MCF_MSF.OnSetting) ~= "function" then
        return { ok = false }
    end
    local ok, result = MCF_Invoke(MCF_MSF.OnSetting, payload)
    if ok and type(result) == "table" then return result end
    return { ok = false }
end
-- 插住的箭被捡走（需求 2026-12-13：箭矢靠近后可以回收）
-- params = "id|x|y|dim"（射弹 id + 整数世界坐标 + 维度）；旧 "x|y|dim" 也兼容。
-- 物品由**箭主人那一端**用 mcf_players_give 发（自带序号广播），这里各端
-- 负责把同一支箭的共同记录和插箭贴图收掉。
-- 引擎只认根脚本里的全局函数，所以入口必须留在这里；实现放在
-- scripts/ranged/08_stuck.lua（SE.OnTaken）。
function MCF_StuckArrowTaken(params)
    if type(MCFModules) ~= "table" or type(MCFModules.ranged) ~= "table" then
        return false
    end
    local S = MCFModules.ranged.Stuck
    if type(S) ~= "table" or type(S.OnTaken) ~= "function" then return false end
    local ok, applied = MCF_Invoke(S.OnTaken, params)
    return ok and applied == true
end
