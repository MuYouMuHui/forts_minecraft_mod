-- 07_blueprint_api.lua —— 蓝图注册 / 查询与传送事件入口
-- 引擎只认根 script.lua 里的全局函数，跨模组入口必须留在这里。
local __MCF_SCOPE = MCFModules.core_entry
local function Reply(ok, err, extra)
    local out = { ok = ok == true }
    if err ~= nil then out.err = err end
    if type(extra) == "table" then
        local k, v
        for k, v in pairs(extra) do out[k] = v end
    end
    return out
end
local function SpecOf(specs)
    if type(specs) ~= "table" then return nil end
    if type(specs[1]) == "table" then return specs[1] end
    if type(specs.key) == "string" then return specs end
    return nil
end
local function Log(text)
    if type(Grid) == "table" and type(Grid.Utils) == "table"
        and type(Grid.Utils.LogBoth) == "function" then
        MCF_Invoke(Grid.Utils.LogBoth, "[MCF.Blueprint] " .. tostring(text))
    end
end
-- 本机提示行：缺 DUI 时静默，不阻塞任何逻辑
local function Toast(key, zh, en)
    if type(MCF_DynamicUI_Show) ~= "function" then return false end
    local fallback = en or zh
-- 中文环境由 MCF_DuiToast 取 lang/dui.lua 的宽字符词条（如 dim_disabled），
-- 英文 / 俄文环境仍用英文兜底
    if type(MCF_DuiToast) == "function" then
        return MCF_DuiToast(key, "MCF_DIM_DENIED", fallback, 3, nil) == true
    end
    local text = fallback
    if type(MCF_DuiLang) == "function" then
        text = MCF_DuiLang(key, fallback)
    end
    local okShow = MCF_Invoke(MCF_DynamicUI_Show, "HUD", "MCF_DIM_DENIED", text, 3, nil)
    return okShow == true
end
-- 本机玩家 pid：mcf_dim_self_pid 的返回契约是数字，兼容 {ok,pid} 表形态。
local function SelfPid()
    if type(mcf_dim_self_pid) ~= "function" then return nil end
    local got = mcf_dim_self_pid()
    if type(got) == "number" then return math.floor(got) end
    if type(got) == "table" and got.ok == true then
        local pid = tonumber(got.pid)
        if pid ~= nil then return math.floor(pid) end
    end
    return nil
end
-- 登记一份蓝图（字符画 + 调色板 + 填充区）
function mcf_blueprint_register(specs)
    if type(Blueprint) ~= "table" or type(Blueprint.Register) ~= "function" then
        return Reply(false, "blueprint_missing")
    end
    local spec = SpecOf(specs)
    if spec == nil then return Reply(false, "bad_spec") end
    local result = Blueprint.Register(spec)
    if type(result) ~= "table" or result.ok ~= true then
        return Reply(false, (type(result) == "table" and result.err) or "bad_result",
            { key = spec.key })
    end
    return Reply(true, nil, {
        key = result.key, pending = result.pending == true,
        existed = result.existed == true,
    })
end
function mcf_blueprint_materialise()
    if type(Blueprint) ~= "table" or type(Blueprint.Materialise) ~= "function" then
        return false
    end
    return Blueprint.Materialise()
end
function mcf_blueprint_status()
    if type(Blueprint) ~= "table" then return Reply(false, "blueprint_missing") end
    local root = (type(data) == "table") and data.mcfBlueprint or nil
    local count = 0
    local source = (root ~= nil and root.defs) or Blueprint.defs or {}
    local _
    for _ in pairs(source) do count = count + 1 end
    return Reply(true, nil, { count = count, pending = #(Blueprint.pending or {}) })
end
-- 本机玩家身体接触传送门填充格 / 黑曜石框；供屏幕特效每几帧查询一次
function mcf_blueprint_fill_body(x, y)
    if type(Blueprint) ~= "table" or type(Blueprint.BodyRecordAt) ~= "function" then
        return { ok = false }
    end
    if type(x) == "table" then
        x, y = x[1] or x.x, x[2] or x.y
    end
    local xn, yn = tonumber(x), tonumber(y)
    if xn == nil or yn == nil then return { ok = false } end
    local got = Blueprint.BodyRecordAt(xn, yn)
    if got == nil then return { ok = false } end
    got.ok = true
    return got
end
-- 屏幕分辨率（全屏特效居中 / 覆盖旋转用）
function mcf_ui_screen_size()
    local w, h = 1600, 900
    if type(MCF_ScreenSize) == "function" then
        local ok, a, b = MCF_Invoke(MCF_ScreenSize)
        a, b = tonumber(a), tonumber(b)
        if ok and a ~= nil and b ~= nil and a > 0 and b > 0 then
            w, h = a, b
        end
    end
    return { w, h }
end
-- 本机玩家发起一次传送：只发共享事件，不改任何共享状态
function mcf_portal_request(recordKey)
    if type(recordKey) == "table" then
        recordKey = recordKey[1] or recordKey.recordKey
    end
    if type(Blueprint) ~= "table" or type(Blueprint.Active) ~= "function" then
        return { ok = false, err = "blueprint_missing" }
    end
    local rec = nil
    if type(recordKey) == "string" and recordKey ~= "" then
        rec = Blueprint.Active(recordKey)
    end
-- 记录键可能因缓存/重放时序失效：直接按本机玩家身体所在格再找一次
    if rec == nil and type(mcf_player_pos) == "function" then
        local pos = mcf_player_pos()
        if type(pos) == "table" and pos.ok == true then
            local got = Blueprint.BodyRecordAt(tonumber(pos.x), tonumber(pos.y))
            if got ~= nil then
                recordKey = got.recordKey
                rec = Blueprint.Active(recordKey)
            end
        end
    end
    if rec == nil then
        Log("request reject: no_record key=" .. tostring(recordKey))
        return { ok = false, err = "no_record" }
    end
    local selfPid = SelfPid()
    if selfPid == nil then
        Log("request reject: no_player key=" .. tostring(recordKey))
        return { ok = false, err = "no_player" }
    end
    if Dim == nil or Dim.Switch == nil then
        return { ok = false, err = "dim_missing" }
    end
-- 重进后本地计数可能落后于共享 data 里的已处理序号，取两者较大值
    local seen = nil
    if type(data) == "table" and type(data.mcfDimSwitch) == "table" then
        seen = data.mcfDimSwitch[tostring(math.floor(selfPid))]
    end
    local baseSeq = math.max(tonumber(Dim.switchSeq) or 0, tonumber(seen) or 0)
    local seq = baseSeq + 1
    Dim.switchSeq = seq
    local payload = tostring(math.floor(selfPid)) .. "|" .. tostring(seq) .. "|" .. recordKey
    if #payload > 128 or type(Grid.Api.SendEventLater) ~= "function" then
        Log("request reject: size key=" .. tostring(recordKey))
        return { ok = false, err = "size" }
    end
    local recExists = false
    if type(data) == "table" and type(data.mcfPlayers) == "table"
        and type(data.mcfPlayers.byId) == "table" then
        recExists = data.mcfPlayers.byId[tostring(math.floor(selfPid))] ~= nil
    end
    local valid, target = false, nil
    local def = Blueprint.Def(rec.key)
    if def ~= nil then
        target = Blueprint.LinkTarget(rec.dim, def)
        valid = Blocks.WithViewDim(rec.dim, function()
            return Blueprint.Validate(rec)
        end) == true
    end
-- 其他维度被禁用：本机先提示，不浪费一条广播（各端也会拒绝，这里只是提前反馈）
    if target ~= nil and Dim ~= nil and Dim.Policy ~= nil
        and type(Dim.Policy.Blocked) == "function" and Dim.Policy.Blocked(target) then
        Toast("dim_disabled", "本模式已禁用其他维度", "Other dimensions are disabled")
        Log("request reject: dim_disabled target=" .. tostring(target))
        return { ok = false, err = "dim_disabled" }
    end
-- 正在初始化：进度行已经在所有端显示，这里不再刷第二条提示
    if Dim ~= nil and Dim.Init ~= nil and type(Dim.Init.Busy) == "function"
        and Dim.Init.Busy() then
        Log("request reject: initializing")
        return { ok = false, err = "initializing" }
    end
    Log("request send pid=" .. tostring(selfPid) .. " seq=" .. tostring(seq)
        .. " key=" .. tostring(recordKey) .. " rec=" .. tostring(recExists)
        .. " valid=" .. tostring(valid) .. " dim=" .. tostring(rec.dim)
        .. " target=" .. tostring(target))
    Grid.Api.SendEventLater("MCF_PortalUse", payload, MCF_Target("_mcf"))
    return { ok = true, pid = math.floor(selfPid), seq = seq }
end
-- 共享事件：所有端同帧找/建配对门、写落点、切维度（根 script.lua 有同名包装）
function MCF_PortalUse_Impl(params)
    Log("event MCF_PortalUse params=" .. tostring(params))
    if type(params) ~= "string" then return false end
    local ps, ss, recordKey = string.match(params, "^(%d+)|(%d+)|(.+)$")
    local pid, seq = tonumber(ps), tonumber(ss)
    if pid == nil or seq == nil or recordKey == nil then return false end
    if pid < 1 or pid > 1600000 or seq < 1 or seq > 16000000 then return false end
    if type(Blueprint) ~= "table" or type(Blueprint.PortalUse) ~= "function" then
        return false
    end
    local ok, target = Blueprint.PortalUse(math.floor(pid), math.floor(seq), recordKey)
    if ok == true then
        local selfPid = SelfPid()
        if selfPid ~= nil and math.floor(selfPid) == math.floor(pid)
            and Dim ~= nil and Dim.Switch ~= nil then
            Dim.Switch.RequestView(target)
        end
    end
    return ok == true
end
-- 共享事件：门户成形 / 拆除对账（根 script.lua 有同名包装）
-- 实现 = Blueprint.OnPeerSync：form 按参数补建记录 + 补齐填充方块，
-- break 补拆；两端状态一致时是幂等无操作。
function MCF_PortalSync_Impl(params)
    if type(params) ~= "string" then return false end
    if type(Blueprint) ~= "table" or type(Blueprint.OnPeerSync) ~= "function" then
        return false
    end
    return Blueprint.OnPeerSync(params) == true
end