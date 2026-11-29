-- potions/05_module.lua —— 模块装配与生命周期
-- 对外暴露 MCFPotions：
--   MCFPotions.OnDrink / OnImpact   跨端事件入口（根 script.lua 转发）
--   MCFPotions.Update(frame)        物理帧推进（由 actors_entry 的 Dispatch 调）
--   MCFPotions.HudEntries(rec)      HUD 列表数据源
local __MCF_SCOPE = MCFModules.potions
local PT = __MCF_SCOPE.Potions
local M = {}
-- 外壳表也放进模块上下文：08_brew_ui.lua 要把 OnControlActivated 挂到 MCFPotions 上
-- （actors_entry 的 Dispatch 派发的是 MCFPotions 这张表，不是 PT 那个子表），
-- 而 M 在本文件里是 local，不导出的话后面几个文件根本拿不到它。
__MCF_SCOPE.Module = M
-- 全局名在这里落地：script.lua 装载本文件之前已把 MCFPotions 清成 nil，
-- 配置表保存在 MCF_PotionsConfig / __MCF_SCOPE.Config 里不受影响。
MCFPotions = M
M.Items = PT
M.version = "0.1.0"
-- 一次性装配的完成标记：射弹注册要等 scripts/ranged.lua 装载，
-- item.use 绑定要等物品表就绪，两者都在物理帧里按次重试后落定。
local doneProjectiles = false
local doneBinds = false
local doneBrew = false
local triesProjectiles = 0
local triesBinds = 0
local triesBrew = 0
-- 初始化：注册 BUFF 条目（其余步骤留给物理帧）
function M.Load()
-- 每次进入（开局 / 重进 / 回放定位）都作废残留的读条：旧局按住的读条
-- 起点帧已失效，带到新局里会在第一帧被结算，凭空消耗一瓶药水
    if type(PT.ResetDrinkHold) == "function" then PT.ResetDrinkHold() end
    local n = PT.RegisterBuffs()
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.Potions] buffs=" .. tostring(n))
-- 装载期打印生效的饮用参数：配置只在引擎启动时读一次，这行日志
-- 用来区分"配置文件改了但引擎没重启"和"代码路径算错"
        local cfgSeconds = tonumber(__MCF_SCOPE.Config and __MCF_SCOPE.Config.DrinkHoldSeconds) or 2
        local cfgCooldown = tonumber(__MCF_SCOPE.Config and __MCF_SCOPE.Config.DrinkCooldownSeconds) or 0
        MCF_Invoke(LogToFile, "[MCF.Potions] drink hold=" .. tostring(cfgSeconds)
            .. "s cooldown=" .. tostring(cfgCooldown) .. "s")
    end
    return true
end
-- 物理帧推进：先补一次性装配，再结算持续状态
function M.Update(frame)
    local f = math.floor(tonumber(frame) or 0)
    if not doneProjectiles then
        if PT.RegisterProjectiles() > 0 then
            doneProjectiles = true
        else
            triesProjectiles = triesProjectiles + 1
-- 200 帧（8 秒）后放弃：ranged 缺席时投掷药水静默失效，饮用不受影响
            if triesProjectiles > 200 then doneProjectiles = true end
        end
    end
    if not doneBinds then
        if PT.BindUse() > 0 then
            doneBinds = true
        else
            triesBinds = triesBinds + 1
-- 不再"50 帧后永久放弃"：改成 2000 帧（80 秒）内一直重试。
-- 原来 50 帧就置 doneBinds=true，物品表要是晚一点就绪，
-- item.use 就再也绑不上，表现是"右键喝不了药水"且没有任何日志。
            if triesBinds > 2000 then
                doneBinds = true
                if type(LogToFile) == "function" then
                    MCF_Invoke(LogToFile,
                        "[MCF.Potions] item.use bind gave up after "
                        .. tostring(triesBinds) .. " frames")
                end
            end
        end
    end
-- 酿造配方登记已停用：药水改为只能在酿造台上酿（见 07_brew_station.lua）。
-- 这里保留 doneBrew 只是为了兼容旧调用顺序，不再往合成表里塞任何药水配方。
    if not doneBrew then
        -- 酿造台右键绑定：MCFRegistry 可能晚于本模块就绪，前 50 帧内重试
        if type(PT.BindBrewStation) == "function" and PT.BindBrewStation() > 0 then
            doneBrew = true
        else
            triesBrew = triesBrew + 1
            if triesBrew > 50 then doneBrew = true end
        end
    end
    if f <= 0 then return 0 end
-- 酿造台推进已移交世界侧（_MCF_world 的 station/85_brew.lua）：
-- 方块状态属于世界，世界侧的物理帧节拍与熔炉同一条路，不会因玩家模块的
-- 派发时序漏帧。这里不再重复推进 —— 两处都推会让进度翻倍。
-- 面板动画也全部读世界侧的查询结果（PT.BrewStateOf）。
    if type(PT.BrewStep) == "function" then
        MCF_Invoke(PT.BrewStep, f)
    end
-- 喝药长按读条：到点由它调 PT.UsePotionNow 结算
    if type(PT.DrinkHoldStep) == "function" then
        MCF_Invoke(PT.DrinkHoldStep, f)
    end
    local stepped = PT.Step(f)
-- 物理帧这边只做句柄回收：射弹消失 / 切维度后特效要跟着走
    if type(PT.Fx) == "table" and type(PT.Fx.Update) == "function" then
        MCF_Invoke(PT.Fx.Update, f)
    end
    return stepped
end
-- 显示帧：投掷药水的飞行环绕 + 玩家身上的药水螺旋（纯本机表现，不参与物理与结算）
function M.OnUpdate(timeDelta)
    if type(PT.Fx) ~= "table" then return false end
    local ok = false
    if type(PT.Fx.Step) == "function" then
        ok = MCF_Invoke(PT.Fx.Step, timeDelta) == true
    end
-- 螺旋跟射弹系统分开推进：射弹关闭（ranged 缺席）时 BUFF 表现照旧
    if type(PT.Fx.StepPlayers) == "function" then
        MCF_Invoke(PT.Fx.StepPlayers, timeDelta)
    end
    return ok
end
-- 事件入口
function M.OnDrink(params)
    return PT.OnDrink(params)
end
function M.OnImpact(params)
    return PT.OnImpact(params)
end
-- HUD 数据源
function M.HudEntries(rec, frame)
    return PT.HudEntries(rec, frame)
end
-- 通道查询：vitals / 渲染层现查
M.HasWaterBreathing = PT.HasWaterBreathing
M.HasSlowFalling = PT.HasSlowFalling
M.HasNightVision = PT.HasNightVision
M.HasInvisibility = PT.HasInvisibility
M.FallSpeedScale = PT.FallSpeedScale
M.AlphaFor = PT.AlphaFor
-- 酿造面板开关状态 / 关闭：JEI 与 E 键都要用（E 键走 06_lifecycle 的背包分支）
M.BrewIsOpen = function() return PT.BrewIsOpen() end
M.BrewClose = function() return PT.BrewClose() end
-- 喝药读条：松手 / 面板打开时由 input.lua 与面板路径直接取消
M.DrinkHoldCancel = function() return PT.DrinkHoldCancel() end
M.DrinkHoldState = function() return PT.DrinkHoldState() end
-- 换局：清掉本机冷却与残留特效句柄
function M.OnRestart()
    if type(PT.ResetLocalCooldowns) == "function" then PT.ResetLocalCooldowns() end
    if type(PT.ResetThrowCooldowns) == "function" then PT.ResetThrowCooldowns() end
    if type(PT.ResetDrinkHold) == "function" then PT.ResetDrinkHold() end
    if type(PT.Fx) == "table" and type(PT.Fx.Clear) == "function" then
        MCF_Invoke(PT.Fx.Clear)
    end
    if type(PT.Fx) == "table" and type(PT.Fx.ClearPlayers) == "function" then
        MCF_Invoke(PT.Fx.ClearPlayers)
    end
    return true
end
