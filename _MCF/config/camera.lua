-- 三、镜头实现细节（rig/camera.lua 读）
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.Camera = MCFActors.Settings.Camera or {}
do
    local C = MCFActors.Settings.Camera
-- 滚轮每格缩放倍率（1.2 = 引擎默认手感）
    C.ZOOM_STEP = 1.2
-- 兜底缩放区间（引擎的 GetMinZoom / GetMaxZoom 优先）
    C.ZOOM_MIN = 1
    C.ZOOM_MAX = 25
-- 写镜头时的动画时长 / 缓动（0 = 瞬时）
    C.ZOOM_RESTORE_DURATION = 0.2
    C.ZOOM_RESTORE_EASE = 0.1
-- 跟随死区：目标移动小于这个距离（世界单位）就不重写镜头
    C.FOLLOW_EPS = 0.5
-- 每次重写镜头的缓动周期（秒）。引擎文档：0 = 顿挫，0.5 = 平滑。
-- 移动时每帧都在重写镜头，传 0 会硬切 -> 画面抽搐。
    C.FOLLOW_EASE = 0.15
-- 命名镜头的名字（一般不用改）
    C.FOLLOW_NAME = "MCF_ACTOR_FOLLOW"
    C.PREV_NAME = "MCF_ACTOR_PREVIOUS"
-- 开局"缩放到人物"：每局第一次接管镜头时执行一次。
-- 0 = 自动：把开局时的视野拉近 START_ZOOM_FACTOR 倍（推荐，跨分辨率一致）
-- >0 = 直接填具体缩放值（引擎单位，数值越大视野越广，越小越贴近地面）
    C.START_ZOOM = 0
-- 自动档的拉近倍数：4 = 视野缩到原来的 1/4，人物放大、看得很近
    C.START_ZOOM_FACTOR = 4
-- 开局强制把视角拉近到操控人物身上（false = 按 START_ZOOM / START_ZOOM_FACTOR 自动拉近；
-- true = 优先使用引擎最大缩放，即最远全览视野，会忽略 START_ZOOM / START_ZOOM_FACTOR）
    C.START_ZOOM_MAX = false
end
