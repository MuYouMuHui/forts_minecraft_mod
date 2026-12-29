-- 末地贴图登记：末地专属 8 张 128×128 PNG（末地石 / 砖 / 紫珀 / 紫颂 / 末地烛 /
-- 哭泣的黑曜石），文件在 _MCF_end/ui/block/ 下；另有 end_portal_frame_top.png /
-- end_portal_frame_side.png 只喂给 gen_block_icons.py 渲图标（不参与世界渲染）。
-- 刷怪笼 / 龙蛋 / 末地传送门框架与末影之眼已挪到核心 _MCF/db/sprites.lua 始终登记。
dofile(path .. "/sid.lua")
-- 贴图根目录：必须在任何可能改动 path 的调用之前冻结
local ROOT = path
-- 没有任何精灵接口时只能静默：db 阶段缺少 uihelper 属于环境问题，不该抛错
if type(Sprite) ~= "function" then MCF_Invoke(dofile, "ui/uihelper.lua") end
local function DbLog(text)
    local line = "[MCF.End.sprites] " .. tostring(text)
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        if pcall(MCFLog.Write, "", line) then return end
    end
    if type(LogToFile) == "function" then
        pcall(LogToFile, line)
        return
    end
    if type(Log) == "function" then pcall(Log, line) end
end
-- 登记一张方块贴图：name 是方块表里 sprite 字段引用的名字
local function RegisterSprite(name, file)
    if type(Sprite) ~= "function" or type(Sprites) ~= "table" then return false end
    local ok, sprite = MCF_Invoke(Sprite, name, ROOT .. file)
    if not ok or sprite == nil then
        DbLog("sprite failed: " .. tostring(name))
        return false
    end
    local insOk = MCF_Invoke(table.insert, Sprites, sprite)
    if not insOk then
        DbLog("sprite insert failed: " .. tostring(name))
        return false
    end
    return true
end
-- 方块 -> 贴图文件（路径以 /ui/block/ 起头，与其它模组保持同一种写法）
local BLOCK_SPRITES = {
    { "MCFE_BLOCK_END_STONE",         "/ui/block/end_stone.png" },
    { "MCFE_BLOCK_END_STONE_BRICKS",  "/ui/block/end_stone_bricks.png" },
    { "MCFE_BLOCK_PURPUR_BLOCK",      "/ui/block/purpur_block.png" },
    { "MCFE_BLOCK_PURPUR_PILLAR",     "/ui/block/purpur_pillar.png" },
    { "MCFE_BLOCK_CHORUS_PLANT",      "/ui/block/chorus_plant.png" },
    { "MCFE_BLOCK_CHORUS_FLOWER",     "/ui/block/chorus_flower.png" },
    { "MCFE_BLOCK_END_ROD",           "/ui/block/end_rod.png" },
    { "MCFE_BLOCK_CRYING_OBSIDIAN",   "/ui/block/crying_obsidian.png" },
-- 刷怪笼 / 龙蛋 / 末地传送门框架改由核心 _MCF/db/sprites.lua 登记，
-- 本表不重复登记，避免引擎刷 duplicate sprite name 且不再依赖末地拓展启用。
}
local registered = 0
local i
for i = 1, #BLOCK_SPRITES do
    local entry = BLOCK_SPRITES[i]
    if RegisterSprite(entry[1], entry[2]) then registered = registered + 1 end
end
DbLog("sprites " .. tostring(registered) .. "/" .. tostring(#BLOCK_SPRITES))
-- 物品栏图标：_MCF 的掉落物按 "MCF_ICON_<方块名>" 找图标（script/01_bootstrap.lua 的
-- mcf_api_GetBlockDrops），避免工作台 / 快捷栏刷新时刷
-- "Error: loading texture MCF_ICON_xxx.jpg"。
-- 图标用 ui/block/icon/ 下的 64×64 等距立方体（平铺图当图标只是一块纯色方片，
-- 与核心物品的等距图标风格不一致）。图标由模组根的 gen_block_icons.py 生成，
-- 尺寸和 _MCF/ui/block/icon 里的核心图标一致，混在同一个格子里不会一大一小。
local ICON_PREFIX = "MCFE_BLOCK_"
-- 这几个方块的核心物品（末地石 / 哭泣的黑曜石）已经由 _MCF/db/sprites.lua 登记过
-- MCF_ICON_<名字>，重复登记只会让引擎打 "duplicate sprite name" 警告。
local CORE_ICONS = { CRYING_OBSIDIAN = true, END_STONE = true }
local icons = 0
for i = 1, #BLOCK_SPRITES do
    local spriteName = BLOCK_SPRITES[i][1]
    if type(spriteName) == "string" and string.sub(spriteName, 1, #ICON_PREFIX) == ICON_PREFIX
        and CORE_ICONS[string.sub(spriteName, #ICON_PREFIX + 1)] ~= true then
        local iconFile = string.gsub(BLOCK_SPRITES[i][2], "^/ui/block/", "/ui/block/icon/")
        if RegisterSprite("MCF_ICON_" .. string.sub(spriteName, #ICON_PREFIX + 1), iconFile) then
            icons = icons + 1
        end
    end
end
DbLog("item icons " .. tostring(icons) .. "/" .. tostring(#BLOCK_SPRITES))
-- 纯物品图标（不是方块掉落物）：末影之眼 —— 已随方块一起挪到核心 _MCF 登记，
-- 这里不再重复注册。
local EXTRA_ICONS = {}
local extraIcons = 0
for i = 1, #EXTRA_ICONS do
    if RegisterSprite(EXTRA_ICONS[i][1], EXTRA_ICONS[i][2]) then
        extraIcons = extraIcons + 1
    end
end
DbLog("extra icons " .. tostring(extraIcons) .. "/" .. tostring(#EXTRA_ICONS))
