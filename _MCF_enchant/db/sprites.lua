dofile(path .. "/sid.lua")
-- db 阶段精灵登记：引擎只认 <模组根>/db/sprites.lua 这个文件名。
-- 本模组自己注册全部表现资源（图标 / 方块 / 附魔闪光帧），核心模组与家族其它
-- 模组只引用名字，不重复登记 —— 引擎对同名精灵只认第一次注册。
local ROOT = path
-- Sprite 接口在 db 阶段可能还没绑定：先载入官方 uihelper 再取
if type(Sprite) ~= "function" then
    MCF_Invoke(dofile, "ui/uihelper.lua")
end
-- db 阶段日志：拿不到日志接口就静默，一张贴图出错不能连累整个模组数据库
local function DbLog(msg)
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        MCF_Invoke(MCFLog.Write, "", msg, true)
        return
    end
    if type(LogToFile) == "function" then
        pcall(LogToFile, msg)
        return
    end
    if type(Log) == "function" then pcall(Log, msg) end
end
local registered = 0
local failed = 0
-- 登记一张贴图：名字 + 模组内绝对路径（ROOT 之后的部分以 / 开头）
local function RegisterSprite(name, file)
    if type(Sprite) ~= "function" or type(Sprites) ~= "table" then
        failed = failed + 1
        return false
    end
    local ok, sprite = MCF_Invoke(Sprite, name, ROOT .. file)
    if not ok or sprite == nil then
        failed = failed + 1
        DbLog("MCFE: sprite missing: " .. tostring(name) .. " (" .. tostring(file) .. ")")
        return false
    end
    if not MCF_Invoke(table.insert, Sprites, sprite) then
        failed = failed + 1
        DbLog("MCFE: sprite insert failed: " .. tostring(name))
        return false
    end
    registered = registered + 1
    return true
end
-- 附魔书清单：db 阶段由引擎直接装载本文件，内部再 dofile 会被判为"运行时"并拒绝，
-- 所以这张表必须写死（与 _MCF/db/sprites.lua 硬编码 GEAR_SPRITES 同一口径）。
-- 增删词条时这里与 config/enchants.lua 的 Books 必须同步改。
local BOOK_IDS = {
    "sharpness", "smite", "bane_of_arthropods", "knockback", "fire_aspect",
    "looting", "sweeping", "efficiency", "silk_touch", "fortune",
    "unbreaking", "mending", "power", "punch", "flame",
    "infinity", "quick_charge", "piercing", "loyalty", "impaling",
    "protection", "fire_protection", "projectile_protection", "blast_protection",
}
-- 物品图标：三叉戟 + 24 本附魔书
RegisterSprite("MCF_ICON_TRIDENT", "/ui/item/trident.png")
local bookCount, bookOk = #BOOK_IDS, 0
local i
for i = 1, bookCount do
    local id = BOOK_IDS[i]
    if type(id) == "string" and id ~= "" then
        if RegisterSprite("MCF_ICON_BOOK_" .. string.upper(id), "/ui/book/" .. id .. ".png") then
            bookOk = bookOk + 1
        end
    end
end
DbLog("MCFE: book icons " .. bookOk .. "/" .. bookCount)
-- 设备方块的世界贴图与物品栏等距图标
local BLOCKS = { "enchanting_table", "anvil", "bookshelf" }
for i = 1, #BLOCKS do
    local name = BLOCKS[i]
    local upper = string.upper(name)
    RegisterSprite("MCFE_BLOCK_" .. upper, "/ui/block/" .. name .. ".png")
    RegisterSprite("MCFE_ICON_" .. upper, "/ui/block/icon/" .. name .. ".png")
-- 方块掉落同步会按物品名派生 MCF_ICON_<大写名>，这里登记成同一张等距图标：
-- 不登记引擎会去加载 MCF_ICON_ANVIL.jpg（不存在）并刷 "loading texture" 报错。
    RegisterSprite("MCF_ICON_" .. upper, "/ui/block/icon/" .. name .. ".png")
end
-- 容器面板底图（MC 原版 gui/container 的 2 倍放大版）
RegisterSprite("MCFE_UI_ENCHANT_TABLE", "/ui/table/enchanting_table_2x.png")
RegisterSprite("MCFE_UI_ANVIL", "/ui/table/anvil_2x.png")
-- 附魔闪光遮罩帧：核心模组的槽位绘制按 "<系列>_F01".."_F45" 取帧，
-- 系列名必须与物品定义 def.glint 逐字一致，否则那件装备只是不闪，不报错。
local GLINT_FRAMES = 45
local function RegisterGlintSeries(series, dir, fileName)
    if type(series) ~= "string" or series == "" then return 0 end
    local n = 0
    local f
    for f = 1, GLINT_FRAMES do
        local tag = string.format("%02d", f)
        local file = string.format("/ui/glint/%s_F%s.png", fileName or series, tag)
        if dir ~= nil then
            file = string.format("/ui/glint/%s/%s_F%s.png", dir, fileName or series, tag)
        end
        if RegisterSprite(series .. "_F" .. tag, file) then n = n + 1 end
    end
    return n
end
-- 附魔书共用一套闪光（书本身没有按词条区分的遮罩）
local glintOk = RegisterGlintSeries("MCF_GLINT_BOOK", nil, "MCF_GLINT_BOOK")
-- 装备闪光：近战 / 工具 / 弩 / 三叉戟逐件一套
local GEAR_SERIES = {
    "BOW", "TRIDENT", "CROSSBOW_STANDBY",
    "WOODEN_SWORD", "STONE_SWORD", "COPPER_SWORD", "IRON_SWORD",
    "GOLDEN_SWORD", "DIAMOND_SWORD", "NETHERITE_SWORD",
    "WOODEN_PICKAXE", "STONE_PICKAXE", "COPPER_PICKAXE", "IRON_PICKAXE",
    "GOLDEN_PICKAXE", "DIAMOND_PICKAXE", "NETHERITE_PICKAXE",
    "WOODEN_AXE", "STONE_AXE", "COPPER_AXE", "IRON_AXE",
    "GOLDEN_AXE", "DIAMOND_AXE", "NETHERITE_AXE",
    "WOODEN_SHOVEL", "STONE_SHOVEL", "COPPER_SHOVEL", "IRON_SHOVEL",
    "GOLDEN_SHOVEL", "DIAMOND_SHOVEL", "NETHERITE_SHOVEL",
    "WOODEN_HOE", "STONE_HOE", "COPPER_HOE", "IRON_HOE",
    "GOLDEN_HOE", "DIAMOND_HOE", "NETHERITE_HOE",
}
for i = 1, #GEAR_SERIES do
    glintOk = glintOk + RegisterGlintSeries("MCF_GLINT_" .. GEAR_SERIES[i], nil,
        "MCF_GLINT_" .. GEAR_SERIES[i])
end
-- 弩的闪光资产只有 standby 一套，但物品 id 是 crossbow / crossbow_loaded：
-- 核心模组按物品名自动解析出 MCF_GLINT_CROSSBOW[_LOADED]，这里登记别名指向同一批文件
for _, alias in ipairs({ "MCF_GLINT_CROSSBOW", "MCF_GLINT_CROSSBOW_LOADED" }) do
    glintOk = glintOk + RegisterGlintSeries(alias, nil, "MCF_GLINT_CROSSBOW_STANDBY")
end
DbLog("MCFE: sprites registered " .. registered .. " failed " .. failed
    .. " glint " .. glintOk)
-- db 阶段之后的脚本（根 script.lua / scripts/*）不能可靠地 dofile 配置：
-- 引擎只允许在"初始化阶段"调 dofile，晚于它的调用会被拒绝并返回 nil。
-- 这里把 db 阶段唯一能拿到的静态信息（附魔书清单）挂到全局，供注册模块读取。
_G.MCF_ENCHANT_BOOK_IDS = BOOK_IDS
