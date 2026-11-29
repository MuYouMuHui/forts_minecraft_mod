--  二、底部快捷栏（player/hotbar.lua 读）
MCFActors = MCFActors or {}
MCFActors.Settings = MCFActors.Settings or {}
MCFActors.Settings.Hotbar = MCFActors.Settings.Hotbar or {}
do
    local H = MCFActors.Settings.Hotbar
-- 探针失败时的屏幕尺寸兜底
    H.screenWidth = 1280
    H.screenHeight = 720
end
