-- modules/blocks/scripts/tileplan.lua —— 同纹理方形合并规划：4x4 / 3x3 / 2x2（剩余单格交给逐格路径）
MCFBlocks = MCFBlocks or {}
local TP = {}
MCFBlocks.TilePlan = TP
TP.SIZES = { 4, 3, 2 } -- 只合并到 4x4 / 3x3 / 2x2 的方形块，复用原方块贴图拉伸绘制
-- 在范围内规划互不重叠的同纹理方形：从左上开始逐格贪心取能放下的最大方框，剩余单格不合批
function TP.Build(c1, c2, r1, r2, keyAt)
    local out = {}
    local W = c2 - c1 + 1
    local H = r2 - r1 + 1
    if W < 1 or H < 1 then return out end
-- 每个格子只问一次 keyAt（外观键；nil = 不参与合批）
    local keys = {}
    local x, y
    for y = r1, r2 do
        local base = (y - r1) * W
        for x = c1, c2 do
            keys[base + (x - c1) + 1] = keyAt(x, y)
        end
    end
    local covered = {}
    local sizes = TP.SIZES
    local ns = #sizes
    for y = r1, r2 do
        for x = c1, c2 do
            local i = (y - r1) * W + (x - c1) + 1
            if covered[i] ~= true then
                local k = keys[i]
                if k ~= nil then
                    local best = 0
                    local si
                    for si = 1, ns do
                        local s = sizes[si]
                        if x + s - 1 <= c2 and y + s - 1 <= r2 then
                            local ok = true
                            local dy, dx
                            for dy = 0, s - 1 do
                                local rowBase = (y - r1 + dy) * W + (x - c1) + 1
                                for dx = 0, s - 1 do
                                    local j = rowBase + dx
                                    if covered[j] == true or keys[j] ~= k then
                                        ok = false
                                        break
                                    end
                                end
                                if not ok then break end
                            end
                            if ok then
                                best = s
                                break
                            end
                        end
                    end
                    if best >= 2 then
                        local dy, dx
                        for dy = 0, best - 1 do
                            local rowBase = (y - r1 + dy) * W + (x - c1) + 1
                            for dx = 0, best - 1 do covered[rowBase + dx] = true end
                        end
                        out[#out + 1] = { x = x, y = y, w = best, h = best, s = best, key = k }
                    end
                end
            end
        end
    end
    return out
end
return TP