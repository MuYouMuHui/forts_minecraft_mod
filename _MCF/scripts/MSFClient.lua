-- MSFClient：外部模组的接入端
-- 用法：
--   1. 把自己的模组目录下的本文件 dofile 进来（或直接复制到 scripts/ 下）
--   2. 在 mod.lua 里写 Include = { "_MSF" }（发布工坊后改成 PublishedFileId）
--   3. 在 Load 里调 MSFClient.Bind(...)，在 Update 里调 MSFClient.Pump(frame)
--
-- 为什么需要 Bind + Pump：
--   框架的根 script.lua 可能比本模组晚就绪，CallScript 此时会返回 nil。
--   注册类接口全部是幂等的（同 sourceId / 同 key 重复注册等于更新），所以重试是安全的。
MSFClient = MSFClient or {}

-- ==================== 目标路径 ====================
-- 目标路径固定，不对外提供任何修改接口（SetTarget / AddTarget / SetTargets 已移除）：
-- 外部改目标路径容易覆盖默认路径，把调用打到别的脚本上。
--
-- 查找顺序（内部维护，闭包局部变量，外部赋值字段也改不动）：
--   1. ActiveTarget    上一次调成功的路径（命中后记住，后续不再试）
--   2. DefaultTargets  内置兜底，只在本地装了这个模组时有效
local ActiveTarget = nil
-- 指向已发布到工坊的框架模组（PublishedFileId = 3842862034）
-- 数字 ID 目录优先命中；本地文件夹名保留作调试兜底
local DefaultTargets = { "mods/3842862034/script.lua", "3842862034/script.lua", "mods/_msf/script.lua", "_msf/script.lua" }

-- 当前要尝试的路径列表（去重后的有序数组）
function MSFClient.Candidates()
    local out = {}
    local function Add(value)
        if type(value) ~= "string" or value == "" then return end
        for i = 1, #out do
            if out[i] == value then return end
        end
        out[#out + 1] = value
    end

    Add(ActiveTarget)
    for i = 1, #DefaultTargets do Add(DefaultTargets[i]) end
    return out
end

-- 每个任务最多重试多少物理帧（25 帧/秒 → 200 帧约 8 秒）
MSFClient.MaxAttempts = 200
-- 每帧最多重试几个任务，避免刚进战斗时卡一下
MSFClient.PerFrame = 4

-- 待重试队列：数组，元素是 { api = 函数名, def = 参数表, attempts = 已试次数 }
MSFClient.tasks = MSFClient.tasks or {}

-- 框架不可用时的统一返回，结构与框架信封一致，调用方不用写两套判空
local function Offline(reason)
    return {
        ok = false,
        code = "framework_not_found",
        msg = tostring(reason or "MSF not installed or not loaded"),
    }
end

-- 立即调用一次
-- def 是"单个参数表"，内部会包成 { def } 交给 CallScript 解包成位置参数
function MSFClient.Call(apiName, def)
    if type(apiName) ~= "string" or apiName == "" then return Offline("bad_api_name") end
    if type(CallScript) ~= "function" then return Offline("no_callscript") end

    local candidates = MSFClient.Candidates()
    if #candidates == 0 then return Offline("no_target") end

    local lastReason = "framework_not_loaded"
    for i = 1, #candidates do
        local path = candidates[i]
        local ok, result = pcall(CallScript, path, TEAM_ANY, apiName, { def }, nil)
        if ok and type(result) == "table" then
            -- 记住这条：下次直接用它，不再从头发试
            ActiveTarget = path
            return result
        end
        if not ok then lastReason = result end
    end
    return Offline(lastReason)
end

-- 探测框架是否可用
function MSFClient.IsReady()
    local info = MSFClient.Call("MSF_GetInfo", nil)
    return info.ok == true, info
end

-- 入队重试；返回任务引用（可用于取消）
function MSFClient.Enqueue(apiName, def)
    local task = { api = apiName, def = def, attempts = 0 }
    MSFClient.tasks[#MSFClient.tasks + 1] = task
    return task
end

-- 先试一次，失败才入队
function MSFClient.Bind(apiName, def)
    local result = MSFClient.Call(apiName, def)
    if result.ok then return result end
    -- 参数被拒（invalid_* / duplicate_*）时重试也没用，直接返回错误让调用方看见
    if result.code ~= "framework_not_found" and result.code ~= "framework_not_loaded" then
        return result
    end
    MSFClient.Enqueue(apiName, def)
    return result
end

-- 每物理帧调用：把队列里还没成功的任务再试一遍
-- 注意：必须在调用方自己的 Update 里调，不要放进 OnUpdate（显示帧频率不可控）
function MSFClient.Pump(frame)
    local tasks = MSFClient.tasks
    if #tasks == 0 then return end

    local tried = 0
    local index = 1
    while index <= #tasks and tried < MSFClient.PerFrame do
        local task = tasks[index]
        task.attempts = task.attempts + 1

        local result = MSFClient.Call(task.api, task.def)
        if result.ok then
            table.remove(tasks, index)
        elseif result.code ~= "framework_not_found" and result.code ~= "framework_not_loaded" then
            -- 框架明确拒绝了这次注册：重试没有意义，丢弃并让调用方从日志里看到原因
            if type(Log) == "function" then
                pcall(Log, "[MSFClient] " .. tostring(task.api) .. " rejected: " .. tostring(result.code))
            end
            table.remove(tasks, index)
        elseif task.attempts >= MSFClient.MaxAttempts then
            if type(Log) == "function" then
                pcall(Log, "[MSFClient] " .. tostring(task.api) .. " gave up after " .. tostring(task.attempts))
            end
            table.remove(tasks, index)
        else
            index = index + 1
        end
        tried = tried + 1
    end
end

-- ==================== 便捷封装 ====================

function MSFClient.RegisterMod(def)
    return MSFClient.Bind("MSF_RegisterMod", def)
end

function MSFClient.AddGroup(def)
    return MSFClient.Bind("MSF_AddGroup", def)
end

function MSFClient.AddSetting(def)
    return MSFClient.Bind("MSF_AddSetting", def)
end

function MSFClient.UpdateSetting(def)
    return MSFClient.Bind("MSF_UpdateSetting", def)
end

function MSFClient.RemoveSetting(def)
    return MSFClient.Call("MSF_RemoveSetting", def)
end

-- 注册监听：callback 是本模组根 script.lua 里的全局函数名（字符串，不是函数对象）
function MSFClient.RegisterListener(def)
    return MSFClient.Bind("MSF_RegisterListener", def)
end

-- 禁用 / 启用一个设置项；key 传 nil 表示整个模组
-- 禁用后界面会把标题标成"（已禁用）"、文字转灰、控件失去交互
function MSFClient.SetDisabled(modId, key, disabled, reason)
    local def = { modId = modId, disabled = disabled ~= false, reason = reason }
    if key ~= nil then def.key = key end
    return MSFClient.Call("MSF_SetDisabled", def)
end

function MSFClient.Disable(modId, key, reason)
    return MSFClient.SetDisabled(modId, key, true, reason)
end

function MSFClient.Enable(modId, key)
    return MSFClient.SetDisabled(modId, key, false, nil)
end

function MSFClient.IsDisabled(modId, key)
    local def = { modId = modId }
    if key ~= nil then def.key = key end
    return MSFClient.Call("MSF_IsDisabled", def)
end

-- ==================== 按注册 id 操作 ====================
-- 每个注册接口都会返回 id（AddSetting / AddGroup 的 id 是设置项编号，
-- RegisterMod 的 id 是模组编号，两者是两套编号，别混用）
-- 按 id 操作的好处：改过 key 之后依然有效，也不用把 key 再记一遍

-- 读一条设置项的完整定义（含当前值）
function MSFClient.GetSetting(id)
    return MSFClient.Call("MSF_GetSetting", { id = id })
end

-- 动态改一条设置项 / 分组：只传想改的字段
-- MSFClient.UpdateSettingById(id, { label = {...}, min = 0, max = 50 })
-- MSFClient.UpdateSettingById(id, { levels = { { value = 1, text = "low" }, ... } })
-- MSFClient.UpdateSettingById(id, { disabled = true, reason = {...} })
function MSFClient.UpdateSettingById(id, patch)
    local def = { id = id }
    if type(patch) == "table" then
        for key, value in pairs(patch) do def[key] = value end
    end
    return MSFClient.Call("MSF_UpdateSetting", def)
end

function MSFClient.RemoveSettingById(id)
    return MSFClient.Call("MSF_RemoveSetting", { id = id })
end

function MSFClient.GetValueById(id)
    return MSFClient.Call("MSF_GetValue", { id = id })
end

function MSFClient.SetValueById(id, value, event, force)
    return MSFClient.Call("MSF_SetValue", {
        id = id,
        value = value,
        event = event or "commit",
        source = "api",
        force = force == true,
    })
end

function MSFClient.DisableById(id, reason)
    return MSFClient.Call("MSF_SetDisabled", { id = id, disabled = true, reason = reason })
end

function MSFClient.EnableById(id)
    return MSFClient.Call("MSF_SetDisabled", { id = id, disabled = false })
end

function MSFClient.IsDisabledById(id)
    return MSFClient.Call("MSF_IsDisabled", { id = id })
end

-- 读 / 改一个已注册模组的展示信息
function MSFClient.GetMod(modId)
    return MSFClient.Call("MSF_GetMod", { modId = modId })
end

function MSFClient.UpdateMod(modId, patch)
    local def = { modId = modId }
    if type(patch) == "table" then
        for key, value in pairs(patch) do def[key] = value end
    end
    return MSFClient.Call("MSF_UpdateMod", def)
end

-- ==================== 按 modId + key 操作 ====================

function MSFClient.GetValue(modId, key)
    return MSFClient.Call("MSF_GetValue", { modId = modId, key = key })
end

function MSFClient.SetValue(modId, key, value, event)
    return MSFClient.Call("MSF_SetValue", {
        modId = modId,
        key = key,
        value = value,
        event = event or "commit",
        source = "api",
    })
end

function MSFClient.ResetAll(modId)
    return MSFClient.Call("MSF_ResetAll", modId ~= nil and { modId = modId } or nil)
end

function MSFClient.Open()
    return MSFClient.Call("MSF_Open", nil)
end

function MSFClient.Close()
    return MSFClient.Call("MSF_Close", nil)
end
