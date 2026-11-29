MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
local SID = MCF_SID
SID.Load("config/control.lua")
SID.Load("config/vitals.lua")
SID.Load("config/vitalsbar.lua")
SID.Load("config/worldbar.lua")
-- 鼠标跟随的攻击蓄力条（白色进度条；鼠标指着方块时自动隐藏）
SID.Load("config/attackbar.lua")
-- 左侧 BUFF 列表 + 身上火焰叠加层
SID.Load("config/buffbar.lua")
SID.Load("config/playersync.lua")
SID.Load("config/inventory.lua")
-- 提示框（hover tooltip）通用配色 / 尺寸：背包与 JEI 共用这一份真源。
-- 必须在 inventory.lua 之后载入，才能覆盖它里面的同名字段。
SID.Load("config/tooltip.lua")
-- JEI 右侧物品列表 / 配方书（scripts/player/ui/08_jei.lua 读它）
SID.Load("config/jei.lua")
-- NEI 界面几何（九宫格拼装的尺寸真源）
SID.Load("config/nei.lua")
SID.Load("config/hotbar.lua")
SID.Load("config/actor.lua")
SID.Load("config/camera.lua")
SID.Load("config/rig.lua")
SID.Load("config/components.lua")
SID.Load("config/anim.lua")
-- 低血量 / 低饱食度的上下跳动（纯本机表现参数，被 rig/actor/04_shake.lua 读）
SID.Load("config/shake.lua")
-- 手持贴图清单（AI_WORK/gen_hold_assets.py 生成；02_pose.lua 的 HoldEffectFor 读）
SID.Load("config/hold_assets.lua")
-- 弓箭远程武器系统：拉弓 / 射弹物理 / 伤害击退 / 表现
SID.Load("config/ranged.lua")
-- 盾牌 / 持盾：举盾延迟、举盾强制蹲、表现参数
SID.Load("config/shield.lua")
