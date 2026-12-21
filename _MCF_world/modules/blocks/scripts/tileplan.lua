-- modules/blocks/scripts/tileplan.lua —— 幂次对齐矩形规划：相同外观相邻格合并成不大于 8x8 的对齐矩形
MCFBlocks = MCFBlocks or {}
local TP = {}
MCFBlocks.TilePlan = TP
TP.LENGTHS = { 8, 4, 2, 1 }
TP.SHAPES = { "1x1", "2x1", "1x2", "2x2", "4x1", "4x2", "1x4", "2x4", "4x4", "8x1", "8x2", "1x8", "2x8", "4x8", "8x4", "8x8" }
-- 对一行连续同 key 区间按全局对齐切成长度 8/4/2/1 的横条
local function EmitRowStrips(out, c1, c2, row, keyAt)
    local col = c1
    while col <= c2 do
        local key = keyAt(col, row)
        if key == nil then
            col = col + 1
        else
            local start = col
            col = col + 1
            while col <= c2 and keyAt(col, row) == key do col = col + 1 end
            local endC = col - 1
            local x = start
            while x <= endC do
                local w = 8
                while w > 1 and ((x % w) ~= 0 or x + w - 1 > endC) do w = w / 2 end
                out[#out + 1] = { x = x, y = row, w = w, h = 1, key = key }
                x = x + w
            end
        end
    end
end
-- 把纵向连续矩形按全局对齐切成高度 8/4/2/1 的矩形
local function EmitTall(out, box)
    if box.h <= 1 then
        out[#out + 1] = box
        return
    end
    local y = box.y
    local endY = box.y + box.h - 1
    while y <= endY do
        local h = 8
        while h > 1 and ((y % h) ~= 0 or y + h - 1 > endY) do h = h / 2 end
        out[#out + 1] = { x = box.x, y = y, w = box.w, h = h, key = box.key }
        y = y + h
    end
end
-- 规划范围内每个实际格调用 keyAt(col,row) 取外观键；返回对齐幂次矩形数组（allowTall=true 时可纵向合并）
function TP.Build(c1, c2, r1, r2, keyAt, allowTall)
    local out = {}
    local active = {}
    local row
    for row = r1, r2 do
        local strips = {}
        EmitRowStrips(strips, c1, c2, row, keyAt)
        local nextActive = {}
        local i
        for i = 1, #strips do
            local q = strips[i]
            local k = q.key .. ":" .. q.x .. ":" .. q.w
            local box = active[k]
            if allowTall == true and box ~= nil and box.y + box.h == row then
                box.h = box.h + 1
                nextActive[k] = box
            else
                local nb = { x = q.x, y = row, w = q.w, h = 1, key = q.key }
                nextActive[k] = nb
                out[#out + 1] = nb
            end
        end
        active = nextActive
    end
    if allowTall ~= true then
        return out
    end
    local result = {}
    local i
    for i = 1, #out do EmitTall(result, out[i]) end
    return result
end
return TP
