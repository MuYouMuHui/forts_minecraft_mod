--  Registry 模块装配：物品 / 方块 / 配方 / 武器护甲分类 / 效果回调的唯一注册入口
--
--  对外契约（都在全局命名空间，稳着别改）：
--      mcf_register_item / mcf_register_block / mcf_register_recipe /
--      mcf_register_smelting / mcf_register_weapon / mcf_register_armor /
--      mcf_register_effect / mcf_register_many
--      mcf_registry_list / mcf_registry_get / mcf_registry_count /
--      mcf_registry_remove / mcf_registry_tags / mcf_registry_revision /
--      mcf_registry_summary / mcf_registry_hooks / mcf_registry_errors
--      mcf_effect_bind / mcf_effect_unbind / mcf_effect_emit / mcf_effect_count
--      mcf_registry_queue / mcf_registry_drain
--
--  加载顺序：必须早于 items / blocks / players —— 后者往这里 AddSink。
MCFModules = MCFModules or {}
MCFModules.registry = MCFModules.registry or {}
local SID = MCF_SID
SID.Load("modules/registry/script/01_core.lua")
SID.Load("modules/registry/script/02_spec.lua")
SID.Load("modules/registry/script/03_effects.lua")
SID.Load("modules/registry/script/04_api.lua")
SID.Load("modules/registry/script/05_queue.lua")
SID.Load("modules/registry/script/06_sinks.lua")
