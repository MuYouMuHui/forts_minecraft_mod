-- scripts/vote/maskvote.lua —— 空间遮罩：应用器 + 模式强制规则 + 自愈重推
-- 与 protection.lua / respawn.lua / deathdrop.lua 同构：投票逻辑在
-- scripts/vote/detail.lua，本文件只保留"把结算出的开关真正生效"这条链路：
-- · Apply(enabled)：写 data.mcfMaskEnabled（共同值），并推给本机 Blocks.Mask；
-- · Update(frame)：饥饿游戏强制关闭（需求硬规则）+ 本机状态自愈重推；
-- · Reset()：新一局回到配置默认值。
-- 需求：
-- 1) 生存对抗新增详情投票项：是否开启空间遮罩（开启 / 关闭）；
-- 2) 饥饿游戏必须关闭空间遮罩（不受投票影响）。
-- 同步说明（不涉及共享战斗状态）：
-- · 空间遮罩只改本机的假方块贴图与控件，不碰伤害 / 射弹 / 装置 / 资源，
-- 因此各端各自渲染自己的世界即可；
-- · 但**决策值**必须一致：data.mcfMaskEnabled 是共同 data，各端读同一份，
-- 所以房主与客户端看到的世界完全相同；
-- · 本文件不读任何本机输入 / 本地随机 / 实例本地数据，只读共同 data 与配置。
Grid = Grid or {}
Grid.MaskVote = Grid.MaskVote or {}
local MV = Grid.MaskVote  -- 空间遮罩应用器
-- 物理帧率：自愈重推的节流基准（Forts 固定 25 帧/秒）
local FPS = 25
-- 重推间隔（秒）：推送失败后至少隔这么久再试，避免每帧刷
local RETRY_SECONDS = 5
-- 已成功推给本机 Blocks.Mask 的值：nil = 还没推过（首帧必推）
local pushedEnabled = nil
-- 上次尝试推送的物理帧：推送失败后按 RETRY_SECONDS 节流
local lastPushFrame = nil
-- 统一的双方言日志出口：本文件比 utils.lua 晚装载，但仍然 type 兜底
local function LogBoth(en)
    if type(Util) == "table" and type(Util.LogBoth) == "function" then
        MCF_Invoke(Util.LogBoth, en)
    end
end
-- 取本机遮罩模块（模组装载顺序不同也不会崩）
local function BlocksMask()
    if type(Blocks) ~= "table" then return nil end
    local mask = Blocks.Mask
    if type(mask) ~= "table" then return nil end
    return mask
end
-- 配置里的默认值（写错类型时按"开启"处理，保持旧观感）
local function ConfigDefault()
    if type(Blocks) == "table" and type(Blocks.config) == "table" then
        if Blocks.config.MaskDefaultEnabled == false then return false end
    end
    return true
end
-- 对外查询
function MV.Default()  -- 本局没有任何结算结果时用哪个值
    return ConfigDefault()
end
function MV.Mode()  -- 本局生效的开关（共同值；没有就回落到配置默认）
-- ★ 这里**不能**写成 `type(data)=="table" and data.mcfMaskEnabled or nil`：
-- Lua 的 and/or 惯用法在值为 false 时会掉进 or 分支，
-- “投了关闭”会被读成 nil，再被当成“没投过”而回落到默认开启 ——
-- 表现就是"投票选关闭，遮罩却一直开着"。必须显式判断。
    if type(data) == "table" then
        local value = data.mcfMaskEnabled
        if value == true then return true end
        if value == false then return false end
    end
    return MV.Default()
end
-- 本局模式 id：优先走模式层（唯一入口），模块缺失时退回共同 data 的字段
function MV.CurrentMode()
    if type(Grid) == "table" and type(Grid.Mode) == "table"
        and type(Grid.Mode.Current) == "function" then
        local ok, mode = MCF_Invoke(Grid.Mode.Current)
        if ok and type(mode) == "string" then return mode end
    end
    if type(data) == "table" and type(data.mcfMode) == "string" then return data.mcfMode end
    return nil
end
-- 需求硬规则的唯一撤销口：Mode.config.Hunger.SpaceMask = true 时允许饥饿游戏开启遮罩
function MV.HungerForcedOff()
    if type(Mode) ~= "table" or type(Mode.config) ~= "table" then return true end
    local hunger = Mode.config.Hunger
    if type(hunger) ~= "table" then return true end
    return hunger.SpaceMask ~= true
end
-- 推送
function MV.Push(enabled)  -- 把开关推给本机遮罩模块（纯表现层，不跨脚本）
    local mask = BlocksMask()
    if mask == nil or type(mask.SetEnabled) ~= "function" then return false end
    local ok, ret = MCF_Invoke(mask.SetEnabled, enabled ~= false)
    if not ok then return false end
    return ret ~= false
end
-- 应用器
function MV.Apply(value)  -- 把结算结果写成共同生效值（共同帧调用）
    data = data or {}
    local enabled = true
    if value == false then
        enabled = false
    elseif value ~= true then
-- 投票没结算（模块缺失 / 通道异常 / 详情轮被跳过时的旧存档）：用配置默认值
        enabled = MV.Default()
    end
    data.mcfMaskEnabled = enabled
    if MV.Push(enabled) then pushedEnabled = enabled end
    if enabled then
        LogBoth("space mask applied: on")
    else
        LogBoth("space mask applied: off")
    end
    return true
end
-- 新一局 / 判图：回到配置默认值（不保留上一局的投票结果）
function MV.Reset()
    pushedEnabled = nil
    lastPushFrame = nil
    data = data or {}
    data.mcfMaskEnabled = nil
    local want = MV.Default()
    if MV.Push(want) then pushedEnabled = want end
    return true
end
-- 本机遮罩模块当前真正处于什么状态：拿不到就返回 nil（当作"不知道"）
local function LocalState()
    local mask = BlocksMask()
    if mask == nil then return nil end
    if mask.enabled == true then return true end
    if mask.enabled == false then return false end
    return nil
end
-- 物理帧
function MV.Update(frame)  -- 物理帧：饥饿强制关闭 + 本机状态自愈重推
    frame = math.floor(tonumber(frame) or 0)
-- ① 模式硬规则：饥饿游戏必须关闭空间遮罩。
-- 不依赖投票是否结算、也不依赖 PrepareMode 是否跑过（投票链路异常时它不会跑），
-- 每帧核对一次共同值，谁写错了都拉回 false。
    if MV.CurrentMode() == "hunger" and MV.HungerForcedOff() then
        if type(data) ~= "table" or data.mcfMaskEnabled ~= false then
            MV.Apply(false)
            lastPushFrame = frame
            return
        end
    end
-- ② 自愈：共同值与本机实际状态不一致就重推。
-- 判据必须包含**本机真正处于什么状态**（LocalState），不能只看"我上次推过什么"：
-- 中途加入的端、模块晚装载、或别处直接调了 SetEnabled 时，
-- pushedEnabled 还是旧值，只看它就会漏掉真正的错位。
-- （历史上正是这个漏洞让"投了关闭"在某些路径上被重新打开。）
    local want = MV.Mode()
    local have = LocalState()
    local fresh = (pushedEnabled == want) and (have == nil or have == want)
    if fresh then return end
    local last = tonumber(lastPushFrame)
    if last ~= nil and frame - last < FPS * RETRY_SECONDS then return end
    lastPushFrame = frame
    if MV.Push(want) then pushedEnabled = want end
end
