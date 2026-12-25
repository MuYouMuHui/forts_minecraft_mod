-- scripts/mode/bloodmoon/07_block_ops.lua —— 僵尸单格拆方块（共同事件同步）+ 放置/拾取 + 白天保护
-- 规则：
--   · 白天 prep / dusk 阶段方块受保护（僵尸不会拆；拆墙进度保留）
--   · 每个方块累计伤害记在 data.mcfBloodmoon.wallHp["col,row"]
--   · 结算端只发一次 MCF_BmBlockHit，各端在同一次共同事件里扣同一份血；
--     血量归零时各端立即从权威方块表移除该格并按原版掉落表生成掉落，怪物垫的方块队友不拆
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon
-- 白天保护：只有 night / bloodmoon 阶段才允许拆
function B.IsBlockProtected()
    local st = B.Shared(false)
    if st == nil then return true end
    return not (st.phase == "night" or st.phase == "bloodmoon")
end
-- 基础耐久按材质计算，加固只提升可承伤量。
function B.BlockMaxHp(col, row,raw)
    local base = 18
    local name = B.BlockNameAt(col, row)
    if name ~= "" then
        -- 名称里带 hard / stone / cobble 的略硬；矿石最硬
        if string.find(name, "obsidian") then base = 120
        elseif string.find(name, "iron_block") then base = 80
        elseif string.find(name, "end_stone") then base = 45
        elseif string.find(name, "deepslate") or string.find(name, "bedrock") then base = 60
        elseif string.find(name, "stone") or string.find(name, "cobble") then base = 30
        elseif string.find(name, "ore") then base = 36
        elseif string.find(name, "plank") or string.find(name, "log") then base = 22
        end
    end
    if raw then return base end
    local mul = 1 + (tonumber(B.BuffValue and B.BuffValue("wall_hp")) or 0)
    return math.floor(base * mul + 0.5)
end
-- 裂纹显示
-- 拆墙进度（wallHp）在 data 里全端一致，所以"裂到第几阶段"各端自己就能算，
-- 不需要再多发一条同步包；画的时候直接走挖掘模块现成的远程裂纹通道
-- （MCF_DESTROY_0..9 贴图、多格并存、3 秒 TTL、最多 64 条、格子被挖掉自动删）。
-- B.crackCells 只记"本端已经画上的格子"，换局 / 重载时按它清理残影。
B.crackCells = B.crackCells or {}
local function DestroyStages()  -- 裂纹阶段数（和 db/sprites.lua 注册的数量一致）
    local cfg = (type(Blocks) == "table") and Blocks.config or nil
    local n = tonumber(cfg and cfg.DestroyStages) or 10
    return math.max(1, math.floor(n))
end
-- 剩余血量比例 → 裂纹阶段（0 = 刚挨第一下，stages-1 = 快碎）
-- 口径与玩家挖掘一致：stage = floor(progress * stages)，progress = 已扣掉的血量比例
function B.CrackStage(col, row, hp)
    local maxHp = B.BlockMaxHp(col, row)
    if maxHp == nil or maxHp <= 0 then return -1 end
    local progress = 1 - (tonumber(hp) or 0) / maxHp
    if progress <= 0 then return -1 end
    if progress > 0.999 then progress = 0.999 end
    local stages = DestroyStages()
    local stage = math.floor(progress * stages)
    if stage < 0 then stage = 0 end
    if stage >= stages then stage = stages - 1 end
    return stage
end
-- 画 / 擦某格的裂纹（stage < 0 = 擦掉）；同格同阶段只续 TTL，不重建控件
function B.PaintCrack(col, row, stage)
    col, row, stage = tonumber(col), tonumber(row), tonumber(stage)
    if col == nil or row == nil or stage == nil then return false end
    col, row, stage = math.floor(col), math.floor(row), math.floor(stage)
    local mining = (type(Blocks) == "table") and Blocks.Mining or nil
    if type(mining) ~= "table" or type(mining.OnOverlayEvent) ~= "function" then return false end
    local key = tostring(col) .. "," .. tostring(row)
    local dim = 0
    if type(Blocks) == "table" and tonumber(Blocks.viewDim) ~= nil then
        dim = math.floor(tonumber(Blocks.viewDim))
    end
    -- 客户端段故意写固定字符串 "bm"（不是本机 client 号）：
    -- OnOverlayEvent 的"自己发的回声不画"只对数字 client 生效，这里必须让它照画。
    local packet = string.format("%d|%d|%d|%d|bm", dim, col, row, stage)
    local ok, res = pcall(mining.OnOverlayEvent, packet)
    if not ok or res == false then return false end
    if stage < 0 then
        B.crackCells[key] = nil
    else
        B.crackCells[key] = stage
    end
    return true
end
-- 停手 / 换目标 / 死亡后超过 ResetIdleSeconds 秒的格子：墙血恢复满（清空 wallHp）并立即擦掉裂纹
local function IdleResetFrames()
    local cfg = B.Config() or {}
    local sec = tonumber((type(cfg.Cracks) == "table" and cfg.Cracks.ResetIdleSeconds) or 1.0) or 1.0
    if sec < 0.2 then sec = 0.2 end
    return math.max(1, math.floor(sec * (B.FPS or 25)))
end
-- 共同状态内确定性扫描：无活跃挖掘者的墙格重置墙血，本端同步擦除裂纹控件
function B.SweepIdleCracks(frame)
    local st = B.Shared(false)
    local idleFrames = IdleResetFrames()
    if st == nil or B.IsBlockProtected() then
        if type(st) == "table" and st.wallHp ~= nil and next(st.wallHp) ~= nil then
            st.wallHp = {}
            st.wallStamp = {}
            st.wallHitFrame = {}
            st.wallDiggers = {}
        end
        local cleared = B.ClearCracks()
        return cleared
    end
    local f = math.floor(tonumber(frame) or tonumber(data and data.mcfFrame) or 0)
    local list = (type(data) == "table" and type(data.mcfMobs) == "table") and data.mcfMobs.list or nil
    local function MobActive(mobId, lastT)
        if f - lastT > idleFrames then return false end
        if type(list) == "table" and type(list[mobId]) == "table" and list[mobId].alive ~= true then return false end
        return true
    end
    local dirty = {}
    for key in pairs(st.wallHitFrame or {}) do
        dirty[key] = st.wallHitFrame[key]
    end
    for key in pairs(st.wallHp or {}) do
        dirty[key] = st.wallHitFrame and st.wallHitFrame[key] or 0
    end
    local resetKeys = {}
    for key, lastT in pairs(dirty) do
        local lastFrame = tonumber(lastT) or 0
        local diggers = st.wallDiggers and st.wallDiggers[key] or nil
        local anyActive = false
        if type(diggers) == "table" then
            for mobId, mt in pairs(diggers) do
                if not MobActive(mobId, tonumber(mt) or 0) then
                    diggers[mobId] = nil
                else
                    anyActive = true
                end
            end
        end
        if not anyActive or (f - lastFrame > idleFrames) then
            local sCol, sRow = string.match(tostring(key), "^(%-?%d+),(%-?%d+)$")
            local col, row = tonumber(sCol), tonumber(sRow)
            if st.wallHp ~= nil then st.wallHp[key] = nil end
            if st.wallStamp ~= nil then st.wallStamp[key] = nil end
            if st.wallHitFrame ~= nil then st.wallHitFrame[key] = nil end
            if st.wallDiggers ~= nil then st.wallDiggers[key] = nil end
            if col ~= nil and row ~= nil then
                if B.PaintCrack(col, row, -1) then resetKeys[#resetKeys + 1] = key end
            end
        end
    end
    -- 补墙后或方块已被拆/换的残留裂纹：凡是不在有效墙血表里的本端裂纹，立即删掉
    local stale = {}
    for key in pairs(B.crackCells or {}) do
        if st.wallHp == nil or st.wallHp[key] == nil then stale[#stale + 1] = key end
    end
    for i = 1, #stale do
        local key = stale[i]
        local sCol, sRow = string.match(tostring(key), "^(%-?%d+),(%-?%d+)$")
        if sCol ~= nil then B.PaintCrack(tonumber(sCol), tonumber(sRow), -1) end
    end
    if next(st.wallHp or {}) == nil and next(B.crackCells or {}) ~= nil then B.ClearCracks() end
    return #resetKeys
end
-- 伤痕：每秒对仍在活跃挖掘中的墙格续一次 TTL（纯本机表现）
function B.RefreshCracks(frame)
    B.SweepIdleCracks(frame)
    local st = B.Shared(false)
    if st == nil or type(st.wallHp) ~= "table" or B.IsBlockProtected() then return 0 end
    local f = math.floor(tonumber(frame) or 0)
    local last = tonumber(B.crackRefreshFrame)
    if last ~= nil and f >= last and (f - last) < (tonumber(B.FPS) or 25) then return 0 end
    B.crackRefreshFrame = f
    local n = 0
    for key, hp in pairs(st.wallHp) do
        local sCol, sRow = string.match(tostring(key), "^(%-?%d+),(%-?%d+)$")
        local col, row = tonumber(sCol), tonumber(sRow)
        if col ~= nil and row ~= nil then
            local same=st.wallStamp and st.wallStamp[key]==B.CellId(col,row) -- 补墙后旧裂纹不续期
            local stage=same and B.CrackStage(col,row,hp) or -1 -- 本格有效裂纹等级
            if stage >= 0 and B.PaintCrack(col, row, stage) then n = n + 1 end
        end
    end
    return n
end
-- 清掉本端所有血月裂纹（换局 / 退出模式）
function B.ClearCracks()
    local n = 0
    for key in pairs(B.crackCells) do
        local sCol, sRow = string.match(tostring(key), "^(%-?%d+),(%-?%d+)$")
        local col, row = tonumber(sCol), tonumber(sRow)
        if col ~= nil and row ~= nil and B.PaintCrack(col, row, -1) then n = n + 1 end
    end
    B.crackCells = {}
    local miningScope = type(MCFModules) == "table" and MCFModules.blocks_mining or nil
    if type(miningScope) == "table" and type(miningScope.ClearRemoteOverlays) == "function" then
        pcall(miningScope.ClearRemoteOverlays)
    end
    if type(Blocks) == "table" and type(Blocks.Mining) == "table"
        and type(Blocks.Mining.DeleteOverlay) == "function" then
        pcall(Blocks.Mining.DeleteOverlay, true)
    end
    return n
end
-- 共同事件内立即移除一格方块：全端在同一帧直接改权威方块表并记重进账本；
-- silent=true 不掉落（清脚手架用），silent=false 按原版掉落表在各端本地生成同 key 掉落。
local function RemoveBlockShared(col, row, silent, source, seedTag)
    if type(Blocks) ~= "table" or type(Blocks.Remove) ~= "function" then return false end
    local function Run()
        if type(Grid.Actions) ~= "table" then Grid.Actions = {} end
        local prevShared = Grid.Actions.shared
        local prevSeed = Grid.Actions.dropSeed
        local ok, removed = pcall(function()
            Grid.Actions.shared = true
            Grid.Actions.dropSeed = tostring(seedTag or string.format("bm:%d:%d:%d",
                math.floor(tonumber(data and data.mcfFrame) or 0), col, row))
            return Blocks.Remove(col, row, silent == true, source or "bloodmoon")
        end)
        Grid.Actions.shared = prevShared
        Grid.Actions.dropSeed = prevSeed
        return ok and removed == true
    end
    if type(B.InBmDim) == "function" then return B.InBmDim(0, Run) == true end
    return Run()
end
-- 在共同事件内扣血；allowBreak 为 true 且血量归零时全端立即移除该格并按掉落表掉物品；
-- allowMobDig 为 true 时放行拆"其他僵尸"放置的方块（困死解锁用，绝不拆该怪自己垫的）。
function B.ApplyBlockDamage(col, row, dmg, mobId, allowBreak, allowMobDig)
    local function Run()
        if B.IsBlockProtected() then return false end
        local st = B.Shared(false)
        if st == nil then return false end
        col, row = tonumber(col), tonumber(row)
        if col == nil or row == nil then return false end
        -- 统一由 CanMobDigCell 把关：默认不拆队友方块；带解锁标记时也只拆其他僵尸的
        if type(B.CanMobDigCell) == "function" then
            if not B.CanMobDigCell(col, row, mobId, allowMobDig == true) then return false end
        elseif type(B.IsMobPlacedBlock) == "function" and B.IsMobPlacedBlock(col, row) then
            return false
        end
        if not B.IsSolid(col, row) then return false end
        -- 地图边界保护：别把刷怪口脚下的地板挖穿
        local cols = B.Cols()
        if col < 2 or col > cols - 3 then return false end
        local key = tostring(math.floor(col)) .. "," .. tostring(math.floor(row))
        st.wallHp = st.wallHp or {}
        st.wallStamp=st.wallStamp or {}
        local stamp=B.CellId(col,row) -- 当前墙的共同编辑帧
        if st.wallStamp[key]~=stamp then st.wallHp[key]=nil;st.wallStamp[key]=stamp end
        local hp = tonumber(st.wallHp[key])
        if hp == nil then hp = B.BlockMaxHp(col, row) end
        hp = hp - math.max(0, tonumber(dmg) or 0)
        if hp > 0 then
            st.wallHp[key] = hp
            local frameNow = math.floor(tonumber(data and data.mcfFrame) or 0)
            st.wallHitFrame = st.wallHitFrame or {}
            st.wallDiggers = st.wallDiggers or {}
            st.wallHitFrame[key] = frameNow
            st.wallDiggers[key] = st.wallDiggers[key] or {}
            st.wallDiggers[key][tostring(mobId or "")] = frameNow
            -- 每挨一下就把裂纹推进一格（不够裂开也先把 0 阶段挂上，玩家能看出这面墙在被啃）
            B.PaintCrack(col, row, B.CrackStage(col, row, hp))
            return false
        end
        st.wallHp[key],st.wallStamp[key] = nil,nil
        if type(st.wallHitFrame) == "table" then st.wallHitFrame[key] = nil end
        if type(st.wallDiggers) == "table" then st.wallDiggers[key] = nil end
        B.PaintCrack(col, row, -1)
        if allowBreak ~= true then return false end
        local frame = math.floor(tonumber(data and data.mcfFrame) or 0)
        local seed = string.format("bm:%d:%d:%d", frame, math.floor(col), math.floor(row))
        if not RemoveBlockShared(col, row, false, "bloodmoon", seed) then return false end
        if type(st.bmMobBlocks) == "table" then st.bmMobBlocks[key] = nil end
        if type(st.bmMobBy) == "table" then st.bmMobBy[key] = nil end
        if type(st.bmDigClaim) == "table" then st.bmDigClaim[key] = nil end
        if type(st.bmDigFrame) == "table" then st.bmDigFrame[key] = nil end
        st.blockRev = (tonumber(st.blockRev) or 0) + 1
        B.Log("block broken " .. key .. " by " .. tostring(mobId))
        return true
    end
    if type(B.InBmDim) == "function" then return B.InBmDim(0, Run) == true end
    return Run()
end
-- 按 id 找场上怪物记录（data.mcfMobs.list；各端 id 一致，读到的随身泥土也一致）
local function MobRec(id)
    local box = (type(data) == "table") and data.mcfMobs or nil
    local list = (type(box) == "table") and box.list or nil
    if type(list) ~= "table" then return nil end
    local key = tostring(id or "")
    local rec = list[key]
    if type(rec) ~= "table" then rec = list[tonumber(key)] end
    return (type(rec) == "table") and rec or nil
end
-- 僵尸单下挖方块的伤害
-- 口径：先按 MCF 自己的硬度表算出"玩家空手挖这块要几秒"，再折成 N 下挥爪，
-- 让总时长≈玩家空手；手持对口工具时按 TierSpeed 加速（错工具/等级不够 = 不加速）。
-- 返回 nil = 查不到硬度或模块未载入，由调用端走旧公式兜底。
function B.DigDamage(col, row, tool)
    col, row = tonumber(col), tonumber(row)
    if col == nil or row == nil then return nil end
    local maxHp = B.BlockMaxHp(col, row,true) -- 强化前的耐久
    if maxHp == nil or maxHp <= 0 then return nil end
    if type(Blocks) ~= "table" or type(Blocks.Mining) ~= "table" then return nil end
    if type(Blocks.Mining.HardnessAt) ~= "function" then return nil end
    local ok, h = pcall(Blocks.Mining.HardnessAt, col, row)
    local hardness = ok and tonumber(h) or nil
    if hardness == nil or hardness <= 0 then return nil end
    local cfg = B.Config()
    local ai = (type(cfg) == "table") and cfg.AI or nil
    local dig = (type(ai) == "table" and type(ai.Dig) == "table") and ai.Dig or {}
    local interval = math.max(0.2, tonumber(dig.Interval) or 0.85)
    local bare = 0.6
    if type(Blocks.config) == "table" then
        bare = math.max(0.05, tonumber(Blocks.config.MiningSpeed) or 0.6)
    end
    -- 整体快慢旋钮：1 = 与玩家空手同速，0.5 = 慢一倍，2 = 快一倍
    bare = bare * math.max(0.05, tonumber(dig.SpeedMul) or 1)
    local mult = 1
    if type(tool) == "string" and tool ~= "" and type(Blocks.SpeedMultiplier) == "function" then
        local tc = (type(ai) == "table" and type(ai.Tool) == "table") and ai.Tool or {}
        local tier = math.max(0, math.floor(tonumber(tc.Tier) or 1))
        local name = B.BlockNameAt(col, row)
        local okm, m = pcall(Blocks.SpeedMultiplier, name, tool, tier)
        local n = okm and tonumber(m) or nil
        if n ~= nil and n > 0 then mult = n end
    end
    local seconds = hardness / math.max(0.05, bare * mult)
    local hits = math.max(1, math.ceil(seconds / interval - 0.001))
    local dmg = math.max(1, math.ceil(maxHp / hits))
    return dmg
end
-- 按共同帧复核施工者、目标格和操作间隔，不使用本机临时格编号。
local function WorkReady(rec,col,row,when,stamp)
    if not rec or not rec.bmTag or not rec.alive or (rec.dim or 0)~=0 or B.IsBlockProtected() then return false end
    local f=data.mcfFrame or 0 -- 到达帧
    local cfg=B.Config().AI.Squad -- 施工限制
    if not when or f<when or f-when>cfg.WorkTTL or when<(rec.bmNextWork or 0) then return false end
    if col<2 or col>B.Cols()-3 or row<1 or row>=B.Rows()-1 or stamp~=B.CellId(col,row) then return false end
    local c,r=B.FeetCell(rec.x,rec.y) -- 最新站位
    return c and math.abs(c-col)<=1 and math.abs(r-row)<=2 and math.abs(B.CellCenterX(col)-rec.x)<=cfg.Reach*B.Unit()
end
-- 伤害按当前工具与兵种计算，迟到的请求不能命中新墙。
function B.OnBlockHitEvent(packet)
    local sc,sr,mob,flag,sf,stamp,id=tostring(packet):match("^(%d+)|(%d+)|(mob_%d+)|([01])|(%d+)|(%d+)|(%d+)$") -- 格、施工者、权限、时间与材料
    if not id then return false end
    local c,r,f=tonumber(sc),tonumber(sr),tonumber(sf) -- 施工作业参数
    -- 主世界共同格校验。
    local function Hit()
        local rec=MobRec(mob) -- 发起者
        if not WorkReady(rec,c,r,f,tonumber(stamp)) or Blocks.At(c,r)~=tonumber(id) then return false end
        local ai=B.Config().AI -- 攻城节奏
        local unlock=flag=="1" -- 脱困许可
        if not B.CanMobDigCell(c,r,mob,unlock) or not B.DigClaimFree(c,r,mob,data.mcfFrame,ai.Dig.ClaimFrames) then return false end
        local spec=B.KindCfg(rec.tag) -- 当前工具倍率
        local amount=B.DigDamage(c,r,rec.bmTool) or spec.dmg*ai.Dig.DamageMul -- 单击拆除量
        rec.bmNextWork=f+math.max(1,math.floor(ai.Dig.Interval*B.FPS))
        B.MarkDigClaim(c,r,mob,data.mcfFrame)
        B.ApplyBlockDamage(c,r,math.max(1,math.floor(amount*spec.digMul+0.5)),mob,true,unlock)
        local st=B.Shared(false) -- 按真实命中续期
        local state=st.nav and st.nav.states[mob] -- 该怪的行动进度
        if state then state.lastDigFrame=data.mcfFrame;state.actFrames=0 end
        return true
    end
    return B.InBmDim(0,Hit)==true
end
-- 发件箱只携带施工意图。
function B.RequestBlockHit(col,row,dmg,mobId,allowMobDig)
    if not B.IsAuthority() or B.IsBlockProtected() or not B.CanMobDigCell(col,row,mobId,allowMobDig) then return false end
    return B.SendCommon("MCF_BmBlockHit",string.format("%d|%d|%s|%d|%d|%d|%d",col,row,mobId,allowMobDig and 1 or 0,data.mcfFrame,B.CellId(col,row),Blocks.At(col,row)))
end
-- 兼容旧的单格入口。
function B.DamageBlock(col, row, dmg, mobId, allowMobDig)
    return B.RequestBlockHit(col, row, dmg, mobId, allowMobDig)
end
-- 范围拆墙共同事件：params = "c1,r1;c2,r2|dmg"
function B.OnBlockSlamEvent(packet)
    local sCells, sDmg = string.match(tostring(packet or ""), "^([%d,;%-]+)|([%-%d%.]+)$")
    local dmg = tonumber(sDmg)
    if sCells == nil or dmg == nil then return false end
    local n = 0
    for sCol, sRow in string.gmatch(sCells, "(%-?%d+),(%-?%d+)") do
        local col, row = tonumber(sCol), tonumber(sRow)
        if col ~= nil and row ~= nil then
            B.ApplyBlockDamage(col, row, dmg, "bm_boss_slam", true)
            n = n + 1
        end
    end
    return n > 0
end
-- Boss 重击：范围拆墙（以格中心为圆心，曼哈顿半径内的方块各吃一次伤害）
-- 结算端把所有受影响格压成一条事件，避免单帧占满 SendEventLater 队列。
function B.SlamBlocks(centerCol, centerRow, radius, dmg)
    if not B.IsAuthority() then return 0 end
    if B.IsBlockProtected() then return 0 end
    local cols = B.Cols()
    local r = math.max(1, math.floor(tonumber(radius) or 3))
    local cells = {}
    for dc = -r, r do
        for dr = -r, r do
            if math.abs(dc) + math.abs(dr) <= r then
                local c, row = centerCol + dc, centerRow + dr
                if c >= 2 and c <= cols - 3 and B.IsSolid(c, row) then
                    cells[#cells + 1] = string.format("%d,%d", c, row)
                end
            end
        end
    end
    if #cells == 0 then return 0 end
    local packet = table.concat(cells, ";") .. "|" .. tostring(math.floor(tonumber(dmg) or 1))
    if not B.SendCommon("MCF_BmBlockSlam", packet) then return 0 end
    return #cells
end
-- 保护期 / 夜晚状态查询（给 AI 用：被保护时僵尸只贴墙不挥爪）
function B.CanBreakBlocks()
    return not B.IsBlockProtected()
end
-- 垫方块数值（config/bloodmoon.lua 的 BM.AI.Place；MaxPerMob / MaxPerNight <= 0 表示不限额）
function B.PlaceCfg()
    local cfg = B.Config()
    local ai = (type(cfg) == "table") and cfg.AI or nil
    local pc = (type(ai) == "table" and type(ai.Place) == "table") and ai.Place or {}
    return {
        Enabled = pc.Enabled ~= false,
        Infinite = pc.Infinite == true, -- 无限放置：跳过随身方块扣减与数量校验
        Block = (type(pc.Block) == "string" and pc.Block ~= "") and pc.Block or "cobblestone",
        Interval = tonumber(pc.Interval) or 0.6,
        MaxPerMob = math.max(0, math.floor(tonumber(pc.MaxPerMob) or 0)),
        MaxPerNight = math.max(0, math.floor(tonumber(pc.MaxPerNight) or 0)),
        CleanupOnDawn = pc.CleanupOnDawn ~= false,
    }
end
-- 某格和"人 / 怪的身体盒"是否重叠（垫方块前必须空出来，否则会把目标卡进方块里）；
-- ignoreMobId 不为空时忽略该只怪自身（搭高往自己脚下垫块用），仍避开其他怪与玩家
local function BodyHitsCell(px, py, unit, up, col, row)
    local cx, cy = B.WorldOf(col, row)
    if cx == nil then return true end
    local top = cy + up * unit * 0.5
    local lowY = math.min(top, top - up * unit)
    local highY = math.max(top, top - up * unit)
    local feet = tonumber(py) or 0
    local head = feet + up * unit * 1.75 -- 头部边界
    if math.max(feet, head) <= lowY+0.01*unit or math.min(feet, head) >= highY-0.01*unit then return false end
    return math.abs((tonumber(px) or 0) - cx) < unit * 0.66
end
function B.CellBlockedByBody(col, row, ignoreMobId)
    local unit = B.Unit()
    local up = (type(B.UpSign) == "function") and B.UpSign() or -1
    local players = (type(data) == "table" and type(data.mcfPlayers) == "table") and data.mcfPlayers.byId or nil
    if type(players) == "table" then
        for _, rec in pairs(players) do
            if type(rec) == "table" and rec.online~=false and rec.retired~=true and (rec.worldIndex or 0)==0 and rec.x and rec.y and (not rec.vitals or not rec.vitals.dead)
                and BodyHitsCell(rec.x, rec.y, unit, up, col, row) then
                return true
            end
        end
    end
    local box = (type(data) == "table") and data.mcfMobs or nil
    local list = (type(box) == "table") and box.list or nil
    if type(list) == "table" then
        for _, rec in pairs(list) do
            if type(rec) == "table" and rec.alive ~= false and (rec.dim or 0)==0 then
                local isSelf = ignoreMobId ~= nil and tostring(rec.id or "") == tostring(ignoreMobId)
                if not isSelf and BodyHitsCell(rec.x, rec.y, unit, up, col, row) then
                    return true
                end
            end
        end
    end
    return false
end
-- 单只怪已经垫了几块（每只怪有自己的上限）
function B.MobPlacedCount(st, mobId)
    local list = (type(st) == "table") and st.bmPlaced or nil
    if type(list) ~= "table" then return 0 end
    local n = 0
    local key = tostring(mobId or "bm")
    for i = 1, #list do
        if tostring(list[i].mob or "") == key then n = n + 1 end
    end
    return n
end
local function FallbackPackName()
    local pc = B.PlaceCfg()
    return (type(pc.Block) == "string" and pc.Block ~= "") and pc.Block or "dirt"
end
-- 对齐随身方块列表与数量（只在共同事件里写 rec；缺 bmPack 的旧记录用默认方块补齐）
local function PackSync(rec)
    local total = math.max(0, math.floor(tonumber(rec.bmDirt) or 0))
    local pack = rec.bmPack
    if type(pack) ~= "table" then
        pack = {}
        rec.bmPack = pack
    end
    for i = #pack, total + 1, -1 do pack[i] = nil end
    for i = #pack + 1, total do pack[i] = FallbackPackName() end
    rec.bmDirt = total
    return pack
end
-- 只读查看下一块要放什么（在结算端填放置请求载荷用，不改共享状态）
function B.PackPeek(rec)
    if type(rec) ~= "table" then return nil end
    local pack = rec.bmPack
    if B.PlaceCfg().Infinite then -- 无限放置：随身空了也永远有料
        if type(pack) == "table" and type(pack[1]) == "string" and pack[1] ~= "" then return pack[1] end
        return FallbackPackName()
    end
    if (tonumber(rec.bmDirt) or 0) <= 0 then return nil end
    if type(pack) == "table" and type(pack[1]) == "string" and pack[1] ~= "" then
        return pack[1]
    end
    return FallbackPackName()
end
-- 在共同事件里把捡到的方块放进随身列表（先进先出），并同步总块数与搭高意愿
function B.PackAdd(rec, itemName, count)
    if type(rec) ~= "table" then return 0 end
    if type(itemName) ~= "string" or itemName == "" then return 0 end
    local pack = PackSync(rec)
    local n = math.max(0, math.floor(tonumber(count) or 0))
    for i = 1, n do pack[#pack + 1] = itemName end
    rec.bmDirt = #pack
    if rec.bmDirt >= 2 then rec.bmBuild = true end
    return n
end
-- 在共同事件里取出队首一块并扣减数量
local function PackTake(rec)
    if type(rec) ~= "table" then return nil end
    local pack = PackSync(rec)
    if #pack == 0 then
        rec.bmDirt = 0
        return nil
    end
    local name = table.remove(pack, 1)
    rec.bmDirt = #pack
    return name
end
-- 判断一个物品名能否作为实心方块放出来（能放返回方块 id，不能放返回 0；过滤液体/基岩/屏障）
function B.PlaceableItemId(name)
    if type(name) ~= "string" or name == "" then return 0 end
    if type(Blocks) ~= "table" or type(Blocks.IdOf) ~= "function" then return 0 end
    local id = tonumber(Blocks.IdOf(name)) or 0
    if id <= 0 then return 0 end
    if name == "bedrock" or name == "barrier" or name == "void" then return 0 end
    local def = (type(Blocks.byId) == "table") and Blocks.byId[id] or nil
    if type(def) ~= "table" and type(Blocks.Get) == "function" then def = Blocks.Get(id) end
    if type(def) ~= "table" then return id end
    if def.solid == false or def.liquid ~= nil or def.category == "liquid" or def.category == "portal" then
        return 0
    end
    return id
end
-- 结算端发起"垫一格"共同事件；params = "col|row|blockName|mobId"
-- opts.tower = true 表示"往自己脚下垫"（搭高，避开自己身体但不压队友），opts.block = 指定放置的方块名
function B.RequestBlockPlace(col, row, mobId, opts)
    if not B.IsAuthority() then return false end
    if B.IsBlockProtected() then return false end
    local st = B.Shared(false)
    if st == nil then return false end
    local tower = (type(opts) == "table" and opts.tower == true)
    col, row = tonumber(col), tonumber(row)
    if col == nil or row == nil then return false end
    col, row = math.floor(col), math.floor(row)
    local cols = B.Cols()
    if col < 2 or col > cols - 3 then return false end
    if B.BlockNameAt(col, row) ~= "" then return false end
    local pc = B.PlaceCfg()
    if not pc.Enabled then return false end
    if pc.MaxPerNight > 0 and (tonumber(st.bmPlacedCount) or 0) >= pc.MaxPerNight then return false end
    local safeMob = tostring(mobId or "bm"):gsub("[^%w_%-]", "_")
    if pc.MaxPerMob > 0 and B.MobPlacedCount(st, safeMob) >= pc.MaxPerMob then return false end
    local rec = MobRec(safeMob)
    if not pc.Infinite and rec ~= nil and rec.bmDirt ~= nil and (tonumber(rec.bmDirt) or 0) <= 0 then return false end
    if B.CellBlockedByBody(col, row, tower and safeMob or nil) then return false end
    local want = (type(opts) == "table" and type(opts.block) == "string") and opts.block or ""
    if B.PlaceableItemId(want) <= 0 then want = pc.Block end
    if B.PlaceableItemId(want) <= 0 then want = "dirt" end
    want = string.gsub(want, "[^%w_]", "")
    if want == "" then want = "dirt" end
    if not rec or not rec.alive or want~=B.PackPeek(rec) then return false end
    local packet=string.format("%d|%d|%s|%s|%d|%d|%d",col,row,want,safeMob,tower and 1 or 0,data.mcfFrame,B.CellId(col,row)) -- 放置方式与地形快照
    return B.SendCommon("MCF_BmBlockPlace", packet)
end
-- 垫方块共同事件：各端同帧扣随身方块并立即写入权威方块表（下一包事件立即可见空格/占用）
function B.OnBlockPlaceEvent(packet)
    local sCol,sRow,sName,sMob,flag,sf,stamp=tostring(packet):match("^(%d+)|(%d+)|([%w_]+)|(mob_%d+)|([01])|(%d+)|(%d+)$") -- 同步放置意图
    local col, row = tonumber(sCol), tonumber(sRow)
    local blockName = tostring(sName or "")
    if col == nil or row == nil or blockName == "" then return false end
    col, row = math.floor(col), math.floor(row)
    local function Run()
        if B.IsBlockProtected() then return false end
        local st = B.Shared(false)
        if st == nil then return false end
        local pc = B.PlaceCfg()
        if not pc.Enabled then return false end
        if pc.MaxPerNight > 0 and (tonumber(st.bmPlacedCount) or 0) >= pc.MaxPerNight then return false end
        local mob = tostring(sMob or "bm")
        if pc.MaxPerMob > 0 and B.MobPlacedCount(st, mob) >= pc.MaxPerMob then return false end
        if B.BlockNameAt(col, row) ~= "" then return false end
        local rec = MobRec(mob)
        if not WorkReady(rec,col,row,tonumber(sf),tonumber(stamp)) or rec.grounded==false or B.PackPeek(rec)~=blockName then return false end
        local tower=flag=="1" -- 脚下垫高
        local c,r=B.FeetCell(rec.x,rec.y) -- 当前脚格
        local up=B.UpSign() -- 重力反方向
        if not B.SolidAt(c,r-up) or B.CellBlockedByBody(col,row,tower and mob or nil) then return false end
        if tower then
            if c~=col or r~=row or math.abs(rec.x-B.CellCenterX(c))>0.30*B.Unit() then return false end
            for i=1,2 do
                if B.SolidAt(c,r+i*up) or B.Liquid(c,r+i*up) or B.CellBlockedByBody(c,r+i*up,mob) then return false end
            end
        elseif math.abs(c-col)~=1 or (row~=r and row~=r-up) or B.SolidAt(col,row+up) or B.SolidAt(col,row+up*2) then return false end
        local blockId=B.PlaceableItemId(blockName) -- 背包首件对应的固体
        if blockId <= 0 or type(Blocks.Place) ~= "function" then return false end
        if Blocks.Place(col, row, blockId) ~= true then return false end
        if type(Grid.BlockSync) == "table" and type(Grid.BlockSync.Remember) == "function" then
            pcall(Grid.BlockSync.Remember, 0, col, row, blockName)
        end
        if type(Grid.Sound) == "table" and type(Grid.Sound.Block) == "function" then
            pcall(Grid.Sound.Block, "place", blockId, col, row)
        end
        local key = tostring(col) .. "," .. tostring(row)
        st.bmPlacedCount = (tonumber(st.bmPlacedCount) or 0) + 1
        st.bmPlaced = st.bmPlaced or {}
        st.bmPlaced[#st.bmPlaced + 1] = { c = col, r = row, name = blockName, mob = mob }
        st.bmMobBlocks = st.bmMobBlocks or {}
        st.bmBlockIds=st.bmBlockIds or {}
        st.bmBlockIds[key]=B.CellId(col,row)
        st.bmPlaced[#st.bmPlaced].stamp=st.bmBlockIds[key]
        st.bmMobBlocks[key] = blockName
        st.bmMobBy = st.bmMobBy or {}
        st.bmMobBy[key] = mob
        if type(st.wallHp) == "table" then st.wallHp[key] = nil end
        st.blockRev = (tonumber(st.blockRev) or 0) + 1
        if not pc.Infinite then PackTake(rec) end -- 无限放置不消耗随身方块
        rec.bmNextWork=tonumber(sf)+math.max(1,math.floor(pc.Interval*B.FPS))
        if tower then
            local _,y=B.StandPoint(col,row,0) -- 成功后站到新顶面
            rec.y,rec.vy,rec.grounded=y,0,true
        end
        B.Log("block placed " .. tostring(col) .. "," .. tostring(row) .. " by " .. mob)
        return true
    end
    if type(B.InBmDim) == "function" then return B.InBmDim(0, Run) == true end
    return Run() == true
end
-- 结算端发起拾取请求；params = "mobId"
function B.RequestItemPickup(mobId)
    if not B.IsAuthority() then return false end
    local safeMob = tostring(mobId or ""):gsub("[^%w_%-]", "_")
    if safeMob == "" then return false end
    local rec=MobRec(safeMob) -- 确认附近有可用材料后才发送
    local items=data.mcfItems and data.mcfItems.items -- 共同掉落记录
    if not rec or not rec.alive or not items or not mcf_items_get or not mcf_items_claim then return false end
    local rr=(B.Config().AI.Pick.Radius*B.Unit())^2 -- 拾取半径平方
    for i=1,#items do
        local it=items[i] -- 候选材料
        if it and it.x and it.y and (it.dim or 0)==(rec.dim or 0) and (it.x-rec.x)^2+(it.y-rec.y)^2<=rr
            and B.PlaceableItemId(it.item)>0 then return B.SendCommon("MCF_BmItemPickup",safeMob) end
    end
    return false
end
-- 僵尸拾取方块共同事件：全端在同一共同帧按固定 id 顺序查共享掉落账本，只捡可放置方块放进随身列表。
function B.OnItemPickupEvent(mobStr)
    local mob = string.match(tostring(mobStr or ""), "^([%w_%-]+)$")
    if mob == nil or B.IsBlockProtected() then return false end
    if type(mcf_items_claim) ~= "function" or type(mcf_items_get) ~= "function" then return false end
    local function Run()
        local rec = MobRec(mob)
        if not rec or not rec.alive or (rec.bmTag~="bm_sapper" and rec.bmTag~="bm_zombie") then return false end
        local cfg = B.Config()
        local ai = (type(cfg) == "table" and type(cfg.AI) == "table") and cfg.AI or {}
        local pickCfg = (type(ai.Pick) == "table") and ai.Pick or {}
        if pickCfg.Enabled == false then return false end
        local maxCarry = math.max(1, math.floor(tonumber(pickCfg.MaxCarry) or 12))
        local space = maxCarry - (tonumber(rec.bmDirt) or 0)
        if space <= 0 then return false end
        local box = (type(data) == "table") and data.mcfItems or nil
        local items = (type(box) == "table") and box.items or nil
        if type(items) ~= "table" then return false end
        local unit = B.Unit()
        local rx, ry = tonumber(rec.x) or 0, tonumber(rec.y) or 0
        local rad = math.max(0.5, tonumber(pickCfg.Radius) or 2.6) * unit
        local r2 = rad * rad
        local myDim = tonumber(rec.dim) or 0
        local frame = math.floor(tonumber(data and data.mcfFrame) or 0)
        local seq = tonumber(string.match(mob, "(%d+)$")) or 0
        local cands = {}
        for i = 1, #items do
            local raw = items[i]
            if type(raw) == "table" then
                local dx = (tonumber(raw.x) or 0) - rx
                local dy = (tonumber(raw.y) or 0) - ry
                if dx * dx + dy * dy <= r2 then
                    local id = math.floor(tonumber(raw.id) or 0)
                    if id > 0 then cands[#cands + 1] = id end
                end
            end
        end
        table.sort(cands)
        local gotAny = false
        for i = 1, #cands do
            if space <= 0 then break end
            local id = cands[i]
            local snap = mcf_items_get(id)
            if type(snap) == "table" and (tonumber(snap.dim) or 0) == myDim then
                local dx = (tonumber(snap.x) or 0) - rx
                local dy = (tonumber(snap.y) or 0) - ry
                local delay = 0
                if type(mcf_items_pickup_delay) == "function" then
                    delay = tonumber(mcf_items_pickup_delay(snap, nil)) or 0
                end
                if dx * dx + dy * dy <= r2 and (tonumber(snap.age) or 0) >= delay then
                    local itemName = tostring(snap.item or "")
                    if B.PlaceableItemId(itemName) > 0 then
                        local have = math.max(1, math.floor(tonumber(snap.count) or 1))
                        local want = math.min(have, space)
                        local okC, res = pcall(mcf_items_claim, id, want, 0, frame, seq)
                        if okC and type(res) == "table" and res.ok == true
                            and (tonumber(res.granted) or 0) > 0 then
                            local got = math.floor(tonumber(res.granted) or 0)
                            B.PackAdd(rec, itemName, got)
                            space = space - got
                            gotAny = true
                        end
                    end
                end
            end
        end
        return gotAny
    end
    if type(B.InBmDim) == "function" then return B.InBmDim(0, Run) == true end
    return Run() == true
end
-- 白天收尾：把怪物垫出来的方块全清掉（静默移除不掉落；只清"还是当初垫的那种"，玩家换过的保留）
function B.ClearScaffold()
    local st = B.Shared(false)
    if st == nil then return 0 end
    local pc = B.PlaceCfg()
    if not pc.CleanupOnDawn then return 0 end
    local list = st.bmPlaced
    st.bmPlaced = {}
    st.bmPlacedCount = 0
    st.bmMobBlocks,st.bmBlockIds = {},{}
    st.bmMobBy = {}
    if type(list) ~= "table" or #list == 0 then return 0 end
    local function Run()
        local removed = 0
        for i = 1, #list do
            local cell = list[i]
            local col, row = tonumber(cell.c), tonumber(cell.r)
            if col ~= nil and row ~= nil then
                local name = B.BlockNameAt(col, row)
                if name~="" and name==cell.name and cell.stamp~=nil and cell.stamp==B.CellId(col,row) then
                    local key = tostring(math.floor(col)) .. "," .. tostring(math.floor(row))
                    if type(st.wallHp) == "table" then st.wallHp[key] = nil end
                    if RemoveBlockShared(col, row, true, "bloodmoon", "clr:" .. key) then
                        removed = removed + 1
                    end
                end
            end
        end
        if removed > 0 then
            st.blockRev = (tonumber(st.blockRev) or 0) + 1
            B.Log("scaffold cleared " .. tostring(removed))
        end
        return removed
    end
    if type(B.InBmDim) == "function" then return tonumber(B.InBmDim(0, Run)) or 0 end
    return Run()
end
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_block_ops"] = true
return B
