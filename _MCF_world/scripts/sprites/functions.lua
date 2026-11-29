-- _MCF_functions / db/sprites.lua —— 功能模块自己的 UI 精灵
-- 熔炉进度条 / 火焰 / 箭头。血条那种写法的参考是 control_framework：
-- 一张纯白精灵 + SetControlColour 上色 + 改控件宽度当"填充"，
-- 比准备一堆不同长度的贴图省事得多。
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
    local ok, sprite = MCF_Invoke(Sprite, name, path .. file)
    if not ok or sprite == nil then
        DbLog("MCF.Functions: sprite missing: " .. name)
        return false
    end
    return MCF_Invoke(table.insert, Sprites, sprite)
end
-- 纯白：进度条轨道和填充都靠它 + SetControlColour 上色
Register("MCFF_BAR_WHITE", "/ui/bar_white.png")
-- 熔炼进度箭头（从 MC 熔炉容器贴图裁出来的）
Register("MCFF_SMELT_ARROW", "/ui/smelt_arrow.png")
-- 燃烧火焰
Register("MCFF_SMELT_FLAME", "/ui/smelt_flame.png")
-- 熔炼进度遮罩帧（MC 原版 burn_progress / lit_progress 切成 16+1 帧）
for i = 0, 16 do
    Register(string.format("MCFF_ARROW_%02d", i),
        string.format("/ui/burn_progress_%02d.png", i))
    Register(string.format("MCFF_FLAME_%02d", i),
        string.format("/ui/lit_progress_%02d.png", i))
end
-- 兼容旧名字：指向中间帧（正常情况下界面会用带帧号的）
Register("MCFF_ARROW_FULL", "/ui/burn_progress_16.png")
Register("MCFF_FLAME_FULL", "/ui/lit_progress_16.png")
