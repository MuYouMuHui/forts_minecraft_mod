-- scripts/rand_pool.lua —— 共享随机池（重进安全的中期随机源）
-- ★ 为什么需要它（world dump 实证：desyncs/desync-139 20261114_122856）：
-- 引擎在玩家重进时【不会】恢复确定性随机流状态 —— 重进端的第一笔抽取值
-- 不在房主的历史记录里，流种子完全不同；而引擎又把随机流状态纳入 desync
-- 判定（两端仅随机流记录不同、游戏数据完全一致也会被判失步）。
-- 实测时间线：房主在 915 帧接受重进，930 帧重进端首次抽流即分叉，932 帧被判 desync。
-- ★ 因此：开局阶段（Load，所有在座端共享同一条流）一次性把整池从 API 随机函数
-- GetRandomFloat 抽满，存进 data（引擎重进时随 data 一并恢复）；游戏进行中的
-- 共享随机一律按 data 里的游标取池，不再触碰 GetRandom* 共享流 ——
-- 重进端与各端读同一份池与游标，天然一致，且不产生任何共享流抽取。
-- 池值来源是 API 文档内的 GetRandomFloat（项目规则：随机必须来自 API 随机函数，
-- 不允许哈希/手写伪随机序列）；池按游标环形复用，取尽后从头再取（各骰独立，复用无碍）。
MCFRandPool = MCFRandPool or {}
local P = MCFRandPool
P.SIZE = 1024

-- 池初始化：只在池不存在且 allowDraw ~= false 时抽取。
-- ★ allowDraw 必须来自"Update frame==1 为开局、>1 为游戏已开始"的判据
-- （Load 的 entryFrame <= 1）：开局阶段所有在座端共享同一条随机流，抽取次序一致；
-- 重进端（frame>1）data 理应已恢复池——若因旧存档缺失也**绝不补抽**，
-- 否则重进端当场多出上千笔流抽取必被判 desync（补抽改为确定性 0.5 降级）。
function P.Ensure(desc, allowDraw)
    if type(data) ~= "table" then return false end
    local d = data.mcfRandPool
    if type(d) == "table" and type(d.values) == "table"
        and #d.values >= P.SIZE then return true end
    if allowDraw == false then return false end
    if type(GetRandomFloat) ~= "function" then return false end
    local values = {}
    for i = 1, P.SIZE do
        local ok, v = MCF_Invoke(GetRandomFloat, 0, 1,
            tostring(desc or "mcf rand pool init"))
        if ok and type(v) == "number" and v == v then
            if v < 0 then v = 0 end
            if v > 1 then v = 1 end
            values[i] = v
        else
            values[i] = 0.5
        end
    end
    data.mcfRandPool = { values = values, idx = 0 }
    return true
end

-- 取一个 0~1：按 data 里的游标环形前进。
-- 全端在相同事件/相同帧取相同次数 → 游标一致 → 取值一致；
-- 重进端从 data 恢复的游标继续，与各端保持一致，且不产生任何共享流抽取。
function P.Take()
    if type(data) ~= "table" then return 0.5 end
    local d = data.mcfRandPool
    if type(d) ~= "table" or type(d.values) ~= "table" or #d.values == 0 then
-- ★ 池缺失时绝不补抽（补抽会在重进端产生一次性上千笔流抽取，必被判 desync）：
-- 两端都缺池时统一确定性降级为 0.5，各端一致不分叉。
        return 0.5
    end
    d.idx = (math.floor(tonumber(d.idx) or 0) + 1) % #d.values
    return d.values[d.idx + 1]
end

-- 取一个 [lo, hi] 整数（两端都含）
function P.TakeInt(lo, hi)
    lo = math.floor(tonumber(lo) or 0)
    hi = math.floor(tonumber(hi) or lo)
    if hi < lo then hi = lo end
    if hi == lo then return lo end
    local n = lo + math.floor(P.Take() * (hi - lo + 1))
    if n > hi then n = hi end
    if n < lo then n = lo end
    return n
end
