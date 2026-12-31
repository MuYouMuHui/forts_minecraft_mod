dofile(path .. "/sid.lua")
-- _MCF_players / db/sprites.lua —— 背包 UI 精灵（数据库阶段）
-- 这些 PNG 已由工具从 Minecraft 资源包按最近邻居（NEAREST）放大 2 倍，
-- 运行时不再缩放，避免线性过滤把像素糊掉。
-- 改完这个文件必须完全重启 Forts。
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
local function Register(name, file)
    if type(Sprite) ~= "function" or type(Sprites) ~= "table" then return false end
    local okSprite, sprite = MCF_Invoke(Sprite, name, path .. file)
    if not okSprite or sprite == nil then
        DbLog("MCF.Players: sprite missing: " .. name)
        return false
    end
    local ok = MCF_Invoke(table.insert, Sprites, sprite)
    if not ok then
        DbLog("MCF.Players: sprite failed: " .. name)
    end
    return ok
end
Register("MCFP_INV_BG", "/ui/inventory_2x.png")
Register("MCFP_INV_BG_1", "/ui/inventory_1x.png")
Register("MCFP_INV_BG_2", "/ui/inventory_2x.png")
Register("MCFP_INV_BG_3", "/ui/inventory_3x.png")
Register("MCFP_INV_BG_4", "/ui/inventory_4x.png")
Register("MCFP_SLOT", "/ui/slot_2x.png")
Register("MCFP_HOTBAR", "/ui/hotbar_2x.png")
Register("MCFP_HOTBAR_SEL", "/ui/hotbar_selection_2x.png")
Register("MCFP_EMPTY", "/ui/empty.png")
-- 提示框纯色底板
Register("MCFP_TIP_SOLID", "/ui/tip_solid.png")
-- 背包格子悬停框（和格子同尺寸的白框）
Register("MCFP_HOVER_1", "/ui/hover_border_1x.png")
Register("MCFP_HOVER_2", "/ui/hover_border_2x.png")
Register("MCFP_HOVER_3", "/ui/hover_border_3x.png")
Register("MCFP_HOVER_4", "/ui/hover_border_4x.png")
-- 默认用 2x（和背包默认缩放一致），UI 会按实际 scale 换图
Register("MCFP_HOVER_BORDER", "/ui/hover_border_2x.png")
-- 三属性状态图标：护甲 / 饱食度 / 生命
Register("MCFP_HUD_HEART_FULL",  "/ui/hud_heart_full.png")
Register("MCFP_HUD_HEART_HALF",  "/ui/hud_heart_half.png")
Register("MCFP_HUD_HEART_EMPTY", "/ui/hud_heart_empty.png")
-- 伤害吸收（金心）：满 / 半 / 空
Register("MCFP_HUD_HEART_GOLD_FULL",  "/ui/hud_heart_gold_full.png")
Register("MCFP_HUD_HEART_GOLD_HALF",  "/ui/hud_heart_gold_half.png")
Register("MCFP_HUD_HEART_GOLD_EMPTY", "/ui/hud_heart_gold_empty.png")
Register("MCFP_HUD_ARMOR_FULL",  "/ui/hud_armor_full.png")
Register("MCFP_HUD_ARMOR_HALF",  "/ui/hud_armor_half.png")
Register("MCFP_HUD_ARMOR_EMPTY", "/ui/hud_armor_empty.png")
Register("MCFP_HUD_FOOD_FULL",   "/ui/hud_food_full.png")
Register("MCFP_HUD_FOOD_HALF",   "/ui/hud_food_half.png")
Register("MCFP_HUD_FOOD_EMPTY",  "/ui/hud_food_empty.png")
-- 水中窒息条（氧气泡）—— 满 / 破裂 / 空
Register("MCFP_HUD_AIR_FULL",     "/ui/hud_air_full.png")
Register("MCFP_HUD_AIR_BURSTING", "/ui/hud_air_bursting.png")
Register("MCFP_HUD_AIR_EMPTY",    "/ui/hud_air_empty.png")
-- BUFF 列表图标（scripts/player/buffbar.lua 用）
Register("MCFP_BUFF_FIRE",     "/ui/buff/fire.png")
Register("MCFP_BUFF_SPEED",    "/ui/buff/speed.png")
Register("MCFP_BUFF_SLOWNESS", "/ui/buff/slowness.png")
Register("MCFP_BUFF_STRENGTH", "/ui/buff/strength.png")
Register("MCFP_BUFF_WEAKNESS", "/ui/buff/weakness.png")
Register("MCFP_BUFF_REGEN",    "/ui/buff/regeneration.png")
Register("MCFP_BUFF_RESISTANCE", "/ui/buff/resistance.png")
-- 金苹果体系新增：伤害吸收 / 抗火
Register("MCFP_BUFF_ABSORPTION", "/ui/buff/absorption.png")
Register("MCFP_BUFF_FIRE_RESIST", "/ui/buff/fire_resistance.png")
Register("MCFP_BUFF_DEFAULT",  "/ui/buff/default.png")
-- 药水体系效果图标（modules/potions/01_registry.lua 的效果表按这些名字取图）
Register("MCFP_BUFF_JUMP",      "/ui/buff/jump_boost.png")
Register("MCFP_BUFF_POISON",    "/ui/buff/poison.png")
Register("MCFP_BUFF_WATER",     "/ui/buff/water_breathing.png")
Register("MCFP_BUFF_NIGHT",     "/ui/buff/night_vision.png")
Register("MCFP_BUFF_INVIS",     "/ui/buff/invisibility.png")
Register("MCFP_BUFF_SLOWFALL",  "/ui/buff/slow_falling.png")
Register("MCFP_BUFF_FATIGUE",   "/ui/buff/mining_fatigue.png")
-- 着火时盖在人物身上的火焰（世界坐标系，8 帧循环，scripts/player/buffbar.lua 用）。
-- 两套主题，由 config/buffbar.lua 的 fireTheme 选：
-- fireTheme = "vanilla"（默认）→ MCF_FX_FIRE_0..7：原版 MC「生物着火」贴图
-- block/fire_0.png 的 16x512 动画条（32 帧 16x16），按 .mcmeta 的播放顺序
-- 16..31,0..15 每 4 帧取一张，最近邻放大 8 倍到 128x128（硬边像素，无光晕）。
-- fireTheme = "campfire" → MCF_FX_CAMP_0..7：桌面的 campfire_fire1..8.png。
-- 生成脚本：_MCF/ui/fx/_src/make_fire_frames.ps1（改素材后重跑即可）
Register("MCF_FX_FIRE_0", "/ui/fx/fire_0.png")
Register("MCF_FX_FIRE_1", "/ui/fx/fire_1.png")
Register("MCF_FX_FIRE_2", "/ui/fx/fire_2.png")
Register("MCF_FX_FIRE_3", "/ui/fx/fire_3.png")
Register("MCF_FX_FIRE_4", "/ui/fx/fire_4.png")
Register("MCF_FX_FIRE_5", "/ui/fx/fire_5.png")
Register("MCF_FX_FIRE_6", "/ui/fx/fire_6.png")
Register("MCF_FX_FIRE_7", "/ui/fx/fire_7.png")
Register("MCF_FX_CAMP_0", "/ui/fx/camp_0.png")
Register("MCF_FX_CAMP_1", "/ui/fx/camp_1.png")
Register("MCF_FX_CAMP_2", "/ui/fx/camp_2.png")
Register("MCF_FX_CAMP_3", "/ui/fx/camp_3.png")
Register("MCF_FX_CAMP_4", "/ui/fx/camp_4.png")
Register("MCF_FX_CAMP_5", "/ui/fx/camp_5.png")
Register("MCF_FX_CAMP_6", "/ui/fx/camp_6.png")
Register("MCF_FX_CAMP_7", "/ui/fx/camp_7.png")