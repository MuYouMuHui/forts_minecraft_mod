-- 05_dim_api：维度注册与查询的跨模组入口
-- 引擎只认根 script.lua 环境的全局函数，这里的每个 function 都会被 CallScript 调到
local __MCF_SCOPE = MCFModules.core_entry
-- 维度声明的重试计数：只用于日志节流，不进 data
local registerTries = {}
-- 统一返回表：CallScript 边界上裸数字 / nil / false 无法区分，一律回表
local function Reply(ok, err, extra)
    local out = { ok = ok == true }
    if err ~= nil then out.err = err end
    if type(extra) == "table" then
        local k, v
        for k, v in pairs(extra) do out[k] = v end
    end
    return out
end
__MCF_SCOPE.DimReply = Reply
-- 取声明本体：CallScript 的参数必须是数组，同环境直调时也可能传裸表
local function SpecOf(specs)
    if type(specs) ~= "table" then return nil end
    if type(specs[1]) == "table" then return specs[1] end
    if type(specs.key) == "string" then return specs end
    return nil
end
-- 登记一个维度，返回 { ok, key, index, pending }
-- index = -1 表示已入队但还没物化，调用方需要在 Update 里重试
function mcf_dim_register(specs)
    if Dim == nil or type(Dim.Register) ~= "function" then return Reply(false, "dim_missing") end
    local spec = SpecOf(specs)
    if spec == nil then return Reply(false, "bad_spec") end
    local result = Dim.Register(spec)
    if type(result) ~= "table" then return Reply(false, "bad_result") end
    if result.ok ~= true then
        local key = tostring(spec.key or "?")
        if registerTries[key] == nil then
            registerTries[key] = 0
            if Grid.Utils ~= nil and type(Grid.Utils.LogBoth) == "function" then
                MCF_Invoke(Grid.Utils.LogBoth,
                    "dimension register rejected: " .. key .. " (" .. tostring(result.err) .. ")",
                    L"[MCF] 维度登记被拒: ", key, " (", tostring(result.err), ")")
            end
        end
        return Reply(false, result.err, { key = spec.key })
    end
    return Reply(true, nil, {
        key = result.key,
        index = tonumber(result.index) or -1,
        pending = result.pending == true,
        existed = result.existed == true,
    })
end
-- 查一个已登记维度的权威索引；未物化时 pending = true
function mcf_dim_index(key)
    if Dim == nil then return Reply(false, "dim_missing") end
    local def = Dim.Def(key)
    if def == nil then
        local known = Dim.known[key]
        if known ~= nil then return Reply(false, "pending", { key = key, index = -1, pending = true }) end
        local failed = Dim.failed[key]
        if failed ~= nil then return Reply(false, failed, { key = key }) end
        return Reply(false, "unknown_key", { key = key })
    end
    local index = tonumber(def.index) or -1
    if index <= 0 then return Reply(false, "pending", { key = key, index = -1, pending = true }) end
    return Reply(true, nil, { key = key, index = index, name = def.name })
end
-- 列出全部已物化维度（按 index 升序），主世界不列出
function mcf_dim_list()
    if Dim == nil then return Reply(false, "dim_missing") end
    local root = Dim.Root()
    local list = {}
    if root ~= nil then
        local order = root.order or {}
        local i
        for i = 1, #order do
            local def = root.defs[order[i]]
            if def ~= nil then
                list[#list + 1] = { key = def.key, index = tonumber(def.index) or 0, name = def.name }
            end
        end
    end
    return Reply(true, nil, { rev = Dim.Revision(), count = #list, dims = list })
end
-- 按索引查维度信息（含地形规格，供渲染 / HUD / 生成器取用）
function mcf_dim_info(index)
    if Dim == nil then return Reply(false, "dim_missing") end
    local def = Dim.DefByIndex(index)
    if def == nil then return Reply(false, "unknown_index") end
    return Reply(true, nil, {
        key = def.key, index = tonumber(def.index) or 0,
        name = def.name, solid = def.solid ~= false,
        terrain = def.terrain,
    })
end
-- 定义版本号与已物化数量：调用方据此判断要不要重拉
function mcf_dim_status()
    if Dim == nil then return Reply(false, "dim_missing") end
    local pending = 0
    local key
    for key in pairs(Dim.pending) do pending = pending + 1 end
    return Reply(true, nil, {
        rev = Dim.Revision(),
        count = Dim.Count(),
        pending = pending,
    })
end
-- 本机玩家所在维度：只影响渲染 / 碰撞 / HUD，不是共享判定依据
function mcf_dim_local_index()
    if Dim == nil then return Reply(false, "dim_missing") end
    return Reply(true, nil, { index = Dim.LocalIndex() })
end
-- 物理帧：把本端新登记的声明物化进 data（索引在此冻结）
-- 由 scripts/api/03_restore.lua 的物理帧链调用，是唯一允许写 data.mcfDim 的时机
function mcf_dim_materialise()
    if Dim == nil or type(Dim.Materialise) ~= "function" then return false end
    return Dim.Materialise()
end
-- 换局清空本端登记状态（data 由引擎按局清理，这里不动）
function mcf_dim_reset()
    if Dim ~= nil and type(Dim.Reset) == "function" then Dim.Reset() end
    if Dim ~= nil and Dim.Switch ~= nil then Dim.Switch.pendingView = nil end
    registerTries = {}
    return true
end
-- 维度切换事件入口：所有端同帧执行，只写 data
-- params = "pid|seq|dim"
function MCF_DimSwitch(params)
    if Dim == nil or Dim.Switch == nil then return false end
    local pid, seq, dim = Dim.Switch.Parse(params)
    if pid == nil then return false end
-- 其他维度被禁用：快捷键也不放行（主世界始终可用）
    if Dim.Policy ~= nil and type(Dim.Policy.Blocked) == "function"
        and Dim.Policy.Blocked(dim) then
        return false
    end
-- 目标维度还没地形：先初始化，完成后再由 Dim.Init 落地这次切换
    if dim ~= Dim.OVERWORLD and (Dim.Gen == nil or type(Dim.Gen.Done) ~= "function"
        or not Dim.Gen.Done(dim)) then
        if Dim.Init ~= nil and type(Dim.Init.Switch) == "function" then
            Dim.Init.Switch(pid, seq, dim)
        end
-- 本次没有落地：返回 false，真正切换在初始化完成的那一帧
        return false
    end
    local applied = Dim.Switch.Apply(pid, seq, dim)
-- 本机玩家：共享记录真正落地后才把视图切换排进物理帧（事件回调里不动控件）
    if applied == true then
        local selfPid = mcf_dim_self_pid()
        if selfPid == pid then
            Dim.Switch.RequestView(dim)
        end
    end
    return applied == true
end
-- 初始化会话状态：给客户端提示与排查用
function mcf_dim_init_status()
    if Dim == nil or Dim.Init == nil then return Reply(false, "dim_missing") end
    local dim = Dim.Init.ActiveDim()
    local percent = 0
    if dim > 0 then percent = Dim.Init.ProgressOf(dim) end
    local done = false
    if dim > 0 and Dim.Gen ~= nil and type(Dim.Gen.Done) == "function" then
        done = Dim.Gen.Done(dim) == true
    end
    return Reply(true, nil, {
        active = dim > 0,
        dim = dim,
        percent = percent,
        done = done,
    })
end
-- 本机玩家的 pid：由人物模块提供（本模块不持有角色表）
function mcf_dim_self_pid()
    if type(MCF_CallScript) ~= "function" then return nil end
    local result = MCF_CallScript(MCF_Target("_mcf_players"), -1, "mcf_player_self_pid", {}, nil)
    if type(result) ~= "table" then return nil end
    local pid = tonumber(result.pid)
    if pid == nil then return nil end
    return math.floor(pid)
end
-- 请求切换本机玩家的维度：只排事件，不改任何共享状态
function mcf_dim_request(dim)
    if Dim == nil or Dim.Switch == nil then return { ok = false } end
    local target = Dim.Integer(dim, 0, Dim.INDEX_MAX)
    if target == nil then return { ok = false, err = "bad_dim" } end
    if target ~= Dim.OVERWORLD and Dim.DefByIndex(target) == nil then
        return { ok = false, err = "unknown_dim" }
    end
    local pid = mcf_dim_self_pid()
    if pid == nil then return { ok = false, err = "no_player" } end
    local seq = Dim.Switch.NextSequence(pid)
    if not seq then return { ok = false, err = "sequence" } end
    local payload = tostring(pid) .. "|" .. tostring(seq) .. "|" .. tostring(target)
    Grid.Api.SendEventLater("MCF_DimSwitch", payload, MCF_Target("_mcf"))
    return { ok = true, pid = pid, seq = seq, dim = target }
end
-- 旁观者本机视图切换：不需要 pid，不发共享事件，只排本机视图
-- 未注册 / 被禁用 / 未生成的维度一律拒绝（原因在 err 里）
function mcf_dim_observer_request(dim)
    if Dim == nil or type(Dim.Observer) ~= "table" then return Reply(false, "no_observer") end
    if type(Dim.Observer.Switch) ~= "function" then return Reply(false, "no_observer") end
    local ok, result = MCF_Invoke(Dim.Observer.Switch, dim, "api")
    if not ok or type(result) ~= "table" then return Reply(false, "call_failed") end
    if result.ok ~= true then
        return Reply(false, result.err or "refused", { dim = tonumber(result.dim) })
    end
    return Reply(true, nil, {
        dim = tonumber(result.dim),
        from = tonumber(result.from),
        unchanged = result.unchanged == true,
    })
end
-- 旁观者视图状态：观察者标记 + 本机维度 + 各维度生成态（面板 / 外部查询用）
function mcf_dim_observer_status()
    if Dim == nil or type(Dim.Observer) ~= "table" then return Reply(false, "no_observer") end
    local observer = false
    if type(Dim.Observer.IsObserver) == "function" then
        local ok, value = MCF_Invoke(Dim.Observer.IsObserver)
        observer = ok and value == true
    end
    local list = {}
    if type(Dim.Observer.List) == "function" then
        local ok, rows = MCF_Invoke(Dim.Observer.List)
        if ok and type(rows) == "table" then
            local i
            for i = 1, #rows do
                local row = rows[i]
                if type(row) == "table" then
                    list[i] = {
                        index = tonumber(row.index) or 0,
                        name = tostring(row.name or "?"),
                        generated = row.generated == true,
                        blocked = row.blocked == true,
                        current = row.current == true,
                        usable = row.usable == true,
                    }
                end
            end
        end
    end
    return Reply(true, nil, {
        observer = observer,
        moved = Dim.Observer.movedView == true,
        index = Dim.LocalIndex(),
        dims = list,
    })
end

