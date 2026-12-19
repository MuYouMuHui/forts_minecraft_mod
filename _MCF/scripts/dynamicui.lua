-- DynamicUI 调用端封装
-- 通过 CallScript 调用独立 DynamicUI 脚本（工坊模组 3806137280）
-- 正式对外名字统一是 MCF_DynamicUI_* / MCF_Dui*；文件末尾才按需补 DynamicUI_* 兼容别名。
local DYNAMIC_UI_SCRIPT = "mods/3806137280/script.lua" -- 目标脚本路径
local DYNAMIC_UI_DEFAULT_COLOR = Colour(255, 255, 255, 255) -- 默认颜色
local DYNAMIC_UI_DEFAULT_DURATION = 3 -- 默认显示时长
DUI_SUCCESS = 1 -- 操作成功
DUI_ERR_ID = -1 -- id 无效或不存在
DUI_ERR_NO_CONTROL = -7 -- 无空闲控件可用
DUI_ERR_EXCEPTION = -99 -- 目标脚本内部发生异常
DUI_ERR_NOT_FUNCTION = -10 -- 目标函数不存在
-- 调用 DynamicUI 目标脚本函数：优先走 MCF_CallScript（带 target/call path 日志），缺失时退回原生 CallScript
local function CallDui(fnName, args)
    if type(MCF_CallScript) == "function" then
        return MCF_CallScript(DYNAMIC_UI_SCRIPT, TEAM_ANY, fnName, args, DUI_ERR_NOT_FUNCTION)
    end
    return CallScript(DYNAMIC_UI_SCRIPT, TEAM_ANY, fnName, args, DUI_ERR_NOT_FUNCTION)
end
-- 判断文本是不是宽字符串（wstring 或 UTF-16LE 字节串）：
-- 中文 / 俄文宽词条必须走 DynamicUI_ShowW/UpdateW，喂给窄接口会变乱码或丢字。
local function IsWideText(text)
    if type(text) == "wstring" then return true end
    if type(text) ~= "string" then return false end
    local okLen, len = pcall(string.len, text)
    if not okLen then return true end
    local n = tonumber(len) or 0
    if n < 2 or (n % 2) ~= 0 then return false end
    local scan = math.min(n, 64)
    local i
    for i = 2, scan, 2 do
        if string.byte(text, i) ~= 0 then return false end
    end
    return true
end
-- 显示一条动态UI，自动滑入、排队、排序；文本是宽串时自动改走宽接口
-- 参数 parent：字符串，父控件名，通常传 "HUD"
-- 参数 name：字符串，唯一标识名，同名项会先被移除再重建
-- 参数 text：字符串 / 宽字符串，显示内容
-- 参数 duration：数字，显示时长（秒），可选，默认 3
-- 参数 color：Colour，可选，默认白色
-- 返回：成功时返回正数 id；失败返回负错误码
function MCF_DynamicUI_Show(parent, name, text, duration, color)
    if IsWideText(text) and type(MCF_DynamicUI_ShowW) == "function" then
        return MCF_DynamicUI_ShowW(parent, name, text, duration, color)
    end
    return CallDui("DynamicUI_Show", { parent or "", name, text, duration or DYNAMIC_UI_DEFAULT_DURATION, color or DYNAMIC_UI_DEFAULT_COLOR })
end
-- 显示一条宽字符串动态UI（中文 / 俄文宽词条专用）
-- text 必须是宽字符串（L"..." 或 wstring）；参数与返回值同 MCF_DynamicUI_Show
function MCF_DynamicUI_ShowW(parent, name, text, duration, color)
    return CallDui("DynamicUI_ShowW", { parent or "", name, text, duration or DYNAMIC_UI_DEFAULT_DURATION, color or DYNAMIC_UI_DEFAULT_COLOR })
end
-- 显示一条动态UI，文本为指定客户端的名称（引擎按 ClientId 取真实玩家名）
-- 参数 clientId：数字，1 基客户端 ClientId（GetClientTable 的键）
-- 参数 duration：数字，显示时长（秒），可选，默认 3
-- 参数 color：Colour，可选，默认白色
-- 返回：成功时返回正数 id，clientId 无效返回 DUI_ERR_ID
function MCF_DynamicUI_ShowClientName(parent, name, clientId, duration, color)
    return CallDui("DynamicUI_ShowClientName", { parent or "", name, clientId, duration or DYNAMIC_UI_DEFAULT_DURATION, color or DYNAMIC_UI_DEFAULT_COLOR })
end
-- 更新指定动态UI的文本；文本是宽串时自动改走宽接口
-- 参数 id：数字 id（DynamicUI_Show 返回）或字符串名字，可作用于激活或队列中的项
-- 参数 newText：字符串 / 宽字符串，新的显示内容
-- 返回：DUI_SUCCESS / DUI_ERR_ID / DUI_ERR_EXCEPTION
function MCF_DynamicUI_Update(id, newText)
    if IsWideText(newText) and type(MCF_DynamicUI_UpdateW) == "function" then
        return MCF_DynamicUI_UpdateW(id, newText)
    end
    return CallDui("DynamicUI_Update", { id, newText })
end
-- 更新指定动态UI的文本（宽字符串版本）
-- 参数 id：数字 id 或字符串名字；参数 newText：宽字符串
function MCF_DynamicUI_UpdateW(id, newText)
    return CallDui("DynamicUI_UpdateW", { id, newText })
end
-- 立即让指定动态UI滑出并删除
-- 参数 id：数字 id 或字符串名字，可作用于激活或队列中的项
-- 返回：DUI_SUCCESS / DUI_ERR_ID
function MCF_DynamicUI_Kill(id)
    return CallDui("DynamicUI_Kill", { id })
end
-- 动态修改动态UI的全局配置
-- 参数 maxLines / startPos / lineSpacing / slideDuration / slideOffset 均可选
function MCF_DynamicUI_SetConfig(maxLines, startPos, lineSpacing, slideDuration, slideOffset)
    return CallDui("DynamicUI_SetConfig", {
        maxLines or 13, startPos or Vec3(1050, 25, 0), lineSpacing or 22,
        slideDuration or 0.5, slideOffset or 500,
    })
end
-- 当前语言名（Language.lua 初始化后是 Chinese / Russian / English；未就绪按英文兜底）
local function DuiCurrentLang()
    if type(MCF_Language) == "table" and type(MCF_Language.current) == "string" then
        return MCF_Language.current
    end
    return "English"
end
-- 普通（窄串）界面文案：从 MCF_Language 取；缺失用调用方兜底，再缺失返回 key
-- 参数 key：语言表键；参数 fallback：兜底文本
function MCF_DuiLang(key, fallback)
    if type(key) ~= "string" then return fallback end
    if type(MCF_Language) == "table" and type(MCF_Language.Get) == "function" then
        local ok, text = MCF_Invoke(MCF_Language.Get, key)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    if fallback ~= nil then return fallback end
    return key
end
-- 宽字符文案：按当前语言从 lang/dui.lua 的 MCFDuiTips 取宽串
-- 参数 key：宽词条键；参数 fallback：没有宽词条时的窄串兜底
-- 返回：text（宽串或 fallback）, wide（布尔，是否宽串）
function MCF_DuiTipText(key, fallback)
    if type(key) == "string" then
        local lang = DuiCurrentLang()
        if (lang == "Chinese" or lang == "Russian") and type(MCFDuiTips) == "table" then
            local tbl = MCFDuiTips[lang]
            if type(tbl) == "table" then
                local text = tbl[key]
                if text ~= nil then return text, true end
            end
        end
    end
    return fallback, false
end
-- 统一 toast：中文 / 俄文有宽词条时走宽接口，英文或缺失词条时用 fallback 走窄接口
-- 参数 key：宽词条键；参数 name：DUI 唯一标识名（同名覆盖旧 toast）
-- 参数 fallback：窄串兜底；参数 seconds：显示秒数；参数 colour：Colour 可选
-- 返回：成功 true, id；失败 false, 错误码
function MCF_DuiToast(key, name, fallback, seconds, colour)
    if type(MCF_DynamicUI_Show) ~= "function" then return false end
    local duration = tonumber(seconds) or DYNAMIC_UI_DEFAULT_DURATION
    local text, wide = MCF_DuiTipText(key, fallback)
    if text == nil then text = fallback or "" end
    local okCall, raw
    if wide == true and type(MCF_DynamicUI_ShowW) == "function" then
        okCall, raw = MCF_Invoke(MCF_DynamicUI_ShowW, "HUD", tostring(name or key), text, duration, colour)
    else
        okCall, raw = MCF_Invoke(MCF_DynamicUI_Show, "HUD", tostring(name or key), text, duration, colour)
    end
    if not okCall then return false, raw end
    local id = tonumber(raw)
    if id ~= nil and id > 0 then return true, id end
    return false, raw
end

-- 兼容 Blue_Archive_Re 等模组使用的全局名字：
--   已有同名函数时不覆盖（避免两个模组互相顶掉对方的封装）
if type(DynamicUI_Show) ~= "function" then
    DynamicUI_Show = MCF_DynamicUI_Show
    DynamicUI_Update = MCF_DynamicUI_Update
    DynamicUI_ShowW = MCF_DynamicUI_ShowW
    DynamicUI_UpdateW = MCF_DynamicUI_UpdateW
    DynamicUI_ShowClientName = MCF_DynamicUI_ShowClientName
    DynamicUI_Kill = MCF_DynamicUI_Kill
    DynamicUI_SetConfig = MCF_DynamicUI_SetConfig
end
return nil