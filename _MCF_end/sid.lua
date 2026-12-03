-- sid.lua —— MCF 系列模组路径层（脚本路径唯一入口）
-- 四个 MCF 模组（_MCF / _MCF_world / _MCF_nether / _MCF_end）各放一份，内容必须
-- 逐字一致，改动请同步。
-- 当前模组根目录：反斜杠归一、结尾带 .lua 文件名的形态剥掉文件名、去结尾分隔符
local SID_ROOT = string.gsub(string.gsub(string.gsub(path, "\\", "/"), "/[^/]+%.lua$", ""), "/+$", "")
MCF_SID_LIST = MCF_SID_LIST or {}
local SID = MCF_SID_LIST[SID_ROOT]
if SID == nil then
    SID = {}
    SID.ModPath = SID_ROOT
    SID.Folder = string.match(SID_ROOT, "([^/]+)$")
    -- 本端是"工坊编号形态"（目录名是纯数字）
    SID.IsWorkshopId = string.match(SID.Folder, "^%d+$") ~= nil
    -- 模组内脚本路径拼接的唯一实现
    function SID.Join(relPath)
        return SID.ModPath .. "/" .. relPath
    end
    -- 按模组内相对路径加载脚本（dofile 的返回值不可靠，需要产出就走全局）
    function SID.Load(relPath)
        return dofile(SID.Join(relPath))
    end
    MCF_SID_LIST[SID_ROOT] = SID
end
-- 把全局指回当前模组的实例：引导方的 MCF_SID.xxx 从这里开始全部命中自己
MCF_SID = SID
-- 跨模组解析函数与具体模组无关，同一环境只构建一次
if MCF_SID_BOOTED == nil then
MCF_SID_BOOTED = true
-- 调用可选接口。
local MCF_INVOKE_ERRORS = {}
local function MCFInvokeDescribe(callback, ...)
    local count = select("#", ...)
    local parts = {}
    for index = 1, count do
        local value = select(index, ...)
        parts[#parts + 1] = index .. "=" .. type(value) .. ":" .. tostring(value)
    end
    local trace = ""
    if type(debug) == "table" and type(debug.traceback) == "function" then
        local okTrace, text = pcall(debug.traceback, "", 2)
        if okTrace and type(text) == "string" then trace = " | " .. text end
    end
    return table.concat(parts, ", ") .. trace
end
local function MCFInvokeReport(message, detail)
    if MCF_INVOKE_ERRORS[message] == true then return end
    MCF_INVOKE_ERRORS[message] = true
    local text = "[MCF.Invoke] " .. tostring(message) .. " | " .. tostring(detail)
-- 日志本身也要 pcall：这里是错误处理路径，再抛一个错就真的拿不到原因了。
    if MCFLog ~= nil and type(MCFLog.Write) == "function" then
        if pcall(MCFLog.Write, "", text) then return end
    end
    if type(Log) == "function" then
        if pcall(Log, text) then return end
    end
    if type(LogToFile) == "function" then pcall(LogToFile, text) end
end
function MCF_Invoke(callback, ...) -- 仅判断可选接口是否存在 直接执行并暴露真实错误
    if type(callback) ~= "function" then return false, nil end
    -- 保留多返回值和中间的 nil，坐标/出生点接口依赖这些值。
    local function Pack(...) return { n = select("#", ...), ... } end
    local results = Pack(pcall(callback, ...)) -- 完整接口结果
    if results[1] then return unpack(results, 1, results.n) end
    MCFInvokeReport(results[2], MCFInvokeDescribe(callback, ...))
    return false, results[2]
end
-- 脚本名比较：大小写不敏感（同环境里手的写法与磁盘文件夹名可能差大小写）
function MCF_SameScriptName(a, b)
    if type(a) ~= "string" or type(b) ~= "string" then return false end
    if a == b then return true end
    return string.lower(a) == string.lower(b)
end
function MCF_SortedPairs(values) -- 对影响共享操作顺序的键建立固定遍历顺序
    local keys = {}
    for key in pairs(values or {}) do keys[#keys + 1] = key end
    table.sort(keys, function(a, b) -- 同类数字按数值排序 其它键按类型与文本排序
        if type(a) == type(b) and (type(a) == "number" or type(a) == "string") then return a < b end
        return type(a) .. tostring(a) < type(b) .. tostring(b)
    end)
    local index = 0
    return function() -- 返回下一个有序键值
        index = index + 1
        local key = keys[index]
        if key ~= nil then return key, values[key] end
    end
end
-- token -> 候选脚本名；编号形态在前，本地文件夹形态垫底
-- localPath 必须保持**全小写**：引擎把脚本名规范化成小写再匹配，写成磁盘上的
-- 真实大小写 mods/_MCF/script.lua 反而匹配不上，CallScript 静默返回 nil
-- 方块数恒为 0、开图卡在阶段 2/4 16%）。folder 只用于补大小写变体与家族判定。
local MCF_TARGET_CORE   = { folder = "_MCF", folderId = "3825948736", localPath = "mods/_mcf/script.lua",        modsIdPath = "mods/3825948736/script.lua", idPath = "3825948736/script.lua" }
local MCF_TARGET_WORLD  = { folder = "_MCF_world", folderId = "3825348397", localPath = "mods/_mcf_world/script.lua",  modsIdPath = "mods/3825348397/script.lua", idPath = "3825348397/script.lua" }
-- 维度拓展模组：本地开发期没有工坊编号，只靠 folder 形态解析；上架后补 folderId 即可
local MCF_TARGET_NETHER = { folder = "_MCF_nether",  folderId = "3844102724",localPath = "mods/_mcf_nether/script.lua",modsIdPath = "mods/3844102724/script.lua", idPath = "3844102724/script.lua"  }
local MCF_TARGET_END    = { folder = "_MCF_end",   localPath = "mods/_mcf_end/script.lua" }
-- 附魔拓展：本地开发期没有工坊编号，只靠 folder 形态解析；上架后补 folderId 即可
local MCF_TARGET_ENCH   = { folder = "_MCF_enchant", localPath = "mods/_mcf_enchant/script.lua" }
local MCF_CALL_TARGETS = {
    _mcf           = MCF_TARGET_CORE,
    _mcf_world     = MCF_TARGET_WORLD,
    _mcf_blocks    = MCF_TARGET_WORLD,
    _mcf_biomes    = MCF_TARGET_WORLD,
    _mcf_functions = MCF_TARGET_WORLD,
    _mcf_actors    = MCF_TARGET_CORE,
    _mcf_items     = MCF_TARGET_CORE,
    _mcf_players   = MCF_TARGET_CORE,
    _mcf_rules     = MCF_TARGET_CORE,
    _mcf_nether    = MCF_TARGET_NETHER,
    _mcf_end       = MCF_TARGET_END,
    _mcf_enchant   = MCF_TARGET_ENCH,
    DUI            = { localPath = "mods/3806137280/script.lua", modsIdPath = "mods/3806137280/script.lua", idPath = "3806137280/script.lua", noPing = true },
}
-- token -> { path = 选中的脚本名, how = "ping"/"static"/"local"/"fallback", wait = 剩余次数 }
local MCF_RESOLVED = {}
-- 粘性解析：本局内某 token 一旦探通工坊编号路径就锁定，之后直接返回，
-- 不再走"探针失败 -> 退回本地文件夹形态"的路径（联机时其它客户端只有工坊副本，
-- 解析瞬时抖动退回本地形态的事件到对方那边就是死信）。纯本地开发（编号从未
-- 激活）时本表为空，完全保留回退行为。
local MCF_TARGET_STICKY = {}
-- 探不通时的重探间隔（按调用次数算，不依赖帧号）
local MCF_RETRY_STEP = 32
-- token -> 上次打日志用的来源（只在来源变化时打一行，避免每帧刷屏）
local MCF_TARGET_LOGGED = {}
-- 重探时点：加载期解析出来的可能是"还没探通"的兜底值（那时别的模组还没加载完）。
-- 这几个帧点（都在开局 16 秒内）由各模组的 Update 调用，把兜底过的 token 清掉重探。
local MCF_REWARM_FRAMES = { 1, 5, 20, 60, 150, 400 }
-- 目标解析 / 调用路径是启动期诊断：优先只写 log.txt
-- （模块载入早于日志分级的全局补丁，裸 Log 会绕过白名单直接刷控制台）
local function MCF_TargetLog(text)
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        local okWrite, wrote = MCF_Invoke(MCFLog.Write, "", text, true)
        if okWrite and wrote ~= false then return end
    end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, text)
        return
    end
    if type(Log) == "function" then MCF_Invoke(Log, text) end
end
-- 探针：目标脚本已加载、且里面有 mcf_ping 时返回 true
local function MCF_TargetPing(scriptName)
    if type(scriptName) ~= "string" or scriptName == "" then return false end
    if type(CallScript) ~= "function" then return false end
    local ok, res = MCF_Invoke(CallScript, scriptName, -1, "mcf_ping", {}, false) -- def 传 false 是为了把"函数不存在"和"函数返回 false"分开
    if not ok then return false end
    return res == true
end
-- 候选列表：编号形态（mods/<id>/ 与裸 <id>/）在前，本地文件夹形态垫底
-- 文件夹形态补三份变体：真实大小写、全小写、裸形态（不带 mods/ 前缀）。
-- 引擎的脚本名是精确字符串匹配，本地开发时三种写法历史上都出现过，全试一遍。
local function MCF_TargetList(entry)
    local list = {}
    local order = { entry.modsIdPath, entry.idPath, entry.localPath }
    local i, j, name
    for i = 1, #order do
        name = order[i]
        if type(name) == "string" and name ~= "" then
            local dup = false
            for j = 1, #list do
                if list[j] == name then dup = true end
            end
            if not dup then list[#list + 1] = name end
        end
    end
    local folder = entry.folder
    if type(folder) == "string" and folder ~= "" then
        local variants = {
            "mods/" .. folder .. "/script.lua",
            "mods/" .. string.lower(folder) .. "/script.lua",
            folder .. "/script.lua",
            string.lower(folder) .. "/script.lua",
        }
        for i = 1, #variants do
            name = variants[i]
            local dup = false
            for j = 1, #list do
                if list[j] == name then dup = true end
            end
            if not dup then list[#list + 1] = name end
        end
    end
    if #list == 0 then list[1] = MCF_TARGET_CORE.modsIdPath end
    return list
end
-- 编号模组的 PublishedFileId（从候选路径里抠出来）；表里没有编号形态就返回 nil
local function MCF_TargetId(entry)
    local id = nil
    if type(entry.modsIdPath) == "string" then
        id = string.match(entry.modsIdPath, "mods/(%d+)/script%.lua$")
    end
    if id == nil and type(entry.idPath) == "string" then
        id = string.match(entry.idPath, "^(%d+)/script%.lua$")
    end
    return id
end
-- 编号模组是否活跃：true / false；表里没有编号或引擎没有 ModActive 时返回 nil（未知）
local function MCF_TargetNumberedActive(entry)
    local id = MCF_TargetId(entry)
    if id == nil then return false end
    if type(ModActive) ~= "function" then return nil end
    local ok, active = MCF_Invoke(ModActive, id)
    if not ok then return nil end
    return active == true
end
-- token -> 脚本名；未知 token 返回 nil
function MCF_Target(token)
    local entry = MCF_CALL_TARGETS[token]
    if entry == nil then return nil end
    local key = tostring(token)
    -- 粘性命中：本局已探通编号路径，直接返回（跳过探针，杜绝瞬时抖动死信）
    local sticky = MCF_TARGET_STICKY[key]
    if sticky ~= nil then return sticky end
    local rec = MCF_RESOLVED[key]
    if rec ~= nil then
        if rec.how ~= "fallback" then return rec.path end
        if rec.wait > 0 then
            rec.wait = rec.wait - 1
            return rec.path
        end
    end
    local list = MCF_TargetList(entry)
    -- 本地文件夹形态：编号模组不可用时的退回目标
    local localPath = entry.localPath
    if type(localPath) ~= "string" or localPath == "" then localPath = list[#list] end
    -- 编号模组活跃 -> 用编号形态（探针首选即命中）；明确不活跃 -> 退回本地文件夹模组
    local numbered = MCF_TargetNumberedActive(entry)
    local chosen, how
    local i
    if numbered == false then
        chosen, how = localPath, "local"
    elseif entry.noPing == true then
        chosen, how = list[1], "static"
    else
        for i = 1, #list do
            if MCF_TargetPing(list[i]) then
                chosen, how = list[i], "ping"
                break
            end
        end
        if chosen == nil then
            if numbered == true then
                -- ModActive 明确说编号模组活跃、探针却没通：工坊会话的激活顺序是
                -- "调用方先于被调方加载"，Load 窗口里探针必然失败。此时必须直接用
                -- 编号形态并粘性锁定，绝不能退回本地路径——本地副本没激活（纯工坊
                -- 机器上连文件都没有），那才是死路。跨模组查询失败被缓存成白图标 /
                -- 早期事件丢死信，都是这个窗口造成的。
                chosen, how = entry.modsIdPath or list[1], "static"
            else
                chosen, how = localPath, "fallback"
            end
        end
    end
    MCF_RESOLVED[key] = { path = chosen, how = how, wait = MCF_RETRY_STEP }
    -- 探通到编号形态就记粘性（本地形态不锁：本地开发随时可能换成编号加载）
    if (how == "ping" or how == "static") and MCF_TargetId(entry) ~= nil then
        MCF_TARGET_STICKY[key] = chosen
    end
    if MCF_TARGET_LOGGED[key] ~= how then
        MCF_TARGET_LOGGED[key] = how
        MCF_TargetLog("[MCF] target " .. key .. " -> " .. tostring(chosen) .. " (" .. how .. ")")
    end
    return chosen
end
-- token -> 上面那个路径是怎么定下来的（"ping"/"static"/"local"/"fallback"/nil）
function MCF_TargetHow(token)
    local rec = MCF_RESOLVED[tostring(token)]
    if rec == nil then return nil end
    return rec.how
end
-- 记下的路径作废，下次调用重新探（目标脚本换了加载形态时用）
function MCF_ForgetTarget(token)
    if token == nil then return false end
    local key = tostring(token)
    if MCF_RESOLVED[key] == nil then return false end
    MCF_RESOLVED[key] = nil
    MCF_TARGET_STICKY[key] = nil -- 粘性一并作废，开发期换加载形态才能重新探
    return true
end
-- 探针本体：别的模组用 CallScript 调一下就知道本脚本加载没有，返回值必须是 true
function mcf_ping()
    return true
end
-- 开局几个帧点把 fallback 兜底清掉重探，真正开局时用的已经是探通的路径
function MCF_TargetRewarm(frame)
    if type(frame) ~= "number" then return end
    local hit = false
    local i
    for i = 1, #MCF_REWARM_FRAMES do
        if MCF_REWARM_FRAMES[i] == frame then hit = true end
    end
    if not hit then return end
    for key, rec in pairs(MCF_RESOLVED) do
        if rec.how == "fallback" then MCF_RESOLVED[key] = nil end
    end
end
-- 脚本名是否属于某个 token 家族：三种加载形态（本地文件夹 / mods/<id>/ / <id>/）任一命中即算。
function MCF_IsScriptFamily(token, scriptName)
    if type(scriptName) ~= "string" or scriptName == "" then return false end
    local entry = MCF_CALL_TARGETS[token]
    if entry == nil then return false end
    -- 大小写不敏感：磁盘上是 _MCF_world，历史代码里写成 _mcf_world 的形态也要认，
    -- 否则同环境直取这条快路径会整条失效（跨模组调用只能退回引擎通道）。
    if MCF_SameScriptName(scriptName, entry.localPath) then return true end
    if MCF_SameScriptName(scriptName, entry.modsIdPath) then return true end
    if MCF_SameScriptName(scriptName, entry.idPath) then return true end
    local folder = entry.folder
    if type(folder) == "string" and folder ~= "" then
        if MCF_SameScriptName(scriptName, "mods/" .. folder .. "/script.lua") then return true end
        if MCF_SameScriptName(scriptName, folder .. "/script.lua") then return true end
        if MCF_SameScriptName(scriptName, folder .. "/script") then return true end
        if MCF_SameScriptName(scriptName, "mods/" .. folder) then return true end
    end
    return false
end
-- 跨模组调用通道的一次性记录：每对 (通道, 函数名) 只打一行，下次启动看日志就能
-- 确认到底走的哪条路（不再靠猜）。失败不发日志，避免每帧刷屏。
local MCF_DIRECT_LOGGED = {}
function MCF_DirectReport(tag, name)
    local key = tostring(tag)
    if name ~= nil then key = key .. " -> " .. tostring(name) end
    if MCF_DIRECT_LOGGED[key] == true then return end
    MCF_DIRECT_LOGGED[key] = true
    MCF_TargetLog("[MCF] call path " .. key)
end
-- 容器控件和鼠标命中使用同一组屏幕坐标。列表需要额外的横向空间。
function MCF_FitContainer(atlasW, atlasH, unit, x, y, sw, sh, listWidth)
    local margin, gutter = 8, listWidth and 8 or 0
    local sidebar = listWidth and math.max(112, math.min(listWidth, math.floor((sw - 2 * margin) * 0.46))) or 0
    unit = math.max(0.5, math.min(unit, (sw - 2 * margin - sidebar - gutter) / atlasW,
        (sh - 2 * margin) / atlasH))
    local w, h = math.floor(atlasW * unit), math.floor(atlasH * unit)
    x = math.floor(math.max(margin, math.min(x, sw - margin - w - sidebar - gutter)))
    y = math.floor(math.max(margin, math.min(y, sh - margin - h)))
    return { X = x, Y = y, W = w, H = h, Unit = unit, ICON = 16 * unit,
        LX = x + w + gutter, LY = y, LW = sidebar, LH = h }
end
-- 原版像素单位的顶边留白，命中矩形和三态精灵共用。
function MCF_PanelCloseRect(width, unit)
    local side = math.max(12, math.min(32, math.floor(12 * unit)))
    return width - side - math.ceil(3 * unit), math.ceil(unit), side
end
function MCF_AddPanelClose(parent, name, left, top, width, unit, z)
    local x, y, side = MCF_PanelCloseRect(width, unit)
    local ok, result = MCF_Invoke(AddButtonControl, parent, name, "MCF_PANEL_CLOSE", ANCHOR_TOP_LEFT or 0,
        { x = side, y = side, z = 0 }, { x = left + x, y = top + y, z = z }, "Normal")
    return ok and result ~= false
end
-- 附魔词条公共 API：定义与工具函数随本文件在全家族保持一致，等级一律数字存储。
-- 附魔数据挂在槽位条目 entry.ench = { [词条 id] = 等级 } 上，
-- 事务/事件载荷用 Pack/Unpack 往返（结果不含 , ; | " 与空格，天然载荷安全）。
MCF_ENCH = MCF_ENCH or {}
MCF_ENCH.Defs = MCF_ENCH.Defs or {}
MCF_ENCH.ROMAN_PAIRS = { { 1000, "M" }, { 900, "CM" }, { 500, "D" }, { 400, "CD" },
    { 100, "C" }, { 90, "XC" }, { 50, "L" }, { 40, "XL" },
    { 10, "X" }, { 9, "IX" }, { 5, "V" }, { 4, "IV" }, { 1, "I" } }
-- def = { id=, max=, group=, zh=, en=, ru=, excl=, slot= }；group 为字符串或数组：
-- sword / tool / bow / crossbow / trident / armor / all / mace / rod / shield / elytra；
-- excl = 互斥标签（同标签词条不能共存）；
-- slot = 护甲细分槽位（head / chest / legs / feet，可为数组），空表示该组内任意部位
function MCF_ENCH.Register(defs)
    if type(defs) ~= "table" then return false end
    local ok = true
    for _, def in MCF_SortedPairs(defs) do
        local id, max = def and def.id, tonumber(def and def.max)
-- ★ 字符集必须是 [%w_]：Lua 的 %w 只含字母数字、**不含下划线**。
-- 写成 "^%w+$" 会把带下划线的词条（bane_of_arthropods / projectile_protection …）
-- 全部判为非法 id —— 表现就是「部分附魔书没有简介、标题直接把 id 当名字」。
        if type(id) ~= "string" or not id:find("^[%w_]+$") or max == nil or max < 1
            or type(def.group) ~= "string" and type(def.group) ~= "table"
            or def.slot ~= nil and type(def.slot) ~= "string" and type(def.slot) ~= "table" then
            ok = false
        elseif MCF_ENCH.Defs[id] ~= nil and MCF_ENCH.Defs[id].max ~= max then
            ok = false -- 同 id 不同内容拒绝，防加载顺序决定结果
        else
            MCF_ENCH.Defs[id] = {
                max = math.floor(max),
                group = def.group,
                slot = def.slot,
                zh = tostring(def.zh or id),
                en = tostring(def.en or id),
                ru = tostring(def.ru or id),
                excl = type(def.excl) == "string" and def.excl or nil,
            }
        end
    end
    return ok
end
function MCF_ENCH.Has(id) return MCF_ENCH.Defs[id] ~= nil end
function MCF_ENCH.MaxLevel(id)
    local def = MCF_ENCH.Defs[id]
    return def ~= nil and def.max or nil
end
function MCF_ENCH.ToRoman(value)
    local n = math.floor(tonumber(value) or 0)
    if n < 1 or n > 3999 then return nil end
    local out = {}
    for _, pair in ipairs(MCF_ENCH.ROMAN_PAIRS) do
        while n >= pair[1] do
            out[#out + 1] = pair[2]
            n = n - pair[1]
        end
    end
    return table.concat(out)
end
function MCF_ENCH.FromRoman(text)
    if type(text) ~= "string" or text == "" then return nil end
    local rest, total = string.upper(text), 0
    for _, pair in ipairs(MCF_ENCH.ROMAN_PAIRS) do
        while string.sub(rest, 1, #pair[2]) == pair[2] do
            total = total + pair[1]
            rest = string.sub(rest, #pair[2] + 1)
        end
    end
    if rest ~= "" or total < 1 then return nil end
    return total
end
function MCF_ENCH.Pack(ench)
    if type(ench) == "string" then ench = MCF_ENCH.Unpack(ench) end
    if type(ench) ~= "table" then return nil end
    local parts = {}
    for id, level in MCF_SortedPairs(ench) do
        local n = math.floor(tonumber(level) or 0)
        -- 同上：下划线是合法 id 字符，漏了会让带下划线的词条无法打包 / 同步
        if type(id) == "string" and id:find("^[%w_]+$") and n > 0 and n < 256 then
            parts[#parts + 1] = id .. ":" .. n
        end
    end
    if #parts == 0 then return nil end
    return table.concat(parts, "+")
end
function MCF_ENCH.Unpack(text)
    if type(text) ~= "string" or text == "" then return nil end
    local ench = {}
    for pair in string.gmatch(text, "[^%+]+") do
        -- [%w_]：与 Pack 同一套字符集。漏了下划线时，包里出现
        -- "fire_aspect:2" 就会匹配失败、整条返回 nil，附魔数据当场全丢。
        local id, level = string.match(pair, "^([%w_]+):(%d+)$")
        local n = tonumber(level)
        if id == nil or n == nil or n < 1 or n > 255 then return nil end
        ench[id] = n
    end
    if next(ench) == nil then return nil end
    return ench
end
function MCF_ENCH.Get(entry, id)
    if type(entry) ~= "table" then return nil end
    local ench = entry.ench
    if type(ench) == "string" then ench = MCF_ENCH.Unpack(ench) end
    return type(ench) == "table" and ench[id] or nil
end
function MCF_ENCH.Set(entry, id, level)
    if type(entry) ~= "table" or type(id) ~= "string" then return entry end
    if type(entry.ench) == "string" then entry.ench = MCF_ENCH.Unpack(entry.ench) end
    local n = math.floor(tonumber(level) or 0)
    if n <= 0 then
        if type(entry.ench) == "table" then entry.ench[id] = nil end
    else
        local def = MCF_ENCH.Defs[id]
        local item = entry.item
        if def and def.slot and type(item) == "string" and item ~= "book"
            and not item:match("^ench_book_") and not MCF_ENCH.SlotAllows(def, item) then return entry end
        if def ~= nil and n > def.max then n = def.max end
        entry.ench = entry.ench or {}
        entry.ench[id] = n
    end
    if type(entry.ench) == "table" and next(entry.ench) == nil then entry.ench = nil end
    return entry
end
function MCF_ENCH.Clone(ench)
    if type(ench) == "string" then return MCF_ENCH.Unpack(ench) end
    if type(ench) ~= "table" then return nil end
    local out = {}
    for id, level in pairs(ench) do out[id] = math.floor(tonumber(level) or 0) end
    if next(out) == nil then return nil end
    return out
end
-- 物品 -> 附魔分组：外部模组可挂 GroupResolver 覆盖；缺省按物品 id 后缀推断
MCF_ENCH.GroupResolver = nil
function MCF_ENCH.GroupOf(item)
    if type(item) ~= "string" or item == "" then return nil end
    if type(MCF_ENCH.GroupResolver) == "function" then
        local ok, group = pcall(MCF_ENCH.GroupResolver, item)
        if ok and type(group) == "string" and group ~= "" then return group end
    end
    if string.find(item, "trident", 1, true) then return "trident" end
    if string.find(item, "crossbow", 1, true) then return "crossbow" end
-- 后缀必须逐条比：Lua 模式没有 "a|b" 交替，以前写成 "(a|b)$" 的两条规则
-- 永远匹配不上（护具 / 工具全部落空），附魔台就只认剑。
    local function Ends(...)
        local n = select("#", ...)
        local i
        for i = 1, n do
            local suffix = select(i, ...)
            if #suffix <= #item and string.sub(item, -#suffix) == suffix then return true end
        end
        return false
    end
    if item == "bow" or Ends("_bow") then return "bow" end
    if Ends("_helmet", "_chestplate", "_leggings", "_boots") then return "armor" end
    if Ends("_sword", "_spear") then return "sword" end
    if Ends("_pickaxe", "_axe", "_shovel", "_hoe") then return "tool" end
    if item == "shears" then return "tool" end
-- 盾 / 重锤 / 钓竿 / 鞘翅各有独立词条表，不并入剑、工具的分组
    if item == "shield" then return "shield" end
    if item == "mace" then return "mace" end
    if item == "fishing_rod" then return "rod" end
    if item == "elytra" then return "elytra" end
    return nil
end
-- 护甲细分槽位：头盔 / 胸甲 / 护腿 / 靴子。与 GroupOf 同一套后缀规则，非护甲返回 nil。
-- 只报"穿在哪"，不含材质；未列出的护甲件（如鞘翅）不参与细分限制。
local MCF_ARMOR_SLOTS = { { "_helmet", "head" }, { "_chestplate", "chest" },
    { "_leggings", "legs" }, { "_boots", "feet" } }
function MCF_ENCH.SlotOf(item)
    if type(item) ~= "string" or item == "" then return nil end
    local i
    for i = 1, #MCF_ARMOR_SLOTS do
        local suffix, slot = MCF_ARMOR_SLOTS[i][1], MCF_ARMOR_SLOTS[i][2]
        if #suffix <= #item and string.sub(item, -#suffix) == suffix then return slot end
    end
    return nil
end
-- 词条是否允许挂在这件护甲的这个槽位（def.slot 为空表示整个 armor 分组都行）
function MCF_ENCH.SlotAllows(def, item)
    if type(def) ~= "table" or def.slot == nil then return true end
    local slot = MCF_ENCH.SlotOf(item)
    if slot == nil then return false end
    if type(def.slot) == "table" then
        local i
        for i = 1, #def.slot do
            if def.slot[i] == slot then return true end
        end
        return false
    end
    return def.slot == slot
end
function MCF_ENCH.Validate(item, ench, skipSlot)
    if type(ench) ~= "table" then return false end
    local group = MCF_ENCH.GroupOf(item)
    local count, exclusives = 0, {}
    for id, level in pairs(ench) do
        local def = MCF_ENCH.Defs[id]
        local n = tonumber(level)
        if def == nil or n == nil or n ~= math.floor(n) or n < 1 or n > def.max then return false end
        if def.group ~= "all" then
            local hit = false
            if type(def.group) == "table" then
                for _, name in ipairs(def.group) do
                    if name == group then hit = true break end
                end
            elseif def.group == group then hit = true end
            if not hit then return false end
        end
-- 护甲再按槽位卡一道：摔落缓冲 / 深海探索者 / 冰霜行者 / 灵魂疾行只能上靴子，
-- 水下呼吸 / 水下速掘只能上头盔，迅捷潜行只能上护腿；胸甲、护腿不许再吃靴子词条。
-- skipSlot=true 只查结构（分组 / 等级 / 互斥），给同步层放行老存档里已经存在的
-- 非法组合用：老存档里带错词条的胸甲一旦被拒，整包背包快照都会被丢掉。
        if skipSlot ~= true and not MCF_ENCH.SlotAllows(def, item) then return false end
        if def.excl ~= nil then
            if exclusives[def.excl] then return false end
            exclusives[def.excl] = true
        end
        count = count + 1
        if count > 8 then return false end
    end
    return next(ench) ~= nil
end
function MCF_ENCH.ValidPack(item, text)
    local ench = MCF_ENCH.Unpack(text)
    return ench ~= nil and MCF_ENCH.Validate(item, ench, true)
end
-- 当前词条文案语言："zh" / "en" / "ru"。
-- 依次问框架已确认的语言、跨模组推送的 mcfLangName、引擎 Language()。
-- 只问 Language() 不够：它在部分环境下返回 nil 或宽串，词条整排就会落英文。
function MCF_ENCH.LangOf()
    local current = nil
    if type(MCF_Language) == "table" and type(MCF_Language.current) == "string" then
        current = MCF_Language.current
    end
    if current == nil and type(mcfLangName) == "string" and mcfLangName ~= "" then
        current = mcfLangName
    end
    if current == nil and type(Language) == "function" then
        local ok, value = pcall(Language)
        if ok and type(value) == "string" then current = value end
    end
    if type(current) ~= "string" then return "en" end
    local key = string.lower(current)
    if string.find(key, "chin", 1, true) ~= nil
        or string.find(key, "zh", 1, true) == 1 then
        return "zh"
    end
    if string.find(key, "russ", 1, true) ~= nil
        or string.find(key, "ru", 1, true) == 1 then
        return "ru"
    end
    return "en"
end
-- 词条本地化名与整行文本（"锋利 III"）；lang 缺省按 LangOf() 判定
function MCF_ENCH.Label(id, lang)
    local def = MCF_ENCH.Defs[id]
    if def == nil then return nil end
    local name = lang or MCF_ENCH.LangOf()
    if name == "zh" then return def.zh end
    if name == "ru" then return def.ru end
    return def.en
end
function MCF_ENCH.Line(id, level, lang)
    local label = MCF_ENCH.Label(id, lang)
    local roman = MCF_ENCH.ToRoman(level)
    if label == nil or roman == nil then return nil end
    return label .. " " .. roman
end
-- 词条基色：提示框里「锋利 III」这类行按词条本身语义上色（火焰附加 = 橙、
-- 精准采集 = 淡青…），比一整片淡蓝更好扫。数值是 RGB 0..255，alpha 恒 255。
-- 键 = 词条 id；缺键的词条落 ColourDefault（淡蓝，与原 tooltipAttrColour 同色）。
MCF_ENCH.COLOURS = {
    sharpness            = { 232, 236, 245 },  -- 冷银白：刀锋
    smite                = { 255, 236, 150 },  -- 金白：圣光
    bane_of_arthropods   = { 198, 222, 110 },  -- 黄绿：节肢
    knockback            = { 150, 205, 255 },  -- 天蓝：推力
    fire_aspect          = { 255, 140, 40 },   -- 橙：火
    looting              = { 255, 206, 90 },   -- 金黄：战利品
    sweeping             = { 186, 202, 214 },  -- 青灰：横扫
    lunge                = { 255, 150, 128 },  -- 冲红：突进
    efficiency           = { 246, 226, 120 },  -- 亮黄：速度
    silk_touch           = { 160, 240, 236 },  -- 淡青：丝
    fortune              = { 112, 226, 140 },  -- 翠绿：运气
    unbreaking           = { 202, 202, 192 },  -- 石灰：结实
    mending              = { 150, 255, 172 },  -- 亮绿：修补
    vanishing_curse      = { 142, 132, 172 },  -- 灰紫：消失
    power                = { 255, 192, 120 },  -- 琥珀：弓力
    punch                = { 255, 152, 112 },  -- 橙红：冲击
    flame                = { 255, 112, 62 },   -- 红橙：火矢
    infinity             = { 192, 162, 255 },  -- 紫罗兰：无限
    quick_charge         = { 142, 230, 255 },  -- 青：装填
    piercing             = { 132, 182, 255 },  -- 冷蓝：穿透
    multishot            = { 255, 200, 140 },  -- 暖橙：多重
    loyalty              = { 112, 216, 192 },  -- 绿松：忠诚
    impaling             = { 112, 190, 222 },  -- 深青：穿刺
    channeling           = { 176, 220, 255 },  -- 雷光：引雷
    riptide              = { 96, 202, 255 },   -- 激流：青蓝
    protection           = { 152, 202, 255 },  -- 淡蓝：防护
    fire_protection      = { 255, 172, 92 },   -- 橙黄：火焰保护
    projectile_protection= { 172, 202, 222 },  -- 青灰：弹射物
    blast_protection     = { 172, 176, 196 },  -- 灰蓝：爆炸
    feather_falling      = { 236, 236, 246 },  -- 羽白：轻落
    thorns               = { 202, 148, 182 },  -- 紫粉：荆棘
    respiration          = { 128, 204, 255 },  -- 水息：蓝
    aqua_affinity        = { 116, 206, 255 },  -- 水蓝：速掘
    depth_strider        = { 96, 190, 220 },   -- 深海：青
    frost_walker         = { 152, 220, 255 },  -- 冰蓝：冰霜
    soul_speed           = { 140, 198, 238 },  -- 魂速：灰蓝
    swift_sneak          = { 180, 190, 212 },  -- 潜行：银灰
    binding_curse        = { 158, 120, 190 },  -- 暗紫：绑定
    density              = { 206, 188, 160 },  -- 沉石：棕
    breach               = { 255, 168, 112 },  -- 破甲：橙
    wind_burst           = { 200, 232, 255 },  -- 风爆：浅蓝
    lure                 = { 140, 214, 198 },  -- 饵青
    luck_of_the_sea      = { 120, 230, 178 },  -- 海绿：眷顾
}
MCF_ENCH.COLOUR_DEFAULT = { 150, 200, 255 }
-- 等级加深：L1 用基色，之后每级乘 0.84，最低 0.44（L5 仍能看清、与 L1 明显可分）
function MCF_ENCH.ColourOf(id, level)
    local base = (type(id) == "string" and MCF_ENCH.COLOURS[id]) or MCF_ENCH.COLOUR_DEFAULT
    local n = math.floor(tonumber(level) or 1)
    if n < 1 then n = 1 end
    if n > 8 then n = 8 end
    local k = 1.0 - (n - 1) * 0.16
    if k < 0.44 then k = 0.44 end
    return {
        math.min(255, math.floor(base[1] * k + 0.5)),
        math.min(255, math.floor(base[2] * k + 0.5)),
        math.min(255, math.floor(base[3] * k + 0.5)),
        255,
    }
end
-- 词条在一件装备上的整份颜色表（UI 想连名字带等级一起上色时用）：
-- 返回 { { id=, level=, text=, colour= }, ... }，顺序与 List 一致。
function MCF_ENCH.ColourLines(ench, lang)
    local list = MCF_ENCH.List(ench)
    if list == nil then return nil end
    local out = {}
    local i
    for i = 1, #list do
        local row = list[i]
        out[#out + 1] = {
            id = row.id, level = row.level,
            text = MCF_ENCH.Line(row.id, row.level, lang),
            colour = MCF_ENCH.ColourOf(row.id, row.level),
        }
    end
    if #out == 0 then return nil end
    return out
end
-- 确定性遍历：词条按 id 排序成数组 { {id=, level=} }
function MCF_ENCH.List(ench)
    if type(ench) ~= "table" then return nil end
    local out = {}
    for id, level in MCF_SortedPairs(ench) do
        out[#out + 1] = { id = id, level = math.floor(tonumber(level) or 0) }
    end
    if #out == 0 then return nil end
    return out
end
-- 词条表：43 条，按可用装备分块（数字等级上限与《我的世界》一致）
-- excl 同标签的词条不能共存；三叉戟三个投掷词条只留一条
MCF_ENCH.Register({
    -- 剑（长矛走 sword 链路）
    -- 战斗向剑词条允许同时作用于斧 / 镐 / 锹 / 锄等工具：
    -- 锋利、亡灵杀手、节肢杀手、击退、火焰附加。抢夺 / 横扫 / 突进仍只给剑，
    -- 避免工具出现没有对应战斗语义的词条。
    { id = "sharpness", max = 5, group = {"sword", "tool"}, excl = "edged", zh = "锋利", en = "Sharpness", ru = "Острота" },
    { id = "smite", max = 5, group = {"sword", "tool"}, excl = "edged", zh = "亡灵杀手", en = "Smite", ru = "Небесная кара" },
    { id = "bane_of_arthropods", max = 5, group = {"sword", "tool"}, excl = "edged", zh = "节肢杀手", en = "Bane of Arthropods", ru = "Родство с членистоногими" },
    { id = "knockback", max = 2, group = {"sword", "tool"}, zh = "击退", en = "Knockback", ru = "Отдача" },
    { id = "fire_aspect", max = 2, group = {"sword", "tool"}, zh = "火焰附加", en = "Fire Aspect", ru = "Заговор огня" },
    { id = "looting", max = 3, group = "sword", zh = "抢夺", en = "Looting", ru = "Добыча" },
    { id = "sweeping", max = 3, group = "sword", zh = "横扫之刃", en = "Sweeping Edge", ru = "Разящий клинок" },
    { id = "lunge", max = 3, group = "sword", zh = "突进", en = "Lunge", ru = "Рывок" },
    -- 工具
    { id = "efficiency", max = 5, group = "tool", zh = "效率", en = "Efficiency", ru = "Эффективность" },
    { id = "silk_touch", max = 1, group = "tool", excl = "gather", zh = "精准采集", en = "Silk Touch", ru = "Шёлковое касание" },
    { id = "fortune", max = 3, group = "tool", excl = "gather", zh = "时运", en = "Fortune", ru = "Удача" },
    -- 全物品
    { id = "unbreaking", max = 3, group = "all", zh = "耐久", en = "Unbreaking", ru = "Прочность" },
    { id = "mending", max = 1, group = "all", excl = "bow_main", zh = "经验修补", en = "Mending", ru = "Починка" },
    { id = "vanishing_curse", max = 1, group = "all", zh = "消失诅咒", en = "Curse of Vanishing", ru = "Проклятие утраты" },
    -- 弓
    { id = "power", max = 6, group = "bow", zh = "力量", en = "Power", ru = "Сила" },
    { id = "punch", max = 2, group = "bow", zh = "冲击", en = "Punch", ru = "Отбрасывание" },
    { id = "flame", max = 1, group = "bow", zh = "火矢", en = "Flame", ru = "Пламя" },
    { id = "infinity", max = 1, group = "bow", excl = "bow_main", zh = "无限", en = "Infinity", ru = "Бесконечность" },
    -- 弩
    { id = "quick_charge", max = 3, group = "crossbow", zh = "快速装填", en = "Quick Charge", ru = "Быстрая перезарядка" },
    { id = "piercing", max = 4, group = "crossbow", excl = "shot", zh = "穿透", en = "Piercing", ru = "Пробивание" },
    { id = "multishot", max = 1, group = "crossbow", excl = "shot", zh = "多重射击", en = "Multishot", ru = "Мультивыстрел" },
    -- 三叉戟
    { id = "loyalty", max = 3, group = "trident", excl = "riptide", zh = "忠诚", en = "Loyalty", ru = "Верность" },
    { id = "impaling", max = 5, group = "trident", zh = "穿刺", en = "Impaling", ru = "Пронзатель" },
    { id = "channeling", max = 1, group = "trident", excl = "riptide", zh = "引雷", en = "Channeling", ru = "Громоотвод" },
    { id = "riptide", max = 3, group = "trident", excl = "riptide", zh = "激流", en = "Riptide", ru = "Тягун" },
    -- 护甲
    { id = "protection", max = 4, group = "armor", excl = "protect", zh = "保护", en = "Protection", ru = "Защита" },
    { id = "fire_protection", max = 4, group = "armor", excl = "protect", zh = "火焰保护", en = "Fire Protection", ru = "Огнеупорность" },
    { id = "projectile_protection", max = 4, group = "armor", excl = "protect", zh = "弹射物保护", en = "Projectile Protection", ru = "Защита от снарядов" },
    { id = "blast_protection", max = 4, group = "armor", excl = "protect", zh = "爆炸保护", en = "Blast Protection", ru = "Взрывоустойчивость" },
    { id = "feather_falling", max = 4, group = "armor", slot = "feet", zh = "摔落缓冲", en = "Feather Falling", ru = "Невесомость" },
    { id = "thorns", max = 3, group = "armor", zh = "荆棘", en = "Thorns", ru = "Шипы" },
    { id = "respiration", max = 3, group = "armor", slot = "head", zh = "水下呼吸", en = "Respiration", ru = "Подводное дыхание" },
    { id = "aqua_affinity", max = 1, group = "armor", slot = "head", zh = "水下速掘", en = "Aqua Affinity", ru = "Подводник" },
    { id = "depth_strider", max = 3, group = "armor", excl = "boots", slot = "feet", zh = "深海探索者", en = "Depth Strider", ru = "Глубинный шагатель" },
    { id = "frost_walker", max = 2, group = "armor", excl = "boots", slot = "feet", zh = "冰霜行者", en = "Frost Walker", ru = "Ледоход" },
    { id = "soul_speed", max = 3, group = "armor", slot = "feet", zh = "灵魂疾行", en = "Soul Speed", ru = "Скорость души" },
    { id = "swift_sneak", max = 3, group = "armor", slot = "legs", zh = "迅捷潜行", en = "Swift Sneak", ru = "Быстрая скрытность" },
    { id = "binding_curse", max = 1, group = "armor", zh = "绑定诅咒", en = "Curse of Binding", ru = "Проклятие привязи" },
    -- 重锤
    { id = "density", max = 5, group = "mace", zh = "密度", en = "Density", ru = "Плотность" },
    { id = "breach", max = 4, group = "mace", zh = "破甲", en = "Breach", ru = "Пробой" },
    { id = "wind_burst", max = 3, group = "mace", zh = "风爆", en = "Wind Burst", ru = "Взрыв ветра" },
    -- 钓鱼竿
    { id = "lure", max = 3, group = "rod", zh = "饵钓", en = "Lure", ru = "Приманка" },
    { id = "luck_of_the_sea", max = 3, group = "rod", zh = "海之眷顾", en = "Luck of the Sea", ru = "Удача морехода" },
})
end
-- 主包内模块直接调用同环境接口，外部 world/DUI 仍走引擎通道。
local MCF_ENGINE_CALL = nil
local function MCF_EngineCall()
    if type(MCF_ENGINE_CALL) == "function" then return MCF_ENGINE_CALL end
    local fn = CallScript -- 现取：脚本加载期通常还没绑定，此时是 nil
    if type(fn) ~= "function" and type(_G) == "table" then fn = _G.CallScript end
    if type(fn) == "function" then MCF_ENGINE_CALL = fn end
    return fn
end
function MCF_CallScript(scriptName, team, name, args, fallback)
    if type(scriptName) ~= "string" or scriptName == "" then return fallback end
    -- 家族判定函数由引导块定义（引导块在共享环境里只跑一次），拿不到就跳过直取
    local isFamily = MCF_IsScriptFamily
    if type(isFamily) == "function" and isFamily("_mcf", scriptName) then
        local callback = _G[name] -- 主包公开接口
        if type(callback) == "function" then
            if type(MCF_DirectReport) == "function" then MCF_DirectReport("direct(_mcf)", name) end
            return callback(unpack(args or {}))
        end
        -- 家族命中但本环境没有这个接口（典型：world 侧回头调主包接口）。
        -- 这里绝不能 return fallback —— 那会把整条跨模组取数掐死，
    end
    if type(isFamily) == "function" and isFamily("_mcf_world", scriptName) then
        local callback = _G[name]
        if type(callback) == "function" then
            if type(MCF_DirectReport) == "function" then MCF_DirectReport("direct(_mcf_world)", name) end
            return callback(unpack(args or {}))
        end
    end
    local engineCall = MCF_EngineCall()
    if type(engineCall) == "function" then
        if type(MCF_DirectReport) == "function" then MCF_DirectReport("engine(" .. tostring(scriptName) .. ")", name) end
        return engineCall(scriptName, team, name, args, fallback)
    end
    -- 走到这里说明两条通道都不通（引擎原生接口尚未绑定，同环境直取也拿不到）。
    -- 记一行，正好能解释「加载期探针失败」这类现象。
    if type(MCF_DirectReport) == "function" then MCF_DirectReport("fallback(" .. tostring(scriptName) .. ")", name) end
    return fallback
end
return SID
