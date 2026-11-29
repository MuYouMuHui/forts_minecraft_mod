-- 手持工具：下界合金锄头（配件组件）
--   锄头是本模组攻击距离最远的近战武器（见 modules/items/config/config.lua 的 HOES 表），
--   贴图比镐长一点（0.95 格），拿在手上能看出"长了半截"。
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-netherite-hoe", "tool_netherite_hoe.png", 0.75, -0.54)
