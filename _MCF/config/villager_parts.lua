-- config/villager_parts.lua —— 村民分段部件索引：贴图 / 特效 / 长度 / 层深（纯数据）
-- 由 tools/villager_parts_gen.py 生成，改贴图口径请改 tools/villager_skin_spec.json 后重跑脚本
MCFVillagerParts = {
    Canvas = 128,          -- 部件特效的默认画布高（未在条目里给 canvas 时用它）
--  基础层：所有村民都有
    Base = {
        head = { effect = "villager_base_head.lua", flip = "villager_base_head_flip.lua", len = 0.56, z = -0.26, texH = 240 },
        nose = { effect = "villager_base_nose.lua", len = 0.224, z = -0.28, texH = 96 },
    },
--  衣服样式层：key = 样式 id（群系 7 种），只有存在的部件才写
    Styles = {
        desert = {
            body = { effect = "villager_style_desert_body.lua", flip = "villager_style_desert_body_flip.lua", len = 0.672, z = -0.44, texH = 288 },
            leg = { effect = "villager_style_desert_leg.lua", len = 0.672, z = -0.3, texH = 288 },
            arm = { effect = "villager_style_desert_arm.lua", flip = "villager_style_desert_arm_flip.lua", len = 0.448, z = -0.1, texH = 192 },
            skirt = { effect = "villager_style_desert_skirt.lua", flip = "villager_style_desert_skirt_flip.lua", len = 0.616, z = -0.4, texH = 264 },
            head_outer = { effect = "villager_style_desert_head.lua", flip = "villager_style_desert_head_flip.lua", len = 0.56, z = -0.265, texH = 240 },
        },
        jungle = {
            body = { effect = "villager_style_jungle_body.lua", flip = "villager_style_jungle_body_flip.lua", len = 0.672, z = -0.44, texH = 288 },
            leg = { effect = "villager_style_jungle_leg.lua", flip = "villager_style_jungle_leg_flip.lua", len = 0.672, z = -0.3, texH = 288 },
            arm = { effect = "villager_style_jungle_arm.lua", flip = "villager_style_jungle_arm_flip.lua", len = 0.448, z = -0.1, texH = 192 },
            skirt = { effect = "villager_style_jungle_skirt.lua", flip = "villager_style_jungle_skirt_flip.lua", len = 0.616, z = -0.4, texH = 264 },
        },
        plains = {
            body = { effect = "villager_style_plains_body.lua", flip = "villager_style_plains_body_flip.lua", len = 0.672, z = -0.44, texH = 288 },
            leg = { effect = "villager_style_plains_leg.lua", flip = "villager_style_plains_leg_flip.lua", len = 0.672, z = -0.3, texH = 288 },
            arm = { effect = "villager_style_plains_arm.lua", flip = "villager_style_plains_arm_flip.lua", len = 0.448, z = -0.1, texH = 192 },
            skirt = { effect = "villager_style_plains_skirt.lua", flip = "villager_style_plains_skirt_flip.lua", len = 0.616, z = -0.4, texH = 264 },
        },
        savanna = {
            body = { effect = "villager_style_savanna_body.lua", flip = "villager_style_savanna_body_flip.lua", len = 0.672, z = -0.44, texH = 288 },
            leg = { effect = "villager_style_savanna_leg.lua", len = 0.672, z = -0.3, texH = 288 },
            arm = { effect = "villager_style_savanna_arm.lua", flip = "villager_style_savanna_arm_flip.lua", len = 0.448, z = -0.1, texH = 192 },
            skirt = { effect = "villager_style_savanna_skirt.lua", flip = "villager_style_savanna_skirt_flip.lua", len = 0.616, z = -0.4, texH = 264 },
            head_outer = { effect = "villager_style_savanna_head.lua", flip = "villager_style_savanna_head_flip.lua", len = 0.56, z = -0.265, texH = 240 },
        },
        snow = {
            body = { effect = "villager_style_snow_body.lua", flip = "villager_style_snow_body_flip.lua", len = 0.672, z = -0.44, texH = 288 },
            leg = { effect = "villager_style_snow_leg.lua", flip = "villager_style_snow_leg_flip.lua", len = 0.672, z = -0.3, texH = 288 },
            arm = { effect = "villager_style_snow_arm.lua", flip = "villager_style_snow_arm_flip.lua", len = 0.448, z = -0.1, texH = 192 },
            skirt = { effect = "villager_style_snow_skirt.lua", flip = "villager_style_snow_skirt_flip.lua", len = 0.616, z = -0.4, texH = 264 },
            head_outer = { effect = "villager_style_snow_head.lua", flip = "villager_style_snow_head_flip.lua", len = 0.56, z = -0.265, texH = 240 },
        },
        swamp = {
            body = { effect = "villager_style_swamp_body.lua", flip = "villager_style_swamp_body_flip.lua", len = 0.672, z = -0.44, texH = 288 },
            leg = { effect = "villager_style_swamp_leg.lua", flip = "villager_style_swamp_leg_flip.lua", len = 0.672, z = -0.3, texH = 288 },
            arm = { effect = "villager_style_swamp_arm.lua", flip = "villager_style_swamp_arm_flip.lua", len = 0.448, z = -0.1, texH = 192 },
            skirt = { effect = "villager_style_swamp_skirt.lua", flip = "villager_style_swamp_skirt_flip.lua", len = 0.616, z = -0.4, texH = 264 },
            head_outer = { effect = "villager_style_swamp_head.lua", flip = "villager_style_swamp_head_flip.lua", len = 0.56, z = -0.265, texH = 240 },
        },
        taiga = {
            body = { effect = "villager_style_taiga_body.lua", flip = "villager_style_taiga_body_flip.lua", len = 0.672, z = -0.44, texH = 288 },
            leg = { effect = "villager_style_taiga_leg.lua", flip = "villager_style_taiga_leg_flip.lua", len = 0.672, z = -0.3, texH = 288 },
            arm = { effect = "villager_style_taiga_arm.lua", flip = "villager_style_taiga_arm_flip.lua", len = 0.448, z = -0.1, texH = 192 },
            skirt = { effect = "villager_style_taiga_skirt.lua", flip = "villager_style_taiga_skirt_flip.lua", len = 0.616, z = -0.4, texH = 264 },
            head_outer = { effect = "villager_style_taiga_head.lua", flip = "villager_style_taiga_head_flip.lua", len = 0.56, z = -0.265, texH = 240 },
        },
    },
--  职业层：key = 职业 id（13 种），按源目录里真实存在的图写，缺的部位不要编
    Works = {
        armorer = {
            body = { effect = "villager_work_armorer_body.lua", flip = "villager_work_armorer_body_flip.lua", len = 0.672, z = -0.445, texH = 288 },
            arm = { effect = "villager_work_armorer_arm.lua", flip = "villager_work_armorer_arm_flip.lua", len = 0.448, z = -0.105, texH = 192 },
            skirt = { effect = "villager_work_armorer_skirt.lua", flip = "villager_work_armorer_skirt_flip.lua", len = 0.616, z = -0.42, texH = 264 },
            head_outer = { effect = "villager_work_armorer_head.lua", flip = "villager_work_armorer_head_flip.lua", len = 0.56, z = -0.27, texH = 240 },
        },
        butcher = {
            body = { effect = "villager_work_butcher_body.lua", flip = "villager_work_butcher_body_flip.lua", len = 0.672, z = -0.445, texH = 288 },
            skirt = { effect = "villager_work_butcher_skirt.lua", flip = "villager_work_butcher_skirt_flip.lua", len = 0.616, z = -0.42, texH = 264 },
            head_outer = { effect = "villager_work_butcher_head.lua", flip = "villager_work_butcher_head_flip.lua", len = 0.56, z = -0.27, texH = 240 },
        },
        cartographer = {
            body = { effect = "villager_work_cartographer_body.lua", flip = "villager_work_cartographer_body_flip.lua", len = 0.672, z = -0.445, texH = 288 },
            skirt = { effect = "villager_work_cartographer_skirt.lua", flip = "villager_work_cartographer_skirt_flip.lua", len = 0.616, z = -0.42, texH = 264 },
        },
        cleric = {
            body = { effect = "villager_work_cleric_body.lua", flip = "villager_work_cleric_body_flip.lua", len = 0.672, z = -0.445, texH = 288 },
            skirt = { effect = "villager_work_cleric_skirt.lua", flip = "villager_work_cleric_skirt_flip.lua", len = 0.616, z = -0.42, texH = 264 },
            head_outer = { effect = "villager_work_cleric_head.lua", flip = "villager_work_cleric_head_flip.lua", len = 0.56, z = -0.27, texH = 240 },
        },
        farmer = {
            skirt = { effect = "villager_work_farmer_skirt.lua", flip = "villager_work_farmer_skirt_flip.lua", len = 0.616, z = -0.42, texH = 264 },
            head_outer = { effect = "villager_work_farmer_head.lua", flip = "villager_work_farmer_head_flip.lua", len = 0.392, z = -0.27, texH = 168 },
        },
        fisherman = {
            body = { effect = "villager_work_fisherman_body.lua", flip = "villager_work_fisherman_body_flip.lua", len = 0.672, z = -0.445, texH = 288 },
            skirt = { effect = "villager_work_fisherman_skirt.lua", flip = "villager_work_fisherman_skirt_flip.lua", len = 0.616, z = -0.42, texH = 264 },
            head_outer = { effect = "villager_work_fisherman_head.lua", flip = "villager_work_fisherman_head_flip.lua", len = 0.224, z = -0.27, texH = 96 },
        },
        fletcher = {
            skirt = { effect = "villager_work_fletcher_skirt.lua", flip = "villager_work_fletcher_skirt_flip.lua", len = 0.616, z = -0.42, texH = 264 },
            head_outer = { effect = "villager_work_fletcher_head.lua", flip = "villager_work_fletcher_head_flip.lua", len = 0.56, z = -0.27, texH = 240 },
        },
        leatherworker = {
            body = { effect = "villager_work_leatherworker_body.lua", flip = "villager_work_leatherworker_body_flip.lua", len = 0.672, z = -0.445, texH = 288 },
            arm = { effect = "villager_work_leatherworker_arm.lua", flip = "villager_work_leatherworker_arm_flip.lua", len = 0.448, z = -0.105, texH = 192 },
            skirt = { effect = "villager_work_leatherworker_skirt.lua", flip = "villager_work_leatherworker_skirt_flip.lua", len = 0.616, z = -0.42, texH = 264 },
        },
        librarian = {
            body = { effect = "villager_work_librarian_body.lua", flip = "villager_work_librarian_body_flip.lua", len = 0.672, z = -0.445, texH = 288 },
            skirt = { effect = "villager_work_librarian_skirt.lua", flip = "villager_work_librarian_skirt_flip.lua", len = 0.616, z = -0.42, texH = 264 },
            head_outer = { effect = "villager_work_librarian_head.lua", flip = "villager_work_librarian_head_flip.lua", len = 0.56, z = -0.27, texH = 240 },
        },
        mason = {
            body = { effect = "villager_work_mason_body.lua", flip = "villager_work_mason_body_flip.lua", len = 0.672, z = -0.445, texH = 288 },
            arm = { effect = "villager_work_mason_arm.lua", flip = "villager_work_mason_arm_flip.lua", len = 0.448, z = -0.105, texH = 192 },
            skirt = { effect = "villager_work_mason_skirt.lua", flip = "villager_work_mason_skirt_flip.lua", len = 0.616, z = -0.42, texH = 264 },
        },
        shepherd = {
            body = { effect = "villager_work_shepherd_body.lua", len = 0.672, z = -0.445, texH = 288 },
            skirt = { effect = "villager_work_shepherd_skirt.lua", flip = "villager_work_shepherd_skirt_flip.lua", len = 0.616, z = -0.42, texH = 264 },
            head_outer = { effect = "villager_work_shepherd_head.lua", flip = "villager_work_shepherd_head_flip.lua", len = 0.56, z = -0.27, texH = 240 },
        },
        toolsmith = {
            body = { effect = "villager_work_toolsmith_body.lua", flip = "villager_work_toolsmith_body_flip.lua", len = 0.672, z = -0.445, texH = 288 },
            skirt = { effect = "villager_work_toolsmith_skirt.lua", flip = "villager_work_toolsmith_skirt_flip.lua", len = 0.616, z = -0.42, texH = 264 },
        },
        weaponsmith = {
            body = { effect = "villager_work_weaponsmith_body.lua", flip = "villager_work_weaponsmith_body_flip.lua", len = 0.672, z = -0.445, texH = 288 },
            arm = { effect = "villager_work_weaponsmith_arm.lua", flip = "villager_work_weaponsmith_arm_flip.lua", len = 0.448, z = -0.105, texH = 192 },
            skirt = { effect = "villager_work_weaponsmith_skirt.lua", flip = "villager_work_weaponsmith_skirt_flip.lua", len = 0.616, z = -0.42, texH = 264 },
        },
    },
}
return MCFVillagerParts
