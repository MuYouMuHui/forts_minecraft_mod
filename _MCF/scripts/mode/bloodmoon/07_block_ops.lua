-- scripts/mode/bloodmoon/07_block_ops.lua —— 僵尸拆方块（累计伤害 + 跨端同步写）+ 白天保护
-- 规则：
--   · 白天 prep / dusk 阶段方块受保护（僵尸不会拆；已在拆的进度保留）
--   · 每个方块累计伤害记在 data.mcfBloodmoon.wallHp["col,row"]，各端同帧一致
--   · 血量归零时由结算端调用 Grid.Api.SetBlockSync 清掉该格（走既有方块同步通道）
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon

-- 白天保护：只有 night / bloodmoon 阶段才允许拆
function B.IsBlockProtected()
    local st = B.Shared(false)
    if st == nil then return true end
    return not (st.phase == "night" or st.phase == "bloodmoon")
end

-- 方块基础血量（难度 / 加固城墙强化都会放大）
function B.BlockMaxHp(col, row)
    local base = 18
    local name = B.BlockNameAt(col, row)
    if name ~= "" then
        -- 名称里带 hard / stone / cobble 的略硬；矿石最硬
        if string.find(name, "deepslate") or string.find(name, "bedrock") then base = 60
        elseif string.find(name, "stone") or string.find(name, "cobble") then base = 30
        elseif string.find(name, "ore") then base = 36
        elseif string.find(name, "plank") or string.find(name, "log") then base = 22
        end
    end
    local mul = 1 + (tonumber(B.BuffValue and B.BuffValue("wall_hp")) or 0)
    return math.floor(base * mul + 0.5)
end

-- 扣某格方块的血；血量归零就清掉方块并广播同步
function B.DamageBlock(col, row, dmg, mobId)
    if B.IsBlockProtected() then return false end
    local st = B.Shared(false)
    if st == nil then return false end
    if col == nil or row == nil then return false end
    if not B.IsSolid(col, row) then return false end
    -- 地图边界保护：别把刷怪口脚下的地板挖穿
    local cols = B.Cols()
    if col < 2 or col > cols - 3 then return false end
    local key = tostring(col) .. "," .. tostring(row)
    st.wallHp = st.wallHp or {}
    local hp = tonumber(st.wallHp[key])
    if hp == nil then hp = B.BlockMaxHp(col, row) end
    hp = hp - math.max(0, tonumber(dmg) or 0)
    if hp > 0 then
        st.wallHp[key] = hp
        return false
    end
    st.wallHp[key] = nil
    if B.IsAuthority() then
        if type(Grid.Api) == "table" and type(Grid.Api.SetBlockSync) == "function" then
            local ok, done = pcall(Grid.Api.SetBlockSync, col, row, "")
            if not ok or done ~= true then
                pcall(Grid.Api.SetBlock, col, row, "")
            end
        elseif type(Grid.Api) == "table" and type(Grid.Api.SetBlock) == "function" then
            pcall(Grid.Api.SetBlock, col, row, "")
        end
    end
    B.Log("block broken " .. key .. " by " .. tostring(mobId))
    return true
end

-- Boss 重击：范围拆墙（以格中心为圆心，曼哈顿半径内的方块各吃一次伤害）
function B.SlamBlocks(centerCol, centerRow, radius, dmg)
    if B.IsBlockProtected() then return 0 end
    local broken = 0
    local r = math.max(1, math.floor(tonumber(radius) or 3))
    for dc = -r, r do
        for dr = -r, r do
            if math.abs(dc) + math.abs(dr) <= r then
                local c, row = centerCol + dc, centerRow + dr
                if B.IsSolid(c, row) then
                    if B.DamageBlock(c, row, dmg, "bm_boss_slam") then broken = broken + 1 end
                end
            end
        end
    end
    return broken
end

-- 保护期 / 夜晚状态查询（给 AI 用：被保护时僵尸只贴墙不挥爪）
function B.CanBreakBlocks()
    return not B.IsBlockProtected()
end

MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_block_ops"] = true
return B