-- 06_structure_api.lua —— 结构与维度地形生成器的跨模组入口
local __MCF_SCOPE = MCFModules.core_entry
-- 统一返回表：CallScript 边界上裸数字 / nil / false 无法区分
local function Reply(ok, err, extra)
    local out = { ok = ok == true }
    if err ~= nil then out.err = err end
    if type(extra) == "table" then
        local k, v
        for k, v in pairs(extra) do out[k] = v end
    end
    return out
end
-- 结构声明的重试日志节流
local structureTries = {}
local function SpecOf(specs)
    if type(specs) ~= "table" then return nil end
    if type(specs[1]) == "table" then return specs[1] end
    if type(specs.key) == "string" then return specs end
    return nil
end
-- 登记一个结构（占位符调色板逐结构独立）
-- 返回 { ok, key, pending }
function mcf_structure_register(specs)
    if Structure == nil or type(Structure.Register) ~= "function" then
        return Reply(false, "structure_missing")
    end
    local spec = SpecOf(specs)
    if spec == nil then return Reply(false, "bad_spec") end
    local result = Structure.Register(spec)
    if type(result) ~= "table" or result.ok ~= true then
        local key = tostring(spec.key or "?")
        local err = type(result) == "table" and result.err or "bad_result"
        if structureTries[key] == nil then
            structureTries[key] = 0
            if Grid.Utils ~= nil and type(Grid.Utils.LogBoth) == "function" then
                MCF_Invoke(Grid.Utils.LogBoth,
                    "structure register rejected: " .. key .. " (" .. tostring(err) .. ")",
                    L"[MCF] 结构登记被拒: ", key, " (", tostring(err), ")")
            end
        end
        return Reply(false, err, { key = spec.key })
    end
    return Reply(true, nil, { key = result.key, pending = result.pending == true,
        existed = result.existed == true })
end
-- 列出结构；dim 省略时列出全部
function mcf_structure_list(dim)
    if Structure == nil then return Reply(false, "structure_missing") end
    local list = {}
    local key
    for key in pairs(Structure.defs) do list[#list + 1] = key end
    table.sort(list)
    if dim ~= nil then list = Structure.ForDim(dim) end
    local out = {}
    local i
    for i = 1, #list do
        local def = Structure.Def(list[i])
        if def ~= nil then
            out[#out + 1] = { key = def.key, dim = def.dim, anchor = def.anchor,
                variants = #def.variants, salt = def.salt }
        end
    end
    return Reply(true, nil, { count = #out, list = out })
end
-- 在指定位置放置一个结构；返回实际放下的格数
-- 参数用数组：{ key, col, row, dir, broadcast }
function mcf_structure_place(args)
    if Structure == nil or Blocks == nil then return { 0 } end
    local key = type(args) == "table" and (args[1] or args.key) or args
    local col = type(args) == "table" and (args[2] or args.col) or nil
    local row = type(args) == "table" and (args[3] or args.row) or nil
    local dir = type(args) == "table" and (args[4] or args.dir) or nil
    local broadcast = type(args) == "table" and (args[5] or args.broadcast) or nil
    local def = Structure.Def(key)
    if def == nil or col == nil or row == nil then return { 0 } end
    local dim = tonumber(def.dim) or 0
    local result = Blocks.WithViewDim(dim, function()
        return Structure.Place.Stamp(def, col, row, dir, broadcast == true)
    end)
    if type(result) ~= "table" then return { 0 } end
    return { tonumber(result.placed) or 0, tonumber(result.total) or 0 }
end
-- 先把结构定义物化进 data（物理帧调用，索引 / 定义在此冻结）
function mcf_structure_materialise()
    if Structure == nil or type(Structure.Materialise) ~= "function" then return false end
    return Structure.Materialise()
end
-- 换局清空本端结构登记
function mcf_structure_reset()
    if Structure ~= nil and type(Structure.Reset) == "function" then Structure.Reset() end
    structureTries = {}
    return true
end
-- 结构系统的状态：定义数量 + 版本号
function mcf_structure_status()
    if Structure == nil then return Reply(false, "structure_missing") end
    return Reply(true, nil, { rev = Structure.rev, count = Structure.Count() })
end
