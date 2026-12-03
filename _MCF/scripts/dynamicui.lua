--  scripts/dynamicui.lua —— DynamicUI 调用端封装
local DUI_DEFAULT_COLOR = Colour(255, 255, 255, 255)
local DUI_DEFAULT_DURATION = 3
local DUI_TEAM = TEAM_ANY or -1
MCF_DUI_SUCCESS = 1
MCF_DUI_ERR_ID = -1
MCF_DUI_ERR_NO_CONTROL = -7
MCF_DUI_ERR_EXCEPTION = -99
MCF_DUI_ERR_NOT_FUNCTION = -10
-- 统一入口：MCF_Invoke 包一层，依赖缺失或目标脚本异常都只返回错误码
local function DuiCall(fnName, args, fallback)
    if type(MCF_CallScript) ~= "function" then return fallback end
    local ok, ret = MCF_Invoke(MCF_CallScript, MCF_Target("DUI"), DUI_TEAM, fnName, args, fallback)
    if not ok or ret == nil then return fallback end
    return ret
end
--  宽串判定
-- 判断一个值是不是"引擎认的"宽字符串
--  ★ 这是修 log 里 `DynamicUI_ShowW error: bad argument #3 to 'SetControlTextW'`
--   的关键：DUI 那边 `SetControlTextW` 只接受引擎的 lua_WChar*，而我们手里
--   绝大多数"宽串"其实是 Utils.ToWide() 拼出来的 UTF-16LE **普通 Lua 字符串**
--   （type == "string"，字节流罢了）。把它传过去的唯一结果就是参数类型不匹配、
--   DUI 内部 pcall 失败、往日志里刷一条红色报错，屏幕上什么也没有。
--   判定方式与 log.lua 的 IsWideValue 一致：真正的宽串在 Lua 里对 string.len
--   是失效的（引擎返回错误），普通字节串则能正常取长度。
local function IsTrueWide(text)
    if type(text) == "wstring" then return true end
    if type(text) ~= "string" then return false end
    local ok, len = MCF_Invoke(string.len, text)
    return not (ok and type(len) == "number")
end
-- 把任意内容压成能安全走窄接口的 ASCII
local function ToNarrow(text)
    if type(text) ~= "string" and type(text) ~= "number" then return "" end
    local s = tostring(text)
    local Util = Grid ~= nil and Grid.Utils or nil
-- Util.Ascii 会把非 ASCII 全部换成 '?'，正是窄接口能接受的形式
    if Util ~= nil and type(Util.Ascii) == "function" then
        local ok, ascii = MCF_Invoke(Util.Ascii, s)
        if ok and type(ascii) == "string" then return ascii end
    end
    return (s:gsub("[^\32-\126\t]", "?"))
end
MCF_DuiToNarrow = ToNarrow
-- ★ 上屏文案取词（DUI 窄接口专用）：
--   实机症状：中文 toast 在屏幕上就是一整行 "??????: ??????"。
--   原因：DynamicUI 的窄接口最终走 SetControlText（ANSI），UTF-8 中文整串变 '?'；
--         宽接口只认真宽串（L"..." 字面量），动态拼出来的中文没法走。
--   所以凡是可能含中文的**动态**上屏文案，一律优先取英语词条：
--     ① 语言表的 English 表里有这个 key 就用它（一定是 ASCII）
--     ② 没有就用调用方给的英文兜底
--     ③ 再没有就把中文压成 ASCII（宁可出现 '?'，也不能让 DUI 内部报错）
--   中文原文仍然走日志出口（那边有宽接口），不会丢信息。
function MCF_DuiLang(key, fallback)
    if type(key) == "string" and type(MCF_Language) == "table"
        and type(MCF_Language.strings) == "table" then
        local tbl = MCF_Language.strings[MCF_Language.FALLBACK or "English"]
        if type(tbl) == "table" then
            local text = tbl[key]
            if type(text) == "string" and text ~= "" then return text end
        end
    end
    if type(fallback) == "string" and fallback ~= "" then return fallback end
    return ToNarrow(key)
end
-- 显示一条动态 UI
--   parent：父控件名，通常传 "HUD" 或 ""
--   name：唯一标识名，同名项会先被移除再重建
--   text：显示内容（UTF-8 中文可直接用普通字符串版本）
--   duration：显示时长（秒），默认 3
--   color：Colour，默认白色
-- ★ 传进来的是真宽串（UTF-16 源文件里的 L"..."）时自动走 ShowW：
--   否则 DUI 的 SetControlText（ANSI）会把中文整串变成 '?'。
function MCF_DynamicUI_Show(parent, name, text, duration, color)
    if IsTrueWide(text) then
        return MCF_DynamicUI_ShowW(parent, name, text, duration, color)
    end
    return DuiCall("DynamicUI_Show", {
        parent or "", name, text,
        duration or DUI_DEFAULT_DURATION,
        color or DUI_DEFAULT_COLOR,
    }, MCF_DUI_ERR_NOT_FUNCTION)
end
-- 更新指定动态 UI 的文本（宽串自动转宽接口）
function MCF_DynamicUI_Update(id, newText)
    if IsTrueWide(newText) then
        return MCF_DynamicUI_UpdateW(id, newText)
    end
    return DuiCall("DynamicUI_Update", { id, newText }, MCF_DUI_ERR_NOT_FUNCTION)
end
-- 显示宽字符串版本（text 必须是 L"..." 宽字符串）
-- ★ 传进来的若不是真宽串，自动降级走窄接口：宁可少几个中文字，
--   也不能让 DUI 内部 pcall 失败后往日志里刷红字（历史报错就是这么来的）。
function MCF_DynamicUI_ShowW(parent, name, text, duration, color)
    if not IsTrueWide(text) then
        return MCF_DynamicUI_Show(parent, name, ToNarrow(text), duration, color)
    end
    return DuiCall("DynamicUI_ShowW", {
        parent or "", name, text,
        duration or DUI_DEFAULT_DURATION,
        color or DUI_DEFAULT_COLOR,
    }, MCF_DUI_ERR_NOT_FUNCTION)
end
-- DUI 中文化取词：当前语言有宽字符词条（lang/dui.lua，中文 / 俄文）就返回宽串；
-- 否则返回调用方给的英文兜底，保证英文环境行为不变。
function MCF_DuiTipText(key, fallback)
    if type(key) == "string" and type(MCFDuiTips) == "table" then
        local lang = "English"
        if type(MCF_Language) == "table" and type(MCF_Language.current) == "string" then
            lang = MCF_Language.current
        end
        local tbl = MCFDuiTips[lang]
        if type(tbl) == "table" then
            local text = tbl[key]
            if (type(text) == "string" or type(text) == "wstring") and IsTrueWide(text) then
                return text, true
            end
        end
    end
    return fallback, false
end
-- 右上角 DUI 弹条的统一出口：按 key 取宽字符（中文 / 俄文），失败自动回退英文。
--   key：lang/dui.lua 里的词条名
--   name：DUI 唯一标识（同名项会被替换）
--   fallback：英文兜底文案（窄接口）
function MCF_DuiToast(key, name, fallback, seconds, colour)
    local text, wide = MCF_DuiTipText(key, fallback)
    local id = nil
    if wide then
        id = MCF_DynamicUI_ShowW("HUD", name, text, seconds, colour)
        local code = tonumber(id)
        if code ~= nil and code > 0 then return true, id end
        -- 宽口径被 DUI 拒绝（极旧版本 / 接口缺失）：退回英文，至少不空白
        id = MCF_DynamicUI_Show("HUD", name, fallback, seconds, colour)
    else
        id = MCF_DynamicUI_Show("HUD", name, text, seconds, colour)
    end
    local code = tonumber(id)
    return (code ~= nil and code > 0), id
end
-- 更新宽字符串版本
--  同上：非真宽串一律降级，保证不会在 DUI 侧炸出参数错误。
function MCF_DynamicUI_UpdateW(id, newText)
    if not IsTrueWide(newText) then
        return MCF_DynamicUI_Update(id, ToNarrow(newText))
    end
    return DuiCall("DynamicUI_UpdateW", { id, newText }, MCF_DUI_ERR_NOT_FUNCTION)
end
-- 立即让指定动态 UI 滑出并删除
function MCF_DynamicUI_Kill(id)
    return DuiCall("DynamicUI_Kill", { id }, MCF_DUI_ERR_NOT_FUNCTION)
end
-- 动态修改队列配置：最大行数 / 起始位置 / 行间距 / 滑动时长 / 滑动偏移
function MCF_DynamicUI_SetConfig(maxLines, startPos, lineSpacing, slideDuration, slideOffset)
    return DuiCall("DynamicUI_SetConfig", {
        maxLines or 13,
        startPos or Vec3(1050, 25, 0),
        lineSpacing or 22,
        slideDuration or 0.5,
        slideOffset or 500,
    }, MCF_DUI_ERR_NOT_FUNCTION)
end
-- 兼容 Blue_Archive_Re 等模组使用的全局名字：
--   已有同名函数时不覆盖（避免两个模组互相顶掉对方的封装）
if type(DynamicUI_Show) ~= "function" then
    DynamicUI_Show = MCF_DynamicUI_Show
    DynamicUI_Update = MCF_DynamicUI_Update
    DynamicUI_ShowW = MCF_DynamicUI_ShowW
    DynamicUI_UpdateW = MCF_DynamicUI_UpdateW
    DynamicUI_Kill = MCF_DynamicUI_Kill
    DynamicUI_SetConfig = MCF_DynamicUI_SetConfig
end
