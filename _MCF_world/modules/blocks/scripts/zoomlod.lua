-- modules/blocks/scripts/zoomlod.lua —— 相机缩放分级 LOD 数值配置与判定
MCFBlocks = MCFBlocks or {}
local Grid = MCFBlocks.Grid
local Util = MCFBlocks.Util
local ZL = {}
MCFBlocks.ZoomLod = ZL
ZL.Config = {
    Enabled = true,                -- 总开关：false = 保持原有全细节绘制
    Level1Cells = 450,             -- 进入 1 级缩放的视野格数阈值（约 26×18 格；黑幕转粗模式 + 开启 2x2 方块合批）
    Level2Cells = 3200,            -- 进入 2 级缩放的视野格数阈值（约 57×57 格）
    Level3Cells = 0,               -- 保留字段：3 级不再按绝对格数触发，改由覆盖率 / 最远缩放判定
    Level1Coverage = 0.15,         -- 视野覆盖地图比例阈值 1 级
    Level2Coverage = 0.40,         -- 视野覆盖地图比例阈值 2 级
    Level3Coverage = 0.82,         -- 视野覆盖地图比例阈值 3 级（含滞回约 85% 覆盖时禁用黑幕）
    Level3ZoomRatio = 0.88,        -- 相机缩放到最远档的比例阈值 3 级（无 GetMaxZoom 时用 FarZoomAbs 兜底）
    FarZoomAbs = 25,               -- 引擎缩放上限兜底值（与 _MCF/config/camera.lua 的 ZOOM_MAX 一致）
    Hysteresis = 0.04,             -- 阈值滞回比例：防止缩放边界反复跳级（越小响应越及时）
    BlockChunkBudget = { [1] = 0, [2] = 0, [3] = 0 }, -- 保留字段：方块细节改由 batching 重复纹理合并，不再使用粗块代表方块
    MaxBlockStride = 1,            -- 保留字段：不再使用粗块方块层
    BlockLodMinLevel = 99,         -- 保留字段：不再禁用逐格方块层
    CaveBgOffLevel = 99,           -- 保留字段：矿洞背景改由平铺合批保留细节
    CaveBatchMinLevel = 99,        -- 保留字段：背景不再随缩放走 LOD / 平铺合批，始终逐格
    SolidBatchMinLevel = 1,        -- 从第几级缩放开始启用实心方块 2x2 合批（0 级近景逐格原贴图）
    MaskMode = { [0] = "full", [1] = "coarse", [2] = "coarse", [3] = "off" }, -- 各级黑幕模式
    ChunkBuildsPerFrame = 64,      -- 粗块方块单帧最多新扫描的块数（分帧铺开防卡顿）
    ControlDeletePerFrame = 1200,  -- LOD 切换时单帧最多删除的旧控件数
    ControlHidePerFrame = 400,     -- 退出 LOD 时单帧最多隐藏的粗块控件数
    SpecialBlockNames = {          -- 缩放概览时优先保留的关键方块名
        torch = true, glowstone = true, shroomlight = true, lava = true, lava_flow = true,
        water = true, water_flow = true, chest = true, crafting_table = true, furnace = true,
        furnace_lit = true, bed = true, tnt = true, nether_portal = true, end_rod = true,
        crying_obsidian = true, ender_chest = true, magma_block = true, brewing_stand = true,
    },
}
-- 当前缩放 LOD 状态
ZL.level = 0           -- 0 = 全细节，1/2/3 = 逐级激进缩放 LOD
ZL.stride = 1          -- 粗块方块边长（格）；1 = 不用粗块层
ZL.maskMode = "full"   -- 黑幕模式：full / coarse / off
ZL.caveBgOff = false   -- 是否关闭矿洞背景特效
ZL.blockLodOn = false  -- 是否启用粗块方块层
ZL.visibleCells = 0    -- 当前视野内地图格数
ZL.coverage = 0        -- 当前视野覆盖地图比例
-- 取当前相机视野在格子上的未裁剪跨度（平移时保持稳定，用于选 stride）
local function CameraSpanCells()
    local cell = tonumber(Grid ~= nil and Grid.cellSize or 0) or 0
    if cell <= 0 then return 1, 1 end
    local minX, maxX, minY, maxY
    if type(GetCamera) == "function" then
        local ok, cam = MCF_Invoke(GetCamera)
        if ok and type(cam) == "table"
            and Util.IsFinite(cam.MinX) and Util.IsFinite(cam.MaxX)
            and Util.IsFinite(cam.MinY) and Util.IsFinite(cam.MaxY) then
            minX, maxX, minY, maxY = cam.MinX, cam.MaxX, cam.MinY, cam.MaxY
            if maxX < minX then minX, maxX = maxX, minX end
            if maxY < minY then minY, maxY = maxY, minY end
        end
    end
    if minX == nil then
        local cols = tonumber(Grid.columns) or 1
        local rows = tonumber(Grid.rows) or 1
        return math.max(1, cols), math.max(1, rows)
    end
    local vcols = math.ceil((maxX - minX) / cell) + 1
    local vrows = math.ceil((maxY - minY) / cell) + 1
    if vcols < 1 then vcols = 1 end
    if vrows < 1 then vrows = 1 end
    return vcols, vrows
end
-- 命中某一级阈值（inLevel = 当前已在该级或更高，使用放宽后的下限）
-- 3 级全览：按地图覆盖率或相机最远缩放判定，避免大图仅凭绝对格数提前禁用黑幕
local function HitLevel3(coverage, zoomRatio, inLevel)
    local C = ZL.Config
    local h = tonumber(C.Hysteresis) or 0
    local f = inLevel and (1 - h) or (1 + h)
    local cov = tonumber(C.Level3Coverage) or 0
    if cov > 0 then
        local thr = cov * f
        if thr > 1 then thr = 1 end
        if coverage >= thr then return true end
    end
    local zr = tonumber(C.Level3ZoomRatio) or 0
    if zr > 0 and zoomRatio ~= nil then
        local thr = zr * f
        if thr > 0.999 then thr = 0.999 end
        if zoomRatio >= thr then return true end
    end
    return false
end
local function HitLevel(k, cells, coverage, inLevel)
    local C = ZL.Config
    local h = tonumber(C.Hysteresis) or 0
    local f = inLevel and (1 - h) or (1 + h)
    local cellsThr = tonumber(C["Level" .. k .. "Cells"]) or 0
    local covThr = tonumber(C["Level" .. k .. "Coverage"]) or 0
    if cellsThr > 0 and cells >= cellsThr * f then return true end
    if covThr > 0 and coverage >= covThr * f then return true end
    return false
end
-- 每显示帧调用：根据视野跨度 / 覆盖率更新当前缩放 LOD 档位与粗化参数
function ZL.Update()
    local C = ZL.Config
    if C.Enabled ~= true or Grid == nil or type(Grid.IsReady) ~= "function" or Grid.IsReady() ~= true then
        ZL.level = 0
        ZL.stride = 1
        ZL.maskMode = "full"
        ZL.caveBgOff = false
        ZL.blockLodOn = false
        return
    end
    local cols, rows = tonumber(Grid.columns) or 0, tonumber(Grid.rows) or 0
    if cols < 1 or rows < 1 then
        ZL.level = 0
        ZL.stride = 1
        ZL.blockLodOn = false
        return
    end
    local c1, c2, r1, r2 = Grid.ViewExtents(1)
    local vcols = math.max(0, (tonumber(c2) or 0) - (tonumber(c1) or 0) + 1)
    local vrows = math.max(0, (tonumber(r2) or 0) - (tonumber(r1) or 0) + 1)
    local cells = vcols * vrows
    local mapCells = cols * rows
    local coverage = 0
    if mapCells > 0 then coverage = cells / mapCells end
    if coverage > 1 then coverage = 1 end
    local zoomRatio = nil
    if type(GetCameraZoom) == "function" then
        local okZ, z = MCF_Invoke(GetCameraZoom)
        z = okZ and tonumber(z) or nil
        local mz = nil
        if type(GetMaxZoom) == "function" then
            local okM, v = MCF_Invoke(GetMaxZoom)
            mz = okM and tonumber(v) or nil
        end
        if mz == nil or mz <= 0 then mz = tonumber(C.FarZoomAbs) or 25 end
        if z ~= nil and z > 0 and mz > 0 then zoomRatio = z / mz end
    end
    local prev = tonumber(ZL.level) or 0
    local level = 0
    if HitLevel3(coverage, zoomRatio, prev >= 3) then
        level = 3
    elseif HitLevel(2, cells, coverage, prev >= 2) then
        level = 2
    elseif HitLevel(1, cells, coverage, prev >= 1) then
        level = 1
    end
    local budget = 0
    local budgets = C.BlockChunkBudget
    if type(budgets) == "table" then budget = tonumber(budgets[level]) or 0 end
    local stride = 1
    if level >= (tonumber(C.BlockLodMinLevel) or 2) and budget > 0 then
        local spanCols, spanRows = CameraSpanCells()
        local maxStride = math.floor(tonumber(C.MaxBlockStride) or 128)
        if maxStride < 2 then maxStride = 2 end
        stride = 2
        while stride < maxStride do
            local chunks = math.ceil(spanCols / stride) * math.ceil(spanRows / stride)
            if chunks <= budget then break end
            stride = stride * 2
        end
    end
    local maskModes = C.MaskMode
    local maskMode = (type(maskModes) == "table" and maskModes[level]) or nil
    if maskMode == nil then
        if level >= 3 then
            maskMode = "off"
        elseif level >= 1 then
            maskMode = "coarse"
        else
            maskMode = "full"
        end
    end
    ZL.level = level
    ZL.stride = stride
    ZL.maskMode = maskMode
    ZL.caveBgOff = level >= (tonumber(C.CaveBgOffLevel) or 2)
    ZL.blockLodOn = (level >= (tonumber(C.BlockLodMinLevel) or 2) and stride > 1)
    ZL.visibleCells = cells
    ZL.coverage = coverage
end
-- 供其他模块安全读取黑幕模式（模块不存在时按全细节处理）
function ZL.GetMaskMode()
    if ZL.Config.Enabled ~= true then return "full" end
    return ZL.maskMode or "full"
end
-- 重置档位（换图 / 换维度时清滞回状态）
function ZL.Reset()
    ZL.level = 0
    ZL.stride = 1
    ZL.maskMode = "full"
    ZL.caveBgOff = false
    ZL.blockLodOn = false
    ZL.visibleCells = 0
    ZL.coverage = 0
end
return ZL
