-- config/totemanim.lua —— 不死图腾触发动画（纯数据）
-- 素材是 60 张 256x256 png，由 _MCF/ui/totem_undying/frame_NNN.png 提供，
-- 精灵名在 db/sprites.lua 里按同一套规则注册。
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.TotemAnim = MCFActors.Settings.TotemAnim or {}
do
    local A = MCFActors.Settings.TotemAnim
-- 帧序列：精灵名 = 前缀 + 三位补零序号
    A.spritePrefix = "MCF_FX_TOTEM_"
    A.first = 1
    A.last = 60
-- 物理帧节拍：每 N 个物理帧推进一帧（1 = 25fps，60 帧 ≈ 2.4 秒）
    A.frameStep = 1
-- 播完最后一帧再保持多久（物理帧）
    A.holdFrames = 15
-- 同屏世界动画上限：超过就淘汰最早的那条（防止连开图腾刷控件）
    A.maxWorld = 8
-- 世界动画：在触发位置播放，全端可见
-- Z 与身上火焰同档（-190）：压在方块(-210)之上、UI 条之下
-- ★ offsetY 从 40 改到 112：40 是直接照抄参考模组的数值，但那个模组的
--   图案是挂在一台**站在地面上的设备**上（设备自身有高度），而这里挂的是
--   **站着的人**。人物的 rec.y 记的是脚底，控件锚点又是 CENTER_CENTER
--   （pos 给的是图案中心），所以 260 大小的图案中心只抬 40 时，
--   图案实际只覆盖 脚底-90 ~ 脚底+170 —— 下半截压进地面，
--   看起来就是"图腾趴在脚边 / 位置偏下"。
--   人物身高 bodyHeight = 1.75 格；本局格宽 128 世界单位
--   （日志：网格已建立 163x139 cells, cell size 128.00），
--   1.75 x 128 = 224，一米不差地让图案中心落在 224/2 = 112 上，
--   图案就正好罩住整个身体。想再微调只改这一个数即可。
    A.world = {
        size = 260,
        offsetX = 0,
        offsetY = 112,
        z = -190,
        alpha = 1,
    }
-- 屏幕动画：只在触发者自己的客户端播放
-- ★ offsetX / offsetY 是**相对屏幕中心**的像素偏移：
--   0 / 0 = 正好屏幕正中。控件锚点是 ANCHOR_CENTER_CENTER，
--   位置由 player/totemanim.lua 的 ScreenCentrePoint 用实测分辨率换算，
--   换窗口尺寸也不会漂。
-- ★ 屏幕动画没有 z：屏幕坐标系的控件一律画在 HUD 之上，改了也没用。
    A.screen = {
        size = 320,
        offsetX = 0,
        offsetY = 0,
        alpha = 1,
    }
end
