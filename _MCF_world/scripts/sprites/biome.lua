--  db/sprites.lua —— 群系模组的贴图注册（db 阶段）
if type(Sprite) ~= "function" then
    MCF_Invoke(dofile, "ui/uihelper.lua")
end
-- 中英双语日志：db 阶段也走同一份实现（拿不到就退回纯英文，绝不抛错）
local savedPath = path
local logOk, logMod = MCF_Invoke(dofile, MCF_SID.Join("scripts/log.lua"))
path = savedPath
local Logger = nil
if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
    Logger = MCFLog
elseif logOk and type(logMod) == "table" and type(logMod.Write) == "function" then
    Logger = logMod
end
local function DbLog(msg)
    if Logger ~= nil and type(Logger.Write) == "function" then
        Logger.Write("", msg, true)
        return
    end
    if type(Log) == "function" then MCF_Invoke(Log, msg) end
end
-- 注册一张贴图：路径写死，加载失败就只打日志，不让 db 阶段整个挂掉
local function RegisterSprite(name, file)
    if type(Sprite) ~= "function" or type(Sprites) ~= "table" then return false end
    local okSprite, sprite = MCF_Invoke(Sprite, name, file)
    if not okSprite or sprite == nil then
        DbLog("MCF Biomes: sprite missing: " .. name .. " (" .. tostring(file) .. ")")
        return false
    end
    local ok = MCF_Invoke(table.insert, Sprites, sprite)
    if not ok then
        DbLog("MCF Biomes: sprite registration failed: " .. name)
    end
    return ok
end
local ROOT = path .. "/ui/biome"
--  橡树（默认群系）
RegisterSprite("MCF_BIOME_OAK_SAPLING", ROOT .. "/oak/oak_sapling.png")
RegisterSprite("MCF_BIOME_OAK_LOG", ROOT .. "/oak/oak_log.png")
RegisterSprite("MCF_BIOME_OAK_LEAVES", ROOT .. "/oak/oak_leaves.png")
--  另外 6 个群系：草皮 / 原木 / 树叶 / 树苗
--  精灵名必须和 biome/biomes.lua 里拼出来的名字完全一致：
--    "MCF_BIOME_" .. upper .. "_" .. KIND
local EXTRA = { "acacia", "birch", "cherry", "dark_oak", "jungle", "spruce" }
local KINDS = { "grass", "log", "leaves", "sapling" }
local registered, total = 0, 0
for i = 1, #EXTRA do
    local id = EXTRA[i]
    for k = 1, #KINDS do
        local kind = KINDS[k]
        total = total + 1
        local name = "MCF_BIOME_" .. string.upper(id) .. "_" .. string.upper(kind)
        if RegisterSprite(name, ROOT .. "/" .. id .. "/" .. id .. "_" .. kind .. ".png") then
            registered = registered + 1
        end
    end
end
DbLog("MCF Biomes: sprites " .. registered .. "/" .. total .. " (extra biomes)")
