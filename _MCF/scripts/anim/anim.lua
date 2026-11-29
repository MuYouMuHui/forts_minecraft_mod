--  scripts/anim/anim.lua —— 动画：装配 + 编译 + 注册表（三合一）
MCFActors = MCFActors or {}
local A = MCFActors.Anim or {}
MCFActors.Anim = A
MCFActors.Defs = MCFActors.Defs or {}
-- 缓动 ------------------------------------------------------------------------
local EASES = {
    linear = function(u) return u end,
    ["in"] = function(u) return u * u end,
    out = function(u) return 1 - (1 - u) * (1 - u) end,
    in_out = function(u) return u * u * (3 - 2 * u) end,
    step = function(u) if u >= 1 then return 1 end return 0 end,
}
function A.Ease(name, u)
    local fn = EASES[name or "linear"] or EASES.linear
    return fn(u)
end
-- 装配：Settings.Anim -> Defs（n 缺省用键名） ---------------------------------
local S = MCFActors.Settings
if type(S) == "table" and type(S.Anim) == "table" then
    for name, def in pairs(S.Anim) do
        if type(def) == "table" then
            local out = {}
            for k, v in pairs(def) do out[k] = v end
            if out.n == nil then out.n = name end
            MCFActors.Defs[name] = out
        elseif type(Log) == "function" then
            Log("[MCF.Actors] config: Settings.Anim." .. tostring(name) .. " is not a table, skipped")
        end
    end
end
-- 编译 ------------------------------------------------------------------------
local function CopyKey(src, t, p)
    return { t = t, p = p, r = src.r or 0, x = src.x, y = src.y, e = src.e }
end
function A.Compile(def)
    if type(def) ~= "table" then return nil end
    local C = {
        n = def.n or "?",
        T = math.max(1, tonumber(def.T) or 1),
        lp = def.lp == true,
        hd = def.hd == true,
        P = {},
        O = {},
        E = nil,
    }
    local byPart, keys = {}, def.keys or {}
    for i = 1, #keys do
        local k = keys[i]
        if type(k) == "table" and type(k.p) == "string" then
            local g = byPart[k.p]
            if g == nil then
                g = {}
                byPart[k.p] = g
                C.O[#C.O + 1] = k.p
            end
            g[#g + 1] = k
        end
    end
    for p, g in pairs(byPart) do
        table.sort(g, function(a, b) return (a.t or 0) < (b.t or 0) end)
        local out = {}
        if (g[1].t or 0) > 0 then out[#out + 1] = CopyKey(g[1], 0, p) end
        for i = 1, #g do out[#out + 1] = CopyKey(g[i], tonumber(g[i].t) or 0, p) end
        local last = out[#out]
        if last.t < C.T then out[#out + 1] = CopyKey(last, C.T, p) end
        C.P[p] = out
    end
    if type(def.events) == "table" and #def.events > 0 then
        local ev = {}
        for i = 1, #def.events do
            local e = def.events[i]
            if type(e) == "table" and tonumber(e.t) ~= nil then
                ev[#ev + 1] = { t = tonumber(e.t), n = tostring(e.n or "?") }
            end
        end
        table.sort(ev, function(a, b) return a.t < b.t end)
        C.E = ev
    end
    return C
end
-- 采样 ------------------------------------------------------------------------
local function FindSpan(g, t)
    local i, n = 1, #g
    while i < n and (g[i + 1].t or 0) <= t do i = i + 1 end
    return i
end
function A.SamplePart(C, p, t)
    local g = C.P[p]
    if g == nil or #g == 0 then return 0, 0, 0 end
    local i = FindSpan(g, t)
    local a = g[i]
    local b = g[i + 1] or a
    local span = (b.t or 0) - (a.t or 0)
    local u = 0
    if span > 0 then
        u = (t - (a.t or 0)) / span
        if u < 0 then u = 0 end
        if u > 1 then u = 1 end
    end
    u = A.Ease(a.e, u)
    local rA, rB = tonumber(a.r) or 0, tonumber(b.r) or 0
    local ax, ay = tonumber(a.x) or 0, tonumber(a.y) or 0
    local bx, by = tonumber(b.x) or 0, tonumber(b.y) or 0
    return rA + (rB - rA) * u, ax + (bx - ax) * u, ay + (by - ay) * u
end
function A.SamplePose(C, t, pose, names)
    if C == nil then return pose end
    names = names or C.O
    for i = 1, #names do
        local p = names[i]
        local r, px, py = A.SamplePart(C, p, t)
        local s = pose[p]
        if s == nil then s = { r = 0, x = 0, y = 0 }; pose[p] = s end
        s.r, s.x, s.y = r, px, py
    end
    return pose
end
-- 注册表 ----------------------------------------------------------------------
A.reg = {}
A.built = 0
function A.BuildAll()
    A.reg = {}
    local n = 0
    for name, def in pairs(MCFActors.Defs) do
        local C = A.Compile(def)
        if C ~= nil then
            C.n = name
            A.reg[name] = C
            n = n + 1
        end
    end
    A.built = n
    return n
end
function A.Get(name)
    if name == nil then return nil end
    return A.reg[name]
end
function A.Names()
    local out = {}
    for name in pairs(A.reg) do out[#out + 1] = name end
    table.sort(out)
    return out
end
function A.Count()
    local n = 0
    for _ in pairs(A.reg) do n = n + 1 end
    return n
end
