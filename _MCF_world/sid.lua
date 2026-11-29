-- sid.lua —— MCF 系列模组路径层（脚本路径唯一入口）
-- 三个 MCF 模组（_MCF / _MCF_world / _MCF_actors）各放一份，内容必须逐字一致，
-- 改动请同步。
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
