-- scripts/load/04_panel.lua —— 自带清单的九宫格拼装
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["04_panel"] = (tonumber(MCF_LOAD_TRACE["04_panel"]) or 0) + 1
local __MCF_SCOPE = MCFModules.loading_ui
local Panel = {}
__MCF_SCOPE.Panel = Panel
Panel.PART_KEYS = { "tl", "t", "tr", "l", "c", "r", "bl", "b", "br" }
Panel.PARTS = {}
Panel.HANDLES = {}
Panel.loaded = false
Panel.loadTried = false
Panel.scale = 2
local function LogLine(msg)
    if type(Log) == "function" then
        MCF_Invoke(Log, "[MCF.Load] vote panel: " .. tostring(msg))
    end
end
Panel.Log = LogLine
-- 清单由 scripts/load.lua 在初始化期读进 MCF_UI_MANIFEST；运行期只读全局。
function Panel.Load(force)
    if Panel.loaded and force ~= true then return true end
    if Panel.loadTried and force ~= true then return Panel.loaded end
    Panel.loadTried = true
    Panel.PARTS = {}
    local manifest = MCF_UI_MANIFEST
    if type(manifest) ~= "table" then
        -- 运行期 dofile 会被引擎拒绝；清单必须由 scripts/load.lua 在初始化期读进来。
        LogLine("manifest missing in script state (init load failed)")
    end
    if type(manifest) ~= "table" then
        LogLine("manifest missing (run docs/plans/tools/gen_vote_ui_textures.py)")
        Panel.loaded = false
        return false
    end
    Panel.scale = tonumber(manifest.scale) or 2
    local slices = manifest.slices or {}
    for name, part in pairs(slices) do
        if type(part) == "table" and type(part.border) == "table" then
            Panel.PARTS[name] = part
        end
    end
    Panel.loaded = true
    return true
end
function Panel.PartExists(name)
    Panel.Load()
    return Panel.PARTS[name] ~= nil
end
-- 几何：与生成器的 slice_geometry() / NP.Geometry 完全一致
-- wl = min(bl, floor(w/2))；wr = min(br, w - wl)；wc = w - wl - wr
-- 中间片宽/高 <= 0 时不建中心与相邻边（引擎不接受 0 尺寸控件）。
function Panel.Geometry(w, h, border)
    local bl = tonumber(border[1]) or 0
    local br = tonumber(border[2]) or 0
    local bt = tonumber(border[3]) or 0
    local bb = tonumber(border[4]) or 0
    -- border 全 0（进度条）：整张就是中间片
    if bl <= 0 and br <= 0 and bt <= 0 and bb <= 0 then
        return { c = { 0, 0, w, h } }
    end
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
-- 清单里的 border 是**源图像素**，切片 PNG 已被预放大 scale 倍，
-- 所以屏幕上的角块尺寸 = border * scale。
function Panel.BorderPx(partName)
    local part = Panel.PARTS[partName]
    if part == nil then return { 0, 0, 0, 0 } end
    local b = part.border
    local s = tonumber(Panel.scale) or 1
    return {
        (tonumber(b[1]) or 0) * s, (tonumber(b[2]) or 0) * s,
        (tonumber(b[3]) or 0) * s, (tonumber(b[4]) or 0) * s,
    }
end
function Panel.MinSize(partName)
    local b = Panel.BorderPx(partName)
    return b[1] + b[2], b[3] + b[4]
end
-- 控件创建
local function NormalizeRect(x, y, w, h)
    x = math.floor((tonumber(x) or 0) + 0.5)
    y = math.floor((tonumber(y) or 0) + 0.5)
    w = math.max(1, math.floor((tonumber(w) or 1) + 0.5))
    h = math.max(1, math.floor((tonumber(h) or 1) + 0.5))
    return x, y, w, h
end
local function SpriteOf(partName, key)  -- 精灵名：MCFV_<PART>_<KEY>
    return "MCFV_" .. string.upper(partName) .. "_" .. string.upper(key)
end
local function ApplyLook(name, opts, parent)  -- 染色 / 透明度
    if type(opts) ~= "table" then return end
    local host = parent or ""
    if opts.tint ~= nil and type(SetControlColour) == "function"
        and type(Colour) == "function" then
        local t = opts.tint
        local okC, col = pcall(Colour, t[1] or 255, t[2] or 255, t[3] or 255, t[4] or 255)
        if okC and col ~= nil then MCF_Invoke(SetControlColour, host, name, col) end
    end
    if type(opts.alpha) == "number" and type(SetControlAlpha) == "function" then
        MCF_Invoke(SetControlAlpha, host, name, opts.alpha)
    end
end
function Panel.CreateControls(handle)  -- 按 handle 的几何建（或重建）9 个控件
    if handle == nil then return false end
    Panel.Load()
    if type(AddSpriteControl) ~= "function" then return false end
    local part = Panel.PARTS[handle.part]
    if part == nil then
        LogLine("unknown part: " .. tostring(handle.part))
        return false
    end
    local opts = handle.opts or {}
    local geo = handle.rects
    local anchor = ANCHOR_TOP_LEFT or 0
    local z = handle.z
    local made = 0
    local parent = handle.parent or ""
    local ox, oy = 0, 0
    if parent == "" then ox, oy = Panel.ScreenOrigin() end
    for i = 1, #Panel.PART_KEYS do
        local key = Panel.PART_KEYS[i]
        local rect = geo[key]
        if rect ~= nil and rect[3] > 0 and rect[4] > 0 then
            local name = string.format("%s_%s", handle.prefix, string.upper(key))
            local px = ox + handle.x + rect[1]
            local py = oy + handle.y + rect[2]
            local pw = math.max(1, rect[3])
            local ph = math.max(1, rect[4])
            local ok
            if key == "c" and handle.clickable == true
                and type(AddButtonControl) == "function" then
                -- 中心片做成按钮：纹理仍是卡片底图（不是透明图），
                -- 既不会出现白色按钮方块，又能真正触发 OnControlActivated。
                ok = MCF_Invoke(AddButtonControl, parent, name, SpriteOf(handle.part, key),
                    anchor, { x = pw, y = ph, z = z }, { x = px, y = py, z = z }, "Normal")
            else
                ok = MCF_Invoke(AddSpriteControl, parent, name, SpriteOf(handle.part, key),
                    anchor, { x = pw, y = ph, z = z }, { x = px, y = py, z = z }, false)
            end
            if ok then
                handle.controls[key] = name
                made = made + 1
                ApplyLook(name, opts, parent)
            end
        end
    end
    return made > 0
end
-- 建一个九宫格部件
-- opts.tint = {r,g,b,a} 整块染色；opts.alpha = 0..1 透明度
function Panel.Build(prefix, partName, x, y, w, h, z, opts, parent, clickable)
    if prefix == nil or partName == nil then return nil end
    Panel.Load()
    local part = Panel.PARTS[partName]
    if part == nil then
        LogLine("Build: unknown part " .. tostring(partName))
        return nil
    end
    local minW, minH = Panel.MinSize(partName)
    x, y, w, h = NormalizeRect(x, y, w, h)
    if w < math.max(1, minW) then w = math.max(1, minW) end
    if h < math.max(1, minH) then h = math.max(1, minH) end
    Panel.DestroyPrefix(prefix)
    local handle = {
        prefix = prefix,
        part = partName,
        x = x, y = y, w = w, h = h, z = tonumber(z) or 0,
        opts = opts or {},
        parent = parent or "",
        clickable = clickable == true,
        controls = {},
        rects = Panel.Geometry(w, h, Panel.BorderPx(partName)),
    }
    Panel.HANDLES[prefix] = handle
    if not Panel.CreateControls(handle) then
        LogLine("Build: no control created for " .. tostring(prefix))
        return nil
    end
    return handle
end
function Panel.ControlsAlive(handle)
    if handle == nil or type(ControlExists) ~= "function" then return false end
    for _, name in pairs(handle.controls) do
        local ok, has = MCF_Invoke(ControlExists, handle.parent or "", name)
        if not (ok and has == true) then return false end
    end
    return true
end
-- 改尺寸：几何变了就整块重建（9 个控件的摆位全变，重建最省心）
function Panel.Resize(handle, x, y, w, h)
    if handle == nil then return nil end
    x, y, w, h = NormalizeRect(x, y, w, h)
    if handle.x == x and handle.y == y and handle.w == w and handle.h == h then
        return handle
    end
    local minW, minH = Panel.MinSize(handle.part)
    if w < math.max(1, minW) then w = math.max(1, minW) end
    if h < math.max(1, minH) then h = math.max(1, minH) end
    Panel.DestroyControls(handle)
    handle.x, handle.y, handle.w, handle.h = x, y, w, h
    handle.rects = Panel.Geometry(w, h, Panel.BorderPx(handle.part))
    handle.controls = {}
    Panel.CreateControls(handle)
    return handle
end
function Panel.DestroyControls(handle)
    if handle == nil or type(DeleteControl) ~= "function" then return end
    for key, name in pairs(handle.controls) do
        MCF_Invoke(DeleteControl, handle.parent or "", name)
        handle.controls[key] = nil
    end
end
function Panel.Destroy(handle)
    if handle == nil then return end
    Panel.DestroyControls(handle)
    if Panel.HANDLES[handle.prefix] == handle then Panel.HANDLES[handle.prefix] = nil end
end
function Panel.DestroyPrefix(prefix)
    if prefix == nil then return end
    local handle = Panel.HANDLES[prefix]
    if handle ~= nil then Panel.Destroy(handle) end
end
-- 整块控制：显示 / 隐藏 / 换套切片
function Panel.Show(handle, show)
    if handle == nil or type(ShowControl) ~= "function" then return false end
    local any = false
    for _, name in pairs(handle.controls) do
        if MCF_Invoke(ShowControl, handle.parent or "", name, show == true) then any = true end
    end
    return any
end
function Panel.SetSprite(handle, partName)  -- 换一套切片（如 card → card_on）
    if handle == nil or type(SetControlSprite) ~= "function" then return false end
    if Panel.PARTS[partName] == nil then return false end
    handle.part = partName
    local any = false
    for key, name in pairs(handle.controls) do
        local sprite = SpriteOf(partName, key)
        -- ★ SetControlSprite 的签名只有 (name, sprite)，没有 parent 参数。
        -- 多传一个 parent 会把 name 挤到 sprite 位，引擎就去加载
        if MCF_Invoke(SetControlSprite, name, sprite) then any = true end
    end
    return any
end
function Panel.SetTint(handle, tint)  -- 整块染色
    if handle == nil or type(SetControlColour) ~= "function" or type(Colour) ~= "function" then
        return
    end
    for _, name in pairs(handle.controls) do
        local okC, col = pcall(Colour, tint[1] or 255, tint[2] or 255, tint[3] or 255, tint[4] or 255)
        if okC and col ~= nil then MCF_Invoke(SetControlColour, handle.parent or "", name, col) end
    end
end
function Panel.SetAlpha(handle, alpha)
    if handle == nil or type(SetControlAlpha) ~= "function" then return end
    for _, name in pairs(handle.controls) do
        MCF_Invoke(SetControlAlpha, handle.parent or "", name, alpha)
    end
end
-- 面板定位：引擎没有"父控件"坐标系可用（9 片是各自独立的 HUD 控件），
-- 所以整块面板的居中要靠引擎的布局脚本**逐片**下发：
-- X = (ScreenW - panelW)/2 + rectX
-- Y = (ScreenH - panelH)/2 + rectY
-- 这些式子由引擎在真实分辨率下求值，换窗口大小不会漂。
function Panel.PanelSize()
    local cfg = (type(LoadUIConfig) == "table") and LoadUIConfig or {}
    local p = cfg.panel or {}
    return tonumber(p.width) or 1120, tonumber(p.height) or 640
end
-- 面板定位：用**绝对屏幕坐标**，不依赖 ScreenW/ScreenH 布局脚本
-- ★ 为什么不用 SetControlLayoutX("(ScreenW-W)/2+…")：
-- 布局脚本要在引擎的显示阶段由 EvaluateLayoutScript 求值，而加载界面是在
-- **物理帧 OnLoad** 里建的，那时求值器还没跑过一轮 —— 实测结果就是控件全部
-- 停在 (0,0) 或干脆不显示。
-- ★ 也不能写死 1600x900：实机窗口是 1200x700 时，面板会整体偏到右下角，
-- 右边的卡片直接被裁掉（用户截图反馈"位置不对"）。这里用引擎的
-- GetControlAbsolutePos 探针在**运行期量出真实屏幕尺寸**，再算居中原点。
Panel.DESIGN_W = 1600
Panel.DESIGN_H = 900
-- 实测屏幕尺寸（取不到时退回设计基准）
function Panel.MeasureScreen(force)
    if type(MCF_ScreenSize) == "function" then
        local w, h = MCF_ScreenSize(force)
        if type(w) == "number" and type(h) == "number" and w >= 320 and h >= 240 then
            return w, h
        end
    end
    return Panel.DESIGN_W, Panel.DESIGN_H
end
-- 自适应缩放系数：面板设计尺寸超过实测屏幕时等比缩小（只缩不放）
function Panel.FitScale()
    local cfg = type(LoadUIConfig) == "table" and LoadUIConfig or {}
    local pc = cfg.panel or {}
    local pw, ph = Panel.PanelSize()
    local sw, sh = Panel.MeasureScreen(false)
    local mx = tonumber(pc.fitMarginX) or 12
    local my = tonumber(pc.fitMarginY) or 12
    local kx = (sw - mx * 2) / pw
    local ky = (sh - my * 2) / ph
    local k = math.min(1, kx, ky)
    if not (k > 0.2 and k < 4) then k = 1 end
    return k
end
-- 缩放后的面板实际像素尺寸
function Panel.DisplaySize()
    local pw, ph = Panel.PanelSize()
    local k = Panel.FitScale()
    return math.max(1, math.floor(pw * k + 0.5)), math.max(1, math.floor(ph * k + 0.5))
end
-- 设计坐标 → 缩放后屏幕像素
function Panel.S(v)
    return (tonumber(v) or 0) * Panel.FitScale()
end
-- 屏幕原点：缩放后的面板居中，窗口过小时夹到 0
function Panel.ScreenOrigin()
    local w, h = Panel.MeasureScreen(false)
    local pw, ph = Panel.DisplaySize()
    local ox = math.floor((w - pw) / 2 + 0.5)
    local oy = math.floor((h - ph) / 2 + 0.5)
    if ox < 0 then ox = 0 end
    if oy < 0 then oy = 0 end
    return ox, oy
end
function Panel.PlaceCentered(name, x, y, z)
    if type(name) ~= "string" or name == "" then return false end
    if type(SetControlAbsolutePos) ~= "function" then return false end
    local ox, oy = Panel.ScreenOrigin()
    local zz = tonumber(z) or 0
    MCF_Invoke(SetControlAbsolutePos, "", name,
        { x = ox + math.floor((tonumber(x) or 0) + 0.5),
          y = oy + math.floor((tonumber(y) or 0) + 0.5), z = zz })
    return true
end
-- 把一整块九宫格摆到屏幕中央（逐片用各自的 rect 偏移）
function Panel.PlaceCenteredHandle(handle)
    if handle == nil then return end
    for key, name in pairs(handle.controls) do
        local rect = handle.rects and handle.rects[key]
        local rx = rect and rect[1] or 0
        local ry = rect and rect[2] or 0
        if handle.parent ~= nil and handle.parent ~= "" then
            if type(SetControlRelativePos) == "function" then
                MCF_Invoke(SetControlRelativePos, handle.parent, name,
                    { x = handle.x + rx, y = handle.y + ry, z = handle.z })
            end
        else
            Panel.PlaceCentered(name, handle.x + rx, handle.y + ry, handle.z)
        end
    end
end
-- 清空所有由本模块建的控件
function Panel.DestroyAll()
    local prefixes = {}
    for prefix in pairs(Panel.HANDLES) do prefixes[#prefixes + 1] = prefix end
    for i = 1, #prefixes do Panel.DestroyPrefix(prefixes[i]) end
    Panel.HANDLES = {}
end
function Panel.Count()
    local n = 0
    for _ in pairs(Panel.HANDLES) do n = n + 1 end
    return n
end
-- 定尺单图（缩略图 / 图标这类）：1 个控件，可任意缩放
function Panel.Image(prefix, sprite, x, y, w, h, z, opts)
    if type(sprite) ~= "string" or sprite == "" then return nil end
    if type(AddSpriteControl) ~= "function" then return nil end
    Panel.DestroyPrefix(prefix)
    x, y, w, h = NormalizeRect(x, y, w, h)
    local name = prefix .. "_IMG"
    local ok = MCF_Invoke(AddSpriteControl, "", name, sprite, ANCHOR_TOP_LEFT or 0,
        { x = w, y = h, z = tonumber(z) or 0 }, { x = x, y = y, z = tonumber(z) or 0 }, false)
    if not ok then return nil end
    ApplyLook(name, opts)
    local handle = {
        prefix = prefix, part = "image", fixed = true,
        x = x, y = y, w = w, h = h, z = tonumber(z) or 0,
        opts = opts or {}, controls = { img = name },
    }
    Panel.HANDLES[prefix] = handle
    return handle
end
function Panel.SetImageSprite(handle, sprite)
    if handle == nil or type(sprite) ~= "string" or type(SetControlSprite) ~= "function" then
        return false
    end
    return MCF_Invoke(SetControlSprite, handle.controls.img, sprite) == true
end
-- 自检：每个部件的切片是否都在清单里
function Panel.Validate()
    Panel.Load()
    local total, bad = 0, {}
    for name, part in pairs(Panel.PARTS) do
        total = total + 1
        if type(part.parts) ~= "table" or next(part.parts) == nil then
            bad[#bad + 1] = name
        end
    end
    if #bad > 0 then LogLine("Validate: " .. table.concat(bad, ", ")) end
    return total, #bad
end
MCF_LOAD_TRACE["04_panel_done"] = true
