-- blocks/sound.lua —— 兼容层：旧调用点统一转到 scripts/sound.lua
Blocks.Sound = Blocks.Sound or {}
-- 取第一条路径（旧接口只接受字符串，不返回变体数组）
function Blocks.Sound.PathFor(typeId, kind)
    if Grid.Sound == nil or type(Grid.Sound.PathForBlock) ~= "function" then return nil end
    local ok, entry = MCF_Invoke(Grid.Sound.PathForBlock, typeId, kind)
    if not ok or entry == nil then return nil end
    if type(entry) == "string" then
        if entry ~= "" then return entry end
        return nil
    end
    if type(entry) == "table" then
        local i
        for i = 1, #entry do
            local path = entry[i]
            if type(path) == "string" and path ~= "" then return path end
        end
    end
    return nil
end
-- 在格子中心播一次方块音效
function Blocks.Sound.PlayAt(typeId, kind, col, row)
    if Grid.Sound == nil or type(Grid.Sound.Block) ~= "function" then return false end
    local ok, played = MCF_Invoke(Grid.Sound.Block, kind, typeId, col, row)
    return ok and played == true
end
