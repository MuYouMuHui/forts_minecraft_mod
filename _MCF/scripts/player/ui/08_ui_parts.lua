-- 08_ui_parts.lua —— 九宫格拼装库
-- 引擎的 AddSpriteControl 只能把**一整张**贴图按 size 缩放，没有 nine-slice、
-- 没有 UV 裁剪、也没有图集帧（见 API/Forts Scripting API.md:734-795）。
-- 所以可变尺寸的面板只能拆成 9 个控件来拼：4 角定尺、4 边单向拉伸、1 中心双向拉伸。
-- 切片本身由 tools/gen_nei_textures.py 生成（读素材的 .mcmeta border），
-- 清单在 ui/nei/manifest.lua。这里的 Geometry() 必须和生成器的 geometry()
-- 逐像素一致——要改切分规则，两边一起改。
-- 用法：
-- NP.Build("MCFP_NEI_BOOK", "panel", x, y, 352, 420, z, { rightDist = 748 })
-- NP.Resize(handle, x, y, 352, 500)
-- NP.Destroy(handle)
local __MCF_SCOPE = MCFModules.inventory_ui -- 本机模块上下文
local NP = {}
__MCF_SCOPE.NP = NP
local SID = MCF_SID -- 装载期捕获本模组路径实例（皮肤包等模组的特效文件执行时会改指全局 MCF_SID，见 rig/actor/02_pose/01_pose.lua）
-- 九片的固定顺序（生成器与 Lua 共用）
NP.PART_KEYS = { "tl", "t", "tr", "l", "c", "r", "bl", "b", "br" }
-- manifest 拷进来的三张表
NP.PARTS = {}
NP.FIXED = {}
NP.ICONS = {}
-- prefix -> handle（同名重复 Build 会先销毁旧的）
NP.HANDLES = {}
NP.loaded = false
NP.loadTried = false
-- ★ 只落盘（SubLogFile，见 ui/01_layout.lua）：九宫格切片几何诊断，
-- 走裸 Log 会在每次重建 NEI 面板时刷控制台（"log 一直刷 MCFP 消息"那批）。
local function LogLine(msg)
    local text = "NEI parts: " .. tostring(msg)
    if type(__MCF_SCOPE.SubLogFile) == "function" then
        __MCF_SCOPE.SubLogFile(text)
        return
    end
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        MCFLog.Write("[MCF.Players] ", text, true)
        return
    end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, "[MCF.Players] " .. text)
    end
end
NP.Log = LogLine
local function AnchorTL()
    local a = __MCF_SCOPE.ANCHORS
    return (type(a) == "table" and a.top_left) or 0
end
-- 布局脚本 -------------------------------------------------------------------
-- 与 08_jei.lua 的 SetScreenX 同一机制：把控件钉在"距屏幕右边缘 d 像素"处。
-- 面板整体贴右，内部控件的 d = 面板右缘的 d - 控件在面板内的 x。
function NP.ApplyLayout(name, api, script)
    if type(api) ~= "function" then return false end
    local ok = MCF_Invoke(api, "", name, script)
    if type(EvaluateLayoutScript) == "function" then
        MCF_Invoke(EvaluateLayoutScript, "", name, true)
    end
    return ok == true
end
function NP.SetScreenX(name, rightDist)
    if type(rightDist) ~= "number" then return false end
    return NP.ApplyLayout(name, SetControlLayoutX, string.format("ScreenW-%.1f", rightDist))
end
NP.SetScreenY = function(name, topDist)
    if type(topDist) ~= "number" then return false end
    return NP.ApplyLayout(name, SetControlLayoutY, string.format("%.1f", topDist))
end
-- 清单 -----------------------------------------------------------------------
-- 两个引擎限制决定了这个函数的写法：
-- 1) dofile 只能在装载期跑，运行期调用会报
-- "dofile must run at initialisation" 并且拿到 nil；
-- 2) 引擎的 dofile 不把 chunk 的返回值带回来（执行了，但返回 nil）。
-- 所以：清单自己写全局 MCF_NEI_MANIFEST（db 阶段已经读过一次，这里通常直接命中），
-- 只有在全局没有时才补一次装载；之后全部走缓存，运行期绝不再碰 dofile。
function NP.Load(force)
    if NP.loaded and force ~= true then return true end
    if NP.loadTried and force ~= true then return NP.loaded end
    NP.loadTried = true
    NP.PARTS, NP.FIXED, NP.ICONS = {}, {}, {}
    local manifest = MCF_NEI_MANIFEST
    if type(manifest) ~= "table" then
        local okLoad, ret = pcall(SID.Load, "ui/nei/manifest.lua")
        manifest = MCF_NEI_MANIFEST
        if type(manifest) ~= "table" then manifest = ret end
        if type(manifest) ~= "table" and not okLoad then
            LogLine("manifest load failed: " .. tostring(ret))
        end
    end
    if type(manifest) ~= "table" then
        LogLine("manifest missing (run tools/gen_nei_textures.py)")
        NP.loaded = false
        return false
    end
    NP.scale = tonumber(manifest.scale) or 2
    local slices = manifest.slices or {}
    for name, part in pairs(slices) do
        if type(part) == "table" and type(part.border) == "table"
            and type(part.tl) == "string" then
            NP.PARTS[name] = part
        end
    end
    local fixed = manifest.fixed or {}
    for name, item in pairs(fixed) do
        if type(item) == "table" and type(item.sprite) == "string" then
            NP.FIXED[name] = item
        end
    end
    local icons = manifest.icons or {}
    for name, item in pairs(icons) do
        if type(item) == "table" and type(item.sprite) == "string" then
            NP.ICONS[name] = item
        end
    end
    NP.loaded = true
    return true
end
function NP.PartExists(name)
    NP.Load()
    return NP.PARTS[name] ~= nil
end
function NP.SpriteOf(partName, key)
    NP.Load()
    local part = NP.PARTS[partName]
    if part == nil then return nil end
    return part[key]
end
function NP.FixedSprite(name)
    NP.Load()
    local item = NP.FIXED[name]
    return (type(item) == "table" and item.sprite) or nil
end
function NP.IconSprite(name)
    NP.Load()
    local item = NP.ICONS[name]
    return (type(item) == "table" and item.sprite) or nil
end
-- 几何 -----------------------------------------------------------------------
-- 返回 { [part] = { x, y, w, h } }，与生成器 geometry() 完全一致：
-- wl = min(bl, floor(w/2))；wr = min(br, w - wl)；wc = w - wl - wr
-- 中间片宽/高 <= 0 时不建中心与相邻边，避免出现 0 尺寸控件（引擎会记错误）。
function NP.Geometry(w, h, border)
    local bl = tonumber(border[1]) or 0
    local br = tonumber(border[2]) or 0
    local bt = tonumber(border[3]) or 0
    local bb = tonumber(border[4]) or 0
    local wl = math.min(bl, math.floor(w / 2))
    local wr = math.min(br, w - wl)
    local ht = math.min(bt, math.floor(h / 2))
    local hb = math.min(bb, h - ht)
    local wc = w - wl - wr
    local hc = h - ht - hb
    local out = {
        tl = { 0, 0, wl, ht },
        tr = { w - wr, 0, wr, ht },
        bl = { 0, h - hb, wl, hb },
        br = { w - wr, h - hb, wr, hb },
    }
    if wc > 0 then
        out.t = { wl, 0, wc, ht }
        out.b = { wl, h - hb, wc, hb }
    end
    if hc > 0 then
        out.l = { 0, ht, wl, hc }
        out.r = { w - wr, ht, wr, hc }
    end
    if wc > 0 and hc > 0 then
        out.c = { wl, ht, wc, hc }
    end
    return out
end
-- manifest 里的 border 是**源图像素**，切片 PNG 已被预放大 scale 倍，
-- 所以屏幕上的角块尺寸 = border * scale。别拿源值直接摆控件，否则边框会细一半。
function NP.BorderPx(partName)
    local part = NP.PARTS[partName]
    if part == nil then return { 0, 0, 0, 0 } end
    local b = part.border
    local s = tonumber(NP.scale) or 1
    return { (tonumber(b[1]) or 0) * s, (tonumber(b[2]) or 0) * s,
        (tonumber(b[3]) or 0) * s, (tonumber(b[4]) or 0) * s }
end
function NP.MinSize(partName)
    local b = NP.BorderPx(partName)
    return b[1] + b[2], b[3] + b[4]
end
-- 控件创建 -------------------------------------------------------------------
local function NormalizeRect(x, y, w, h)
    x = math.floor((tonumber(x) or 0) + 0.5)
    y = math.floor((tonumber(y) or 0) + 0.5)
    w = math.max(1, math.floor((tonumber(w) or 1) + 0.5))
    h = math.max(1, math.floor((tonumber(h) or 1) + 0.5))
    return x, y, w, h
end
local function ApplyLook(name, opts)
    if type(opts) ~= "table" then return end
    if opts.tint ~= nil then
        __MCF_SCOPE.SetColour("", name, __MCF_SCOPE.ColourValue(opts.tint, nil))
    end
    if type(opts.alpha) == "number" and type(SetControlAlpha) == "function" then
        MCF_Invoke(SetControlAlpha, "", name, opts.alpha)
    end
end
-- 按 handle 的几何建（或重建）9 个控件
function NP.CreateControls(handle)
    if handle == nil then return false end
    NP.Load()
    if type(AddSpriteControl) ~= "function" then return false end
    local part = NP.PARTS[handle.part]
    if part == nil then
        LogLine("unknown part: " .. tostring(handle.part))
        return false
    end
    local opts = handle.opts or {}
    local geo = handle.rects
    local anchor = AnchorTL()
    local z = handle.z
    local rightDist = tonumber(opts.rightDist)
    local made = 0
    for i = 1, #NP.PART_KEYS do
        local key = NP.PART_KEYS[i]
        local rect = geo[key]
        local sprite = part[key]
        if rect ~= nil and type(sprite) == "string" then
            local name = handle.prefix .. "_" .. string.upper(key)
            local px = handle.x + rect[1]
            local py = handle.y + rect[2]
            local pw = math.max(1, rect[3])
            local ph = math.max(1, rect[4])
            local ok = MCF_Invoke(AddSpriteControl, "", name, sprite, anchor,
                { x = pw, y = ph, z = z }, { x = px, y = py, z = z }, false)
            if ok then
                handle.controls[key] = name
                made = made + 1
                if rightDist ~= nil then NP.SetScreenX(name, rightDist - rect[1]) end
                ApplyLook(name, opts)
            end
        end
    end
    return made > 0
end
-- 建一个九宫格部件。partName 取自 manifest 的短名（panel / list / card / ...）
-- x / y 是屏幕绝对坐标（仅当帧兜底用，真正的显示位置由布局脚本决定）
-- opts.rightDist：**该部件左沿**距屏幕右边缘的距离；给了就整块贴右（屏幕缩放不漂）
-- opts.tint / opts.alpha：整块染色 / 透明度
function NP.Build(prefix, partName, x, y, w, h, z, opts)
    if prefix == nil or partName == nil then return nil end
    NP.Load()
    local part = NP.PARTS[partName]
    if part == nil then
        LogLine("Build: unknown part " .. tostring(partName))
        return nil
    end
    local minW, minH = NP.MinSize(partName)
    x, y, w, h = NormalizeRect(x, y, w, h)
    if w < math.max(1, minW) then w = math.max(1, minW) end
    if h < math.max(1, minH) then h = math.max(1, minH) end
    NP.DestroyPrefix(prefix)
    local handle = {
        prefix = prefix,
        part = partName,
        x = x, y = y, w = w, h = h, z = tonumber(z) or 0,
        opts = opts or {},
        controls = {},
        rects = NP.Geometry(w, h, NP.BorderPx(partName)),
    }
    NP.HANDLES[prefix] = handle
    if not NP.CreateControls(handle) then
        LogLine("Build: no control created for " .. tostring(prefix))
        return nil
    end
    return handle
end
function NP.ControlsAlive(handle)
    if handle == nil or type(ControlExists) ~= "function" then return false end
    for _, name in pairs(handle.controls) do
        if ControlExists("", name) ~= true then return false end
    end
    return true
end
-- 改尺寸：几何没变就直接返回；变了就整块重建（9 个控件的摆位全变，重建最省心）
function NP.Resize(handle, x, y, w, h)
    if handle == nil then return nil end
    x, y, w, h = NormalizeRect(x, y, w, h)
    if handle.x == x and handle.y == y and handle.w == w and handle.h == h then
        return handle
    end
    local minW, minH = NP.MinSize(handle.part)
    if w < math.max(1, minW) then w = math.max(1, minW) end
    if h < math.max(1, minH) then h = math.max(1, minH) end
    NP.DestroyControls(handle)
    handle.x, handle.y, handle.w, handle.h = x, y, w, h
    handle.rects = NP.Geometry(w, h, NP.BorderPx(handle.part))
    handle.controls = {}
    NP.CreateControls(handle)
    return handle
end
function NP.DestroyControls(handle)
    if handle == nil or type(DeleteControl) ~= "function" then return end
    for key, name in pairs(handle.controls) do
        MCF_Invoke(DeleteControl, "", name)
        handle.controls[key] = nil
    end
end
function NP.Destroy(handle)
    if handle == nil then return end
    NP.DestroyControls(handle)
    if NP.HANDLES[handle.prefix] == handle then NP.HANDLES[handle.prefix] = nil end
end
function NP.DestroyPrefix(prefix)
    if prefix == nil then return end
    local handle = NP.HANDLES[prefix]
    if handle ~= nil then NP.Destroy(handle) end
end
-- 整块控制：显示 / 隐藏 / 染色（逐块下发）
function NP.Show(handle, show)
    if handle == nil or type(ShowControl) ~= "function" then return false end
    local any = false
    for _, name in pairs(handle.controls) do
        if MCF_Invoke(ShowControl, "", name, show == true) then any = true end
    end
    return any
end
function NP.SetTint(handle, colour)
    if handle == nil then return end
    for _, name in pairs(handle.controls) do
        __MCF_SCOPE.SetColour("", name, __MCF_SCOPE.ColourValue(colour, nil))
    end
end
function NP.SetAlpha(handle, alpha)
    if handle == nil or type(SetControlAlpha) ~= "function" then return end
    for _, name in pairs(handle.controls) do
        MCF_Invoke(SetControlAlpha, "", name, alpha)
    end
end
-- 定尺成品：1 个控件（槽位 / 按钮 / 标签页这类尺寸固定的东西）
function NP.BuildFixed(prefix, name, x, y, z, opts)
    local sprite = NP.FixedSprite(name)
    if sprite == nil then
        LogLine("BuildFixed: unknown fixed " .. tostring(name))
        return nil
    end
    local item = NP.FIXED[name]
    if type(AddSpriteControl) ~= "function" then return nil end
    NP.DestroyPrefix(prefix)
    x, y = NormalizeRect(x, y, item.w, item.h)
    local ctl = prefix .. "_IMG"
    local ok = MCF_Invoke(AddSpriteControl, "", ctl, sprite, AnchorTL(),
        { x = item.w, y = item.h, z = z }, { x = x, y = y, z = z }, false)
    if not ok then return nil end
    local o = opts or {}
    if type(o.rightDist) == "number" then NP.SetScreenX(ctl, o.rightDist) end
    ApplyLook(ctl, o)
    local handle = {
        prefix = prefix,
        part = name,
        fixed = true,
        x = x, y = y, w = item.w, h = item.h, z = z,
        opts = o,
        controls = { img = ctl },
        rects = { c = { 0, 0, item.w, item.h } },
    }
    NP.HANDLES[prefix] = handle
    return handle
end
-- 图标：小贴图（箭头 / 火焰 / 放大镜），可以任意缩放
function NP.BuildIcon(prefix, name, x, y, z, size, opts)
    local sprite = NP.IconSprite(name)
    if sprite == nil then
        LogLine("BuildIcon: unknown icon " .. tostring(name))
        return nil
    end
    local item = NP.ICONS[name]
    local w = tonumber(size) or item.w
    local h = math.floor(tonumber(size) * item.h / item.w + 0.5)
    if type(AddSpriteControl) ~= "function" then return nil end
    NP.DestroyPrefix(prefix)
    x, y = NormalizeRect(x, y, w, h)
    local ctl = prefix .. "_IMG"
    local ok = MCF_Invoke(AddSpriteControl, "", ctl, sprite, AnchorTL(),
        { x = w, y = h, z = z }, { x = x, y = y, z = z }, false)
    if not ok then return nil end
    local o = opts or {}
    if type(o.rightDist) == "number" then NP.SetScreenX(ctl, o.rightDist) end
    ApplyLook(ctl, o)
    local handle = {
        prefix = prefix, part = name, fixed = true,
        x = x, y = y, w = w, h = h, z = z, opts = o,
        controls = { img = ctl }, rects = { c = { 0, 0, w, h } },
    }
    NP.HANDLES[prefix] = handle
    return handle
end
-- 清空所有由本模块建的控件（切场景 / 关闭面板时调）
function NP.DestroyAll()
    local prefixes = {}
    for prefix in pairs(NP.HANDLES) do prefixes[#prefixes + 1] = prefix end
    for i = 1, #prefixes do NP.DestroyPrefix(prefixes[i]) end
    NP.HANDLES = {}
end
function NP.Count()
    local n = 0
    for _ in pairs(NP.HANDLES) do n = n + 1 end
    return n
end
-- 自检：manifest 里每个部件的九片是否都齐
function NP.Validate()
    NP.Load()
    local bad = {}
    local total = 0
    for name, part in pairs(NP.PARTS) do
        total = total + 1
        for i = 1, #NP.PART_KEYS do
            if type(part[NP.PART_KEYS[i]]) ~= "string" then
                bad[#bad + 1] = name .. "." .. NP.PART_KEYS[i]
            end
        end
    end
    if #bad > 0 then LogLine("Validate: " .. table.concat(bad, ", ")) end
    return total, #bad
end
