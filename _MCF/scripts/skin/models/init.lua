-- skin/models/init.lua —— 模型自动装配
MCFActors = MCFActors or {}
local Skin = MCFActors.Skin
local Settings = MCFActors.Settings or {}
local Models = Settings.Models or {}
local MOD_PATH = MCF_SID.ModPath
-- 启动期日志只写 log.txt：这里在模块载入阶段执行，
-- 日志上屏分级的全局补丁可能还没装上，裸 Log 会直接刷控制台
local function Diag(msg)
    local text = "[MCF.Actors] " .. tostring(msg)
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        local okWrite, wrote = MCF_Invoke(MCFLog.Write, "", text, true)
        if okWrite and wrote ~= false then return end
    end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, text)
        return
    end
    if type(Log) == "function" then Log(text) end
end
local function StripSlash(s)
    if type(s) ~= "string" then return s end
    return (s:gsub("[/\\]+$", ""))
end
local function ResolvePath(base, rel)
    if rel == nil then return nil end
    rel = tostring(rel)
    if rel:sub(1, 1) == "/" then return rel end
    return StripSlash(base) .. "/" .. rel
end
-- 把一段 characters.lua 配置展开成 Skin.Register 的 def
local function BuildModel(id, cfg)
    if type(cfg) ~= "table" then return nil, "Models." .. id .. " is not a table" end
    if type(cfg.parts) ~= "table" then return nil, "Models." .. id .. ".parts is missing" end
    local base = cfg.path or MOD_PATH
    local effectsDir = cfg.effectsDir or "effects"
    local parts = {}
    local headLen, bodyLen, legLen = 0.45, 0.675, 0.675
    for name, src in pairs(cfg.parts) do
        if type(src) ~= "table" then
            return nil, "Models." .. id .. ".parts." .. tostring(name) .. " must be a table"
        end
        local p = {}
        for k, v in pairs(src) do p[k] = v end
-- 特效路径：config 里写"相对 effects 目录的文件名"即可
        if cfg.effect ~= nil then
            local file = cfg.effect[name] or (name .. ".lua")
            p.effect = ResolvePath(base, ResolvePath(effectsDir, file))
        end
        if cfg.mirrorEffect ~= nil then
            local file = cfg.mirrorEffect[name]
            if file ~= nil then
                p.mirrorEffect = ResolvePath(base, ResolvePath(effectsDir, file))
            end
        end
-- 受伤泛红：与 effect / mirrorEffect 同名规则，缺失的部件沿用原色贴图
        if cfg.hurtEffect ~= nil then
            local file = cfg.hurtEffect[name]
            if file ~= nil then
                p.hurtEffect = ResolvePath(base, ResolvePath(effectsDir, file))
            end
        end
        if cfg.hurtMirrorEffect ~= nil then
            local file = cfg.hurtMirrorEffect[name]
            if file ~= nil then
                p.hurtMirrorEffect = ResolvePath(base, ResolvePath(effectsDir, file))
            end
        end
        local len = tonumber(p.len)
        if len == nil or len <= 0 then
            return nil, "Models." .. id .. ".parts." .. tostring(name) .. ".len must be > 0"
        end
        p.len = len
        local w = tonumber(p.w)
        if w == nil or w <= 0 then p.w = len else p.w = w end
        if name == "head" then headLen = len end
        if name == "body" then bodyLen = len end
        if name == "legL" or name == "legR" then legLen = len end
        parts[name] = p
    end
-- 站立总高：以 config 里写的为准；没写就按 头 + 躯干 + 腿 推
    local height = tonumber(cfg.height) or (headLen + bodyLen + legLen)
-- 顺序数组：config 里没写就交给 skin.lua 自动推导（根部件在前）
    local function NameList(list)
        if type(list) ~= "table" or #list == 0 then return nil end
        local out = {}
        for i = 1, #list do
            if parts[list[i]] == nil then return nil end
            out[i] = list[i]
        end
        return out
    end
-- 先整体透传 cfg 的自定义字段（preview 预览头像 / panelHidden 面板隐藏等），
-- 再覆盖计算字段。上一版只拷贝固定字段，preview / panelHidden 全被丢掉——
-- 表现为面板不显示头像、村民的 panelHidden 过滤失效
    local out = {}
    for k, v in pairs(cfg) do out[k] = v end
    out.id = cfg.id or id
    out.name = cfg.name or id
    out.height = height
    out.canvasPx = tonumber(cfg.canvasPx) or 128
    out.parts = parts
    out.order = NameList(cfg.order)
    out.drawOrder = NameList(cfg.drawOrder)
    out.partNames = NameList(cfg.partNames)
    return out
end
local function RegisterModel(id)
    local cfg = Models[id]
    if type(cfg) ~= "table" then
        Diag("skin config: Models." .. tostring(id) .. " missing")
        return false
    end
    local def, why = BuildModel(id, cfg)
    if def == nil then
        Diag("skin build FAILED: " .. tostring(why))
        return false
    end
    local out, err = Skin.Register(def)
    if out == nil then
        Diag("skin register FAILED: " .. tostring(err))
        return false
    end
    Diag(string.format("skin registered: %s (%s) %s parts, %.2f cells",
        tostring(out.id), tostring(out.name),
        tostring(out.order ~= nil and #out.order or "?"), out.height))
    return true
end
-- 先按 ModelOrder（第一个成为默认皮肤），再补上没列进去的模型
local order = Settings.ModelOrder
local done = {}
if type(order) == "table" then
    for i = 1, #order do
        local id = order[i]
        if Models[id] ~= nil then
            RegisterModel(id)
            done[id] = true
        end
    end
end
local rest = {}
for id in pairs(Models) do
    if not done[id] then rest[#rest + 1] = id end
end
table.sort(rest)
for i = 1, #rest do RegisterModel(rest[i]) end
-- 兼容旧代码：没有 ModelOrder 时至少保证有默认皮肤
if Skin.DEFAULT == nil then
    Diag("skin config: no model registered")
end
-- 对外注册入口：第三方皮肤包通过 actors_skin_pack_register
-- （modules/players/api.lua）在本模组环境里调这里，复用上面的装配逻辑。
-- ids = 待（重）注册的 Models 键名数组；返回 成功数, 失败 id 数组
MCFActors.SkinAPI = {
    RegisterIds = function(ids)
        if type(ids) ~= "table" then return 0, {} end
        local okCount, failed = 0, {}
        for i = 1, #ids do
            if RegisterModel(ids[i]) then
                okCount = okCount + 1
            else
                failed[#failed + 1] = ids[i]
            end
        end
        return okCount, failed
    end,
}
