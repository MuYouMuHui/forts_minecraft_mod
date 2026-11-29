dofile(path .. "/sid.lua")
--  db/sprites.lua —— 引擎在 db 阶段只认这个文件名（日志里只有 "Loading db/sprites.lua"）
--  下界方块贴图登记：精灵名必须和 config/blocks.lua 里每个方块的 sprite 字段逐字一致
local ROOT = path
-- 引擎的 Sprite 接口要在 db 阶段现取（没绑定就先载入官方 uihelper）
if type(Sprite) ~= "function" then
    MCF_Invoke(dofile, "ui/uihelper.lua")
end
-- 日志：db 阶段拿不到日志接口就静默，绝不让一张贴图把整个模组数据库搞挂
local function DbLog(msg)
    if MCFLog ~= nil and type(MCFLog.Write) == "function" then
        MCF_Invoke(MCFLog.Write, "", msg, true)
        return
    end
    if type(LogToFile) == "function" then
        pcall(LogToFile, msg)
        return
    end
    if type(Log) == "function" then pcall(Log, msg) end
end
-- 登记一张方块贴图：名字 + ui/block 下的文件名，失败只记一行日志
local function RegisterSprite(name, file)
    if type(Sprite) ~= "function" or type(Sprites) ~= "table" then return false end
    local ok, sprite = MCF_Invoke(Sprite, name, ROOT .. file)
    if not ok or sprite == nil then
        DbLog("MCF Nether: sprite missing: " .. tostring(name) .. " (" .. tostring(file) .. ")")
        return false
    end
    local inserted = MCF_Invoke(table.insert, Sprites, sprite)
    if not inserted then
        DbLog("MCF Nether: sprite registration failed: " .. tostring(name))
        return false
    end
    return true
end
-- 19 张下界方块贴图：文件名 = 方块名 + .png（ui/block 下已就位）
-- ★ 菌岩（crimson_nylium / warped_nylium）用的是 **_side.png 侧面贴图**，不是顶面。
--   原因：Forts 的方块格是**一张平铺 sprite**，没有"顶面/侧面"的概念，
--   所以喂给它哪张图，实机看到的就是哪张图的样子。
--   原版菌岩的顶面是纯菌丝色（一坨均匀的暗红/青绿），侧面才是
--   "上面一层菌丝、下面露下界岩"的分层纹理 —— 这张才像"长在地表的草皮方块"。
--   之前登记的是顶面，实机就是一片看不出层次的纯色块（用户反馈的"怎么是 up 贴图"）。
--   顶面图仍然保留：它只用来渲物品栏的等距立方体图标（见下面的 ICON_SOURCE）。
local BLOCK_SPRITES = {
    { "MCFN_BLOCK_NETHERRACK", "/ui/block/netherrack.png" },
    { "MCFN_BLOCK_SOUL_SAND", "/ui/block/soul_sand.png" },
    { "MCFN_BLOCK_SOUL_SOIL", "/ui/block/soul_soil.png" },
    { "MCFN_BLOCK_GLOWSTONE", "/ui/block/glowstone.png" },
    { "MCFN_BLOCK_MAGMA_BLOCK", "/ui/block/magma_block.png" },
    { "MCFN_BLOCK_NETHER_BRICKS", "/ui/block/nether_bricks.png" },
    { "MCFN_BLOCK_NETHER_QUARTZ_ORE", "/ui/block/nether_quartz_ore.png" },
    { "MCFN_BLOCK_NETHER_GOLD_ORE", "/ui/block/nether_gold_ore.png" },
    { "MCFN_BLOCK_BASALT", "/ui/block/basalt.png" },
    { "MCFN_BLOCK_BLACKSTONE", "/ui/block/blackstone.png" },
-- 菌岩用侧面贴图：分层纹理（上层菌丝 / 下层下界岩）才看得出"草皮"的层次，
-- 顶面是均匀菌丝色，平铺成方块后就是一坨看不出结构的纯色块。
    { "MCFN_BLOCK_CRIMSON_NYLIUM", "/ui/block/crimson_nylium_side.png" },
    { "MCFN_BLOCK_WARPED_NYLIUM", "/ui/block/warped_nylium_side.png" },
    { "MCFN_BLOCK_CRIMSON_STEM", "/ui/block/crimson_stem.png" },
    { "MCFN_BLOCK_CRIMSON_PLANKS", "/ui/block/crimson_planks.png" },
    { "MCFN_BLOCK_NETHER_WART_BLOCK", "/ui/block/nether_wart_block.png" },
    { "MCFN_BLOCK_SHROOMLIGHT", "/ui/block/shroomlight.png" },
    { "MCFN_BLOCK_ANCIENT_DEBRIS", "/ui/block/ancient_debris.png" },
    { "MCFN_BLOCK_CRYING_OBSIDIAN", "/ui/block/crying_obsidian.png" },
    { "MCFN_BLOCK_NETHER_SPROUTS", "/ui/block/nether_sprouts.png" },
-- 群系补充方块（V0.8）：诡异森林 / 绯红森林 / 玄武岩三角洲 / 灵魂沙峡谷 / 堡垒遗迹
    { "MCFN_BLOCK_WARPED_STEM", "/ui/block/warped_stem.png" },
    { "MCFN_BLOCK_WARPED_PLANKS", "/ui/block/warped_planks.png" },
    { "MCFN_BLOCK_WARPED_WART_BLOCK", "/ui/block/warped_wart_block.png" },
    { "MCFN_BLOCK_WARPED_ROOTS", "/ui/block/warped_roots.png" },
    { "MCFN_BLOCK_CRIMSON_ROOTS", "/ui/block/crimson_roots.png" },
    { "MCFN_BLOCK_TWISTING_VINES", "/ui/block/twisting_vines.png" },
    { "MCFN_BLOCK_WEEPING_VINES", "/ui/block/weeping_vines.png" },
    { "MCFN_BLOCK_CRIMSON_FUNGUS", "/ui/block/crimson_fungus.png" },
    { "MCFN_BLOCK_WARPED_FUNGUS", "/ui/block/warped_fungus.png" },
    { "MCFN_BLOCK_POLISHED_BASALT", "/ui/block/polished_basalt.png" },
    { "MCFN_BLOCK_SMOOTH_BASALT", "/ui/block/smooth_basalt.png" },
    { "MCFN_BLOCK_BONE_BLOCK", "/ui/block/bone_block.png" },
    { "MCFN_BLOCK_GILDED_BLACKSTONE", "/ui/block/gilded_blackstone.png" },
    { "MCFN_BLOCK_CRACKED_NETHER_BRICKS", "/ui/block/cracked_nether_bricks.png" },
    { "MCFN_BLOCK_RED_NETHER_BRICKS", "/ui/block/red_nether_bricks.png" },
-- 菌木补全：去皮菌柄 / 菌丝 / 去皮菌丝（菌丝与菌柄同皮，去皮菌丝与去皮菌柄同皮）
    { "MCFN_BLOCK_STRIPPED_CRIMSON_STEM", "/ui/block/stripped_crimson_stem.png" },
    { "MCFN_BLOCK_STRIPPED_WARPED_STEM", "/ui/block/stripped_warped_stem.png" },
    { "MCFN_BLOCK_CRIMSON_HYPHAE", "/ui/block/crimson_hyphae.png" },
    { "MCFN_BLOCK_WARPED_HYPHAE", "/ui/block/warped_hyphae.png" },
    { "MCFN_BLOCK_STRIPPED_CRIMSON_HYPHAE", "/ui/block/stripped_crimson_hyphae.png" },
    { "MCFN_BLOCK_STRIPPED_WARPED_HYPHAE", "/ui/block/stripped_warped_hyphae.png" },
}
-- 逐张登记并统计成功数：少一张图只影响那一种方块的外观，不影响其它模组
local registered = 0
local i
for i = 1, #BLOCK_SPRITES do
    if RegisterSprite(BLOCK_SPRITES[i][1], BLOCK_SPRITES[i][2]) then
        registered = registered + 1
    end
end
DbLog("MCF Nether: sprites " .. registered .. "/" .. #BLOCK_SPRITES)
-- 物品栏图标：_MCF 的掉落物按 "MCF_ICON_<方块名>" 找图标（script/01_bootstrap.lua 的
-- mcf_api_GetBlockDrops）。不登记的话工作台 / 快捷栏每次刷新都会刷
-- "Error: loading texture MCF_ICON_xxx.jpg"，那些物品格子也会是空白。
-- 图标用 ui/block/icon/ 下的 64×64 等距立方体（平铺图当图标只是一块纯色方片，
-- 与核心物品的等距图标风格不一致）。图标由模组根的 gen_block_icons.py 生成，
-- 尺寸和 _MCF/ui/block/icon 里的核心图标一致，混在同一个格子里不会一大一小。
local ICON_PREFIX = "MCFN_BLOCK_"
-- 这三个方块的核心物品（远古残骸 / 末地石 / 哭泣的黑曜石）已经由 _MCF/db/sprites.lua
-- 登记过 MCF_ICON_<名字>，重复登记只会让引擎在加载期打 "duplicate sprite name" 警告。
local CORE_ICONS = { ANCIENT_DEBRIS = true, CRYING_OBSIDIAN = true, END_STONE = true }
-- ★ 图标文件名不等于世界贴图文件名：菌岩的世界贴图换成了 *_side.png，
--   但 icon/ 目录下只有等距立方体 crimson_nylium.png —— 直接按贴图名替换目录
--   会去找不存在的 icon/crimson_nylium_side.png，物品格子就变空白。
--   这里统一把 "_side" 从图标文件名里去掉，图标始终指向立方体那张。
local function IconFileOf(spriteFile)
    local name = string.gsub(spriteFile, "^/ui/block/", "")
    name = string.gsub(name, "_side%.png$", ".png")
    return "/ui/block/icon/" .. name
end
local icons = 0
for i = 1, #BLOCK_SPRITES do
    local spriteName = BLOCK_SPRITES[i][1]
    if type(spriteName) == "string" and string.sub(spriteName, 1, #ICON_PREFIX) == ICON_PREFIX
        and CORE_ICONS[string.sub(spriteName, #ICON_PREFIX + 1)] ~= true then
        local iconFile = IconFileOf(BLOCK_SPRITES[i][2])
        if RegisterSprite("MCF_ICON_" .. string.sub(spriteName, #ICON_PREFIX + 1), iconFile) then
            icons = icons + 1
        end
    end
end
DbLog("MCF Nether: item icons " .. icons .. "/" .. #BLOCK_SPRITES)
-- 下界石英物品图标（挖掘石英矿的产物，不是方块）：16x16 原图最近邻放大 8 倍。
-- 物品栏优先用 MCF_ICON_<名字>，掉落物在世界里也用它，所以放在 db 阶段注册。
RegisterSprite("MCF_ICON_QUARTZ", "/ui/item/quartz.png")
-- ★ 木门 / 木告示牌的纯物品图标已删除（用户需求：这批装饰物品属于被错误添加，
--   物品定义与合成配方都已移除）。这里不再注册 MCF_ICON_CRIMSON_DOOR 之类的图标；
--   ui/block/icon/ 下的图片留着不碍事，将来要恢复只要把物品和这段注册一起加回来。
-- 传送门：源图 16x512 = 32 帧 16x16 动画。
-- 世界帧 128x128（与其它方块贴图一致）；屏幕帧 256x256（16x16 平铺，全屏特效）。
-- 不放进 BLOCK_SPRITES：传送门没有物品形态，避免图标生成器去找不存在的 icon。
local portalFrames, portalScreen = 0, 0
local function RegisterPortal(frame)
    local okWorld = RegisterSprite(string.format("MCFN_BLOCK_NETHER_PORTAL_%02d", frame),
        string.format("/ui/block/portal/nether_portal_%02d.png", frame))
    local okScreen = RegisterSprite(string.format("MCFN_FX_PORTAL_%02d", frame),
        string.format("/ui/fx/portal/nether_portal_screen_%02d.png", frame))
    if okWorld then portalFrames = portalFrames + 1 end
    if okScreen then portalScreen = portalScreen + 1 end
end
RegisterSprite("MCFN_BLOCK_NETHER_PORTAL", "/ui/block/portal/nether_portal_00.png")
RegisterSprite("MCFN_FX_PORTAL", "/ui/fx/portal/nether_portal_screen_00.png")
local portalFrame = 0
for portalFrame = 0, 31 do
    RegisterPortal(portalFrame)
end
DbLog("MCF Nether: portal frames " .. portalFrames .. "/32 screen " .. portalScreen .. "/32")
