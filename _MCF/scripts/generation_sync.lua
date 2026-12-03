-- 生成阶段的纯数据检查点 保留已缓存地形 分列进度和世界朝向
Grid.GenerationSync = {}  -- 世界生成与重连恢复接口
local G = Grid.GenerationSync  -- 当前生成持久化模块
-- ★ 空岛布局（Terrain.Source.islands）必须一起存：
-- 重进 / 中途加入时地形是从 data 直接导入的，GenerateSkyIslands 不会再跑一遍，
-- S.islands 就会是 nil —— 于是 Grid.BedWars.Islands() 空，
-- SpawnPointFor 返回 nil，复活点回落到"按地图 X 轴百分比分区"的
-- 生存对抗通用公式（用户实机反馈：退出重进后再死亡复活在生存对抗的位置）。
-- islands 是纯数据（列区间 / 顶格 / 深度 / 逐列地表行），可安全序列化。
local sourceFields = { "mode", "waveStyle", "seed", "active", "captured", "runs", "islands", "minCol", "maxCol", "skyStep", "stepRow", "topMin", "topMax", "depthAvg", "cellCount", "captureState", "generated", "boundTop", "boundBottom" }  -- 地形源的可序列化字段
local sampleFields = { "done", "grassByCol", "defaultGrassId", "cells", "skyStep", "rockDepth", "scanned", "fillDone", "fillTotal", "topRow", "bottomRow", "deferred", "fillStarted", "fillState", "bedrockPlaced", "caveCarved" }  -- 铺块进度和共同方向
local apiFields = { "commitDone", "biomeSeed", "grassWaitFrames", "grassGaveUp", "grassFallbackLogged", "snapshotFrame", "worldTrusted" }  -- 生成阶段的共同控制字段
G.restored = false  -- 本机是否完成检查点恢复
G.exportRevision = nil  -- 本机上次导出分阶段方块表的版本
local function Capture(target, names)  -- 提取指定的纯数据字段 不保存函数 协程和本地时间
    local out = {}  -- 当前检查点字段集合
    for index = 1, #names do  -- 固定字段顺序
        local name = names[index]  -- 当前字段名
        out[name] = target[name]
    end
    return out
end
local function Restore(target, values, names)  -- 用存档恢复原模块字段 保留已经加载的函数
    for index = 1, #names do  -- 固定字段顺序
        local name = names[index]  -- 当前字段名
        target[name] = values and values[name] or nil
        if values and values[name] == false then target[name] = false end
    end
end
function G.Save(frame)  -- 仅在共同物理帧保存生成进度 本地显示帧不能调用
    if not Grid.Grid.IsReady() then return end
    local state = data.mcfGeneration or {}  -- 共同生成检查点
    data.mcfGeneration = state
    state.serial = Grid.Api.WorldSerial()
    state.frame = frame
    state.source = Capture(Terrain.Source, sourceFields)
    state.sample = Capture(Terrain.Sample, sampleFields)
    state.api = Capture(Grid.Api, apiFields)
    state.oreDone = Ore.Generate.done == true
    state.oreSalt = Ore.salt
    state.grassReady = Grid.BiomeBridge.grassReady == true
    state.complete = Terrain.Sample.done == true and Ore.Generate.done == true
    if state.complete then
        state.blocks = nil
    elseif G.exportRevision ~= Blocks.revision then
        state.blocks = Blocks.ExportTerrain()
        G.exportRevision = Blocks.revision
    end
end
function G.Restore()  -- 进入和回放定位后恢复当前阶段 不重新投票
    local state = data.mcfGeneration  -- 引擎恢复的共同检查点
    if type(state) ~= "table" or state.serial ~= Grid.Api.WorldSerial() then return false end
    if not Grid.Grid.TryBuild() then return false end
    if state.complete then
        if not Grid.Api.RestoreTerrain() then return false end
-- ★ 主世界还原成功后必须补还原扩展维度（下界 / 末地）：本函数稍后会置
-- Grid.Api.terrainRestored = true，03_restore 里"还原成功再补维度"的分支因此
-- 永远不会再跑。漏掉这一步时，重进端进下界只剩从方块改动表重放的传送门框
-- 等编辑方块（日志表现 blocks=65），整片下界岩丢失，玩家落地即掉虚空。
-- 与 03_restore.lua 还原分支保持同一套调用：各维度独立成败，失败留给生成器。
        if type(Grid.Api.RestoreDims) == "function" then
            MCF_Invoke(Grid.Api.RestoreDims)
        end
    elseif state.blocks and not Blocks.ImportTerrain(state.blocks) then
        return false
    end
    Restore(Terrain.Source, state.source, sourceFields)
    Restore(Terrain.Sample, state.sample, sampleFields)
    Restore(Grid.Api, state.api, apiFields)
-- 档里可能就是错的方向，恢复后会被 generation_sync 一路放大成整图翻转。
-- 这里把两个字段收紧到合法值域；非法就地重算，绝不信任存档里的方向。
    local skyStep = tonumber(Terrain.Sample.skyStep)
    if skyStep ~= 1 and skyStep ~= -1 then
        local cells = Terrain.Sample.cells
        local recomputed = -1
        if type(Terrain.Sample.ComputeSkyStep) == "function" and type(cells) == "table" then
            recomputed = tonumber(Terrain.Sample.ComputeSkyStep(cells)) or -1
        end
        if recomputed ~= 1 and recomputed ~= -1 then recomputed = -1 end
        Terrain.Sample.skyStep = recomputed
-- 存档缺字段属于"就地修好"的常规兼容，不是故障：只写 log.txt，不上屏标红
        if Grid.Utils ~= nil and type(Grid.Utils.LogFile) == "function" then
            Grid.Utils.LogFile("skyStep in save was " .. tostring(skyStep)
                .. " -> recomputed as " .. tostring(recomputed))
        end
        skyStep = recomputed
    end
    local stepRow = tonumber(Terrain.Source.stepRow)
    if stepRow ~= 1 and stepRow ~= -1 then
        Terrain.Source.stepRow = -skyStep
    elseif stepRow ~= -skyStep then
-- 两个字段互相矛盾：以 skyStep 为准（StepFor 的唯一正确关系是 stepRow = -skyStep）
        Terrain.Source.stepRow = -skyStep
    end
    Terrain.Sample.co = nil
    Ore.Generate.co = nil
    Ore.Generate.done = state.oreDone == true
    Ore.SetSalt(state.oreSalt or 0)
    Grid.BiomeBridge.grassReady = state.grassReady == true
    Grid.Api.terrainRestored = true
-- 地形来自 data（回放定位 / 重进）：采样闸门据此跳过一切引擎地形采样
    Grid.Api.terrainFromData = true
    Grid.Api.lateJoinPending = false
    Grid.Api.lateJoinDone = true
    Grid.Api.lastFrame = tonumber(state.frame)
    Grid.Api.snapshotRevision = Blocks.revision
    G.exportRevision = Blocks.revision
    G.restored = true
    return true
end
local oldLoad = Load  -- 根脚本原有进入入口
-- 每次进入都恢复必要的本地运行对象，共同状态不重置。
-- ★ 进入帧号只原样转发（框架的诊断日志要用），**不再拿它做任何判定**：
--   它是本机发散值。有没有生成检查点、本局是不是新局，留给第一次物理 Update
--   去问框架的本局标记（Grid.Api.EnsureBattle / IsNewBattle）。
function Load(gameStart, entryFrame)
    G.restored = false
    G.exportRevision = nil
    G.missingChecked = false
    oldLoad(gameStart, entryFrame)
    if type(data) == "table" and type(data.mcfGeneration) == "table" then G.Restore() end
end
local oldUpdate = Update  -- 根脚本原有物理帧入口
function Update(frame)  -- 在物理帧完整推进之后保存可恢复状态
    if not G.restored and type(data) == "table"
        and type(data.mcfGeneration) == "table" and not G.Restore() then return end
-- ★ 无检查点旧档：绝不重跑生成。判据改成本局标记（框架的 data.mcfBattle）：
--   · fresh = true  → 真是新局，照常走生成流水线
--   · fresh = false → 已有对局但没有检查点（旧版本存档 / 检查点丢失）：
--     直接置与 G.Restore 同款的闸门，让 StepGeneration 的既有闸门
--     （terrainFromData / lateJoin）把采样 / 矿石 / 波形整体跳过 ——
--     这些流水线一旦重跑会从共享流里抽走成百上千笔随机数，重进必被判 desync。
    if G.missingChecked ~= true then
        G.missingChecked = true
        if type(data) ~= "table" or type(data.mcfGeneration) ~= "table" then
            if type(Grid.Api) == "table" and type(Grid.Api.EnsureBattle) == "function" then
                MCF_Invoke(Grid.Api.EnsureBattle, frame)
            end
            if type(Grid.Api) == "table" and Grid.Api.IsNewBattle() ~= true then
                Grid.Api.terrainFromData = true
                Grid.Api.lateJoin = true
                if Grid.Utils ~= nil and type(Grid.Utils.LogFile) == "function" then
                    MCF_Invoke(Grid.Utils.LogFile,
                        "[MCF] generation save missing on rejoin: skip regen (battle marker says existing)")
                end
            end
        end
    end
    oldUpdate(frame)
    G.restored = true
    G.Save(frame)
end
local oldSeek = OnSeek  -- 原有回放定位事件
function OnSeek()  -- 回放跳转使用引擎还原的数据重建本地地图缓存
    if type(oldSeek) == "function" then oldSeek() end
    G.restored = false
    G.exportRevision = nil
    G.Restore()
end
local oldRestart = OnRestart  -- 真正重新开始战斗的入口
function OnRestart()  -- 新局清理上一局检查点 然后执行正常初始化
    data.mcfGeneration = nil
    data.mcfTerrainClear = nil
    data.mcfBlockActions = nil
    data.mcfBlockDropSequence = nil
    data.mcfVote = nil
    G.restored = false
    G.exportRevision = nil
    G.missingChecked = false
    if type(oldRestart) == "function" then oldRestart() end
end
function Ore.Generate.Start()  -- 矿石生成整批完成 不保存无法序列化的协程中间状态
    Ore.Generate.co = nil
    return false
end
