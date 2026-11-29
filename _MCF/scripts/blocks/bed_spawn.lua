-- blocks/bed_spawn.lua —— 临时复活点：右键床登记，死亡后优先在床面复活
-- 需求：
-- · 玩家对着自己够得着的床（床头 / 床尾任意一格）右键，就把这张床登记成
-- 自己的临时复活点，HUD 提示"复活点已绑定"，约 3 秒后自动消失；
-- · 登记只属于右键的那名玩家本人 —— 同一张床可以被多名玩家各自登记，互不覆盖；
-- · 每人只保留最新一张：再右键别的床就覆盖上一张；
-- · 死亡复活时优先在登记的床面复活；床被拆掉 / 移除后登记立即失效，
-- 复活自动回退到现有的统一出生点（Actors.RespawnPoint 的原公式）。
-- **起床战争模式禁用这套机制** —— 右键床不再保存出生点，
-- 复活一律回本队家岛的统一出生点。开关在 config/mode.lua 的
-- BedWars.BedSpawnDisabled（默认 true），判定只在本文件的 Enabled() 一处：
-- RegisterAtMouse 直接返回 false（右键照常往下走），PointFor 返回 nil
-- （复活回退到统一出生点），跨端事件 OnEvent 也一律丢弃。
-- 为什么单独一个文件：
-- bed.lua 已经承担"双格放置 + 配对表 + 拆除连带"，这里只做"谁绑了哪张床"。
-- 两者都挂在 Blocks 上，但职责分开，改一处不会牵动另一处。
-- 共同数据：data.mcfBedSpawns[tostring(playerId)] = { col, row, team, serial }
-- · 规模 = 在线人数，每人 1 条，读 O(1)；
-- · serial = 写入时的世界序号，换局后旧条目自动作废（双保险，Reset 也会清）。
Blocks.BedSpawn = Blocks.BedSpawn or {}
local BS = Blocks.BedSpawn
local GridGrid = Grid.Grid
-- HUD 提示行 id：DynamicUI 对同名项先移除再重建，不会叠行
local TOAST_ID = "MCF_BED_SPAWN"
-- 配置（config/blocks.lua）：读不到时用这里的兜底值
local function Cfg()
    if type(Blocks.config) == "table" then return Blocks.config end
    return nil
end
-- 本局是不是起床战争（"床不保存出生点"的判定依据）
local function BedwarsMode()
    if type(Grid) ~= "table" or type(Grid.Mode) ~= "table"
        or type(Grid.Mode.Current) ~= "function" then
        return false
    end
    local ok, mode = MCF_Invoke(Grid.Mode.Current)
    return ok and tostring(mode) == "bedwars"
end
-- 起床战争里是否关闭"右键床保存出生点"（config/mode.lua 的 BedWars.BedSpawnDisabled）
local function BedwarsNoBedSpawn()
    if not BedwarsMode() then return false end
    if type(Mode) ~= "table" or type(Mode.config) ~= "table"
        or type(Mode.config.BedWars) ~= "table" then
        return true   -- 配置拿不到时按"禁用"处理：需求默认就是关掉
    end
    return Mode.config.BedWars.BedSpawnDisabled ~= false
end
local function Enabled()
    local cfg = Cfg()
    if type(cfg) == "table" and cfg.BedSpawnEnabled == false then return false end
-- ★ 需求：起床战争里床不再保存出生点
    if BedwarsNoBedSpawn() then return false end
    return true
end
local function ToastSeconds()
    local cfg = Cfg()
    local n = (type(cfg) == "table") and tonumber(cfg.BedSpawnToastSeconds) or nil
    if n == nil or n <= 0 then n = 3 end
    return n
end
-- 本机玩家 id（登记用）：优先 State.localPlayerId，退化到被操控人物
local function LocalPid()
    if type(MCFActors) ~= "table" then return nil end
    local state = MCFActors.State
    if type(state) ~= "table" then return nil end
    local pid = tonumber(state.localPlayerId)
    if pid ~= nil then return math.floor(pid) end
    local actor = state.controlled
    if type(actor) == "table" then
        pid = tonumber(actor.playerId)
        if pid ~= nil then return math.floor(pid) end
    end
    return nil
end
-- 本局世界序号（换局 +1）：登记条目带上它，跨局残留自动识别
local function WorldSerial()
    if type(mcf_api_GetWorldSerial) == "function" then
        local ok, value = MCF_Invoke(mcf_api_GetWorldSerial)
        if ok and tonumber(value) ~= nil then return math.floor(tonumber(value)) end
    end
    if type(data) == "table" and type(data.mcfWorld) == "table" then
        return math.floor(tonumber(data.mcfWorld.serial) or 0)
    end
    return 0
end
local function KeyOf(pid)
    return tostring(math.floor(tonumber(pid) or 0))
end
-- 共同表（create = true 时按需建表；只读调用不会写 data）
local function Root(create)
    if type(data) ~= "table" then
        if create ~= true then return nil end
        data = {}
    end
    local root = data.mcfBedSpawns
    if type(root) ~= "table" then
        if create ~= true then return nil end
        root = {}
        data.mcfBedSpawns = root
    end
    return root
end
-- 这一格现在是不是床的一部分（床拆掉之后这里立刻变 false）
local function IsBedCell(col, row)
    if type(Blocks.Bed) ~= "table" or type(Blocks.Bed.IsBedCell) ~= "function" then
        return false
    end
    local ok, yes = MCF_Invoke(Blocks.Bed.IsBedCell, col, row)
    return ok and yes == true
end
-- 排错用：右键明明点在床上却没绑上时记一行（1 秒内只记一条，不刷屏）
-- 写在 log.txt，方便排查"某一半床点了没反应"这类现场问题。
local rejectAt = nil
local function RejectLog(col, row, reason)
    local frame = 0
    if type(Grid) == "table" and type(Grid.Utils) == "table" then
        frame = tonumber(Grid.Utils.frame) or 0
    end
    if rejectAt ~= nil and frame - rejectAt < 25 then return end
    rejectAt = frame
    if type(Grid) == "table" and type(Grid.Utils) == "table"
        and type(Grid.Utils.LogBoth) == "function" then
        MCF_Invoke(Grid.Utils.LogBoth, "bed spawn refused: cell=" .. tostring(col) .. ","
            .. tostring(row) .. " reason=" .. tostring(reason))
    end
end
-- 宽串判定：中文文案从语言表取出来是宽字符串，必须走 DynamicUI_ShowW。
-- 与 script/02_world_api.lua 的 BreadTextIsWide 同一套判定思路。
local function IsWide(text)
    if type(text) == "wstring" then return true end
    if type(text) ~= "string" then return false end
    local okLen, n = MCF_Invoke(string.len, text)
    if not okLen then return true end
    local len = tonumber(n) or 0
    if len < 2 or (len % 2) ~= 0 then return false end
    local scan = math.min(len, 64)
    for i = 2, scan, 2 do
        if string.byte(text, i) ~= 0 then return false end
    end
    return true
end
-- 取文案：中文宽字符词条 -> 调用方英文兜底（俄语表没有时 MCF_Language 会降级）
local function Text(key, fallback)
    if type(MCF_DuiTipText) == "function" then
        local got, wide = MCF_DuiTipText(key, fallback)
        if (type(got) == "string" or type(got) == "wstring") and wide == true then
            return got
        end
    end
    return fallback
end
-- 3 秒 HUD 提示（失败静默，绝不拦复活 / 右键）
local function Toast(key, fallback)
    local show = type(MCF_DynamicUI_Show) == "function"
    local showW = type(MCF_DynamicUI_ShowW) == "function"
    if not show and not showW then return false end
    local colour = nil
    if type(Colour) == "function" then
        local okC, value = MCF_Invoke(Colour, 150, 235, 175, 255)
        if okC then colour = value end
    end
    local seconds = ToastSeconds()
-- 英文 / 俄文环境沿用语言表里的当前语言文本（MCF_DuiToast 只在中文时取宽表）
    local shownFallback = fallback
    if type(MCF_Language) == "table" and type(MCF_Language.Get) == "function" then
        local got = MCF_Language.Get(key)
        if type(got) == "string" and got ~= "" then shownFallback = got end
    end
-- 优先走统一出口：中文宽串 -> DynamicUI_ShowW，失败回退窄串
    if type(MCF_DuiToast) == "function" then
        return MCF_DuiToast(key, TOAST_ID, shownFallback, seconds, colour) == true
    end
    local text = Text(key, shownFallback)
    if IsWide(text) and showW then
        MCF_Invoke(MCF_DynamicUI_ShowW, "HUD", TOAST_ID, text, seconds, colour)
        return true
    end
    if show then
        MCF_Invoke(MCF_DynamicUI_Show, "HUD", TOAST_ID, tostring(text), seconds, colour)
        return true
    end
    return false
end
-- 床面落点：床是 0.5 格半高方块，必须取真实床面（不能取整格顶面）
local function BedPoint(col, row)
    col, row = tonumber(col), tonumber(row)
    if col == nil or row == nil then return nil end
    if type(GridGrid) ~= "table" or type(GridGrid.WorldFromCell) ~= "function" then
        return nil
    end
    local okPos, x, yCenter = MCF_Invoke(GridGrid.WorldFromCell, col, row)
    if not okPos or x == nil then return nil end
    local up = 1
    if type(mcf_api_GetUpSign) == "function" then
        local okUp, sign = MCF_Invoke(mcf_api_GetUpSign)
        if okUp and tonumber(sign) == -1 then up = -1 end
    end
    local height = nil
    if type(Blocks.SolidHeight) == "function" then
        local okH, h = MCF_Invoke(Blocks.SolidHeight, col, row)
        if okH then height = tonumber(h) end
    end
    if height == nil or height <= 0 then height = 1 end
    local top = nil
    if type(Blocks.SolidTopY) == "function" then
        local okT, value = MCF_Invoke(Blocks.SolidTopY, row, height, up)
        if okT then top = tonumber(value) end
    end
    if top == nil and type(mcf_api_SurfaceAtWorld) == "function" then
        local okS, value = MCF_Invoke(mcf_api_SurfaceAtWorld, x, yCenter, 2)
        if okS then top = tonumber(value) end
    end
    if top == nil then return nil end
    return x, top
end
-- 需求（下界用床会爆炸）：原版规则是只有主世界能睡床，其它维度躺上去会炸。
-- 这里在"登记复活点"这一步触发爆炸 —— 因为本模组里右键床就是"使用床"，
-- 没有单独的睡觉动作，所以把爆炸挂在这个唯一入口上最不容易漏。
-- 只对非主世界生效；主世界的床照常登记复活点，不炸。
-- ★ 爆炸本身走 Grid.Explosion（全仓唯一爆炸管线），它会自己处理
--   权威端判定、方块破坏、掉落物广播和玩家伤害/击退，本函数不重复实现。
-- ★ 返回 true 表示"已经炸了" —— 调用方据此不再登记这张床的复活点，
--   否则玩家能在下界靠一张会炸的床拿到永久复活点，和原版语义相反。
local function ExplodeBedIfNotOverworld(col, row, pid)
    local dim = math.floor(tonumber(Blocks.viewDim) or 0)
    if dim == 0 then return false end
    local x, y = BedPoint(col, row)
    if x == nil or y == nil then
-- 拿不到床面坐标就别炸了：宁可不炸，也不能在地图某处凭空开一朵火花
        RejectLog(col, row, "bed explode: no bed point")
        return false
    end
    local E = (type(Grid) == "table" and type(Grid.Explosion) == "table")
        and Grid.Explosion or nil
    if E == nil or type(E.Explode) ~= "function" then return false end
-- kind 用 "tnt"：威力/半径/伤害都按 TNT 那套配置走，和原版床爆炸观感接近；
-- ownerPid 传登记人自己，权威端由 E.IsAuthorityFor 在世界侧判断。
    MCF_Invoke(E.Explode, {
        x = x,
        y = y,
        kind = "tnt",
        ownerPid = tonumber(pid),
    })
    return true
end
-- 写一条登记（每人一条，覆盖旧的 = "只保留最新一张"）
-- dim：床所在的维度；复活时只有和玩家当前维度一致才用这张床
local function Apply(pid, team, col, row, serial, dim)
    local root = Root(true)
    if root == nil then return false end
    local c, r = math.floor(tonumber(col) or 0), math.floor(tonumber(row) or 0)
    root[KeyOf(pid)] = {
        col = c,
        row = r,
        team = math.floor(tonumber(team) or 0),
        serial = math.floor(tonumber(serial) or 0),
        dim = math.floor(tonumber(dim) or 0),
    }
    return true
end
-- 取一条有效登记；床没了 / 跨局残留在读的时候就清掉（自愈）
local function EntryOf(pid)
    local root = Root(false)
    if root == nil then return nil end
    local key = KeyOf(pid)
    local entry = root[key]
    if type(entry) ~= "table" then return nil end
    local col, row = tonumber(entry.col), tonumber(entry.row)
    local serial = WorldSerial()
    local saved = tonumber(entry.serial) or 0
    local stale = (serial > 0 and saved > 0 and saved ~= serial)
    if col == nil or row == nil or stale then
        root[key] = nil
        return nil
    end
-- 床必须还在它登记的那个维度里，且玩家当前也得在那一维：跨维度复活会把玩家传送走
    local dim = math.floor(tonumber(entry.dim) or 0)
    if dim ~= (Blocks.viewDim or 0) then
        return nil
    end
    local isBed = Blocks.WithViewDim(dim, function() return IsBedCell(col, row) end)
    if not isBed then
        root[key] = nil
        return nil
    end
    entry.col, entry.row = math.floor(col), math.floor(row)
    return entry
end
-- 对外接口
-- 复活落点：actor 绑定的床还在就返回床面坐标，否则返回 nil（调用方回退统一点）
function BS.PointFor(actor)
    if not Enabled() then return nil end
    if type(actor) ~= "table" then return nil end
    local pid = tonumber(actor.playerId) or tonumber(actor.id)
    if pid == nil then return nil end
    local entry = EntryOf(pid)
    if entry == nil then return nil end
    local x, y = BedPoint(entry.col, entry.row)
    if x == nil or y == nil then
        -- 床格还在但不是床了（半格数据异常）：清掉，交给统一出生点
        local root = Root(false)
        if root ~= nil then root[KeyOf(pid)] = nil end
        return nil
    end
    return x, y
end
-- 起床战争里点到床时的解释提示（限频，避免按住右键刷屏）
local disabledAt = nil
function BS.ToastDisabled()
    local frame = 0
    if type(Grid) == "table" and type(Grid.Utils) == "table" then
        frame = tonumber(Grid.Utils.frame) or 0
    end
    if disabledAt ~= nil and frame - disabledAt < 50 then return false end
    disabledAt = frame
    return Toast("bed_spawn_disabled", "Beds do not save respawn points in Bed Wars")
end
-- 右键入口：床格 + 交互距离校验通过才登记；返回 ok, consumed
-- consumed = true 时 input.lua 吞掉这次右键（不再去放置 / 用物品）
function BS.RegisterAtMouse()
    if not Enabled() then
        -- 起床战争：点在床上给一次解释（限频），但**不吞右键** ——
        -- 床格上还可能有用物品 / 放置失败等正常响应，不该因为这条规则断掉。
        if BedwarsNoBedSpawn() and type(GridGrid) == "table"
            and type(GridGrid.MouseCell) == "function" then
            local okCell, col, row = MCF_Invoke(GridGrid.MouseCell)
            if okCell and col ~= nil and row ~= nil and IsBedCell(col, row) then
                MCF_Invoke(BS.ToastDisabled)
            end
        end
        return false
    end
    if type(GridGrid) ~= "table" or type(GridGrid.MouseCell) ~= "function" then
        return false
    end
    local okCell, col, row = MCF_Invoke(GridGrid.MouseCell)
    if not okCell then return false end
    local c, r = tonumber(col), tonumber(row)
    if c == nil or r == nil then return false end
    col, row = math.floor(c), math.floor(r)
    if not GridGrid.InRange(col, row) then return false end
    if not IsBedCell(col, row) then return false end
    -- 必须够得着：和开工作台 / 熔炉同一条交互距离规则
    if type(Blocks.Mining) ~= "table"
        or type(Blocks.Mining.CanInteract) ~= "function" then
        return false
    end
    local okNear, near = MCF_Invoke(Blocks.Mining.CanInteract, col, row)
    if not okNear or near ~= true then
        RejectLog(col, row, "too far or blocked")
        return false
    end
    local pid = LocalPid()
    if pid == nil then
        RejectLog(col, row, "no local player id")
        return false
    end
    -- 按下沿 / 按住都算：按住右键从床头拖到床尾也要能改绑到床尾那半
    -- （引擎按住会连发 down，rightPress 只在第一下为真）
    local press = Grid.Input ~= nil and Grid.Input.rightPress == true
    local stored = EntryOf(pid)
    local same = stored ~= nil and math.floor(tonumber(stored.col) or -1) == col
        and math.floor(tonumber(stored.row) or -1) == row
    if same and press ~= true then
        -- 已经是这张床：按住连发不重复写 data，也不吞右键，交给放置 / 用物品
        return false
    end
    local team = 0
    if type(GetLocalTeamId) == "function" then
        local okTeam, value = MCF_Invoke(GetLocalTeamId)
        if okTeam and tonumber(value) ~= nil then team = math.floor(tonumber(value)) end
    end
    local serial = WorldSerial()
    if not same then
-- 需求（下界用床会爆炸）：非主世界维度里"使用床"先炸，炸了就到此为止 ——
-- 不再登记复活点（否则玩家能靠一张会炸的床在下界拿到永久复活点）。
        if ExplodeBedIfNotOverworld(col, row, pid) then
            Toast("bed_exploded", "Beds explode here!")
            if type(Grid.Utils) == "table" and type(Grid.Utils.LogBoth) == "function" then
                MCF_Invoke(Grid.Utils.LogBoth, "bed exploded: pid=" .. tostring(pid)
                    .. " at " .. tostring(col) .. "," .. tostring(row)
                    .. " dim=" .. tostring(Blocks.viewDim or 0))
            end
            return true, false
        end
        -- 本地先落一次（幂等）：单机 / 事件还没回环时也能立刻生效
        Apply(pid, team, col, row, serial, Blocks.viewDim or 0)
        -- 再广播：所有端（含本机）在同一共同帧写同一份 data
        local payload = string.format("%d|%d|%d|%d|%d|%d", pid, team,
            Blocks.viewDim or 0, col, row, serial)
        if type(Grid) == "table" and type(Grid.Api) == "table"
            and type(Grid.Api.SendEventLater) == "function" then
            MCF_Invoke(Grid.Api.SendEventLater, "MCF_BedSpawn", payload, MCF_Target("_mcf"))
        elseif type(SendScriptEvent) == "function" then
            MCF_Invoke(SendScriptEvent, "MCF_BedSpawn", string.format("%q", payload),
                MCF_Target("_mcf"), true)
        end
    end
    Toast("bed_spawn_bound", "Respawn point bound")
    if type(Grid.Utils) == "table" and type(Grid.Utils.LogBoth) == "function" then
        MCF_Invoke(Grid.Utils.LogBoth, "bed spawn bound: pid=" .. tostring(pid)
            .. " at " .. tostring(col) .. "," .. tostring(row)
            .. (same and " (refresh)" or ""))
    end
    return true, true
end
-- 跨端事件入口（根 script.lua 的 MCF_BedSpawn 转发进来）
-- params = "pid|team|col|row|serial"
function BS.OnEvent(params)
    if not Enabled() then return false end
    if type(params) ~= "string" then return false end
-- 新格式 "pid|team|dim|col|row|serial"
    local pidS, teamS, dimS, colS, rowS, serialS =
        params:match("^(%d+)|(%d+)|(%d+)|(%-?%d+)|(%-?%d+)|(%d+)$")
    if pidS == nil then
-- 旧格式 "pid|team|col|row|serial"：没有维度，按主世界处理
        pidS, teamS, colS, rowS, serialS =
            params:match("^(%d+)|(%d+)|(%-?%d+)|(%-?%d+)|(%d+)$")
        dimS = "0"
    end
    local pid, team = tonumber(pidS), tonumber(teamS)
    local col, row, serial = tonumber(colS), tonumber(rowS), tonumber(serialS)
    local dim = math.floor(tonumber(dimS) or 0)
    if pid == nil or pid <= 0 or team == nil
        or col == nil or row == nil or serial == nil then
        return false
    end
    -- 跨局旧包直接丢弃
    local now = WorldSerial()
    if now > 0 and serial ~= now then return false end
    if type(GridGrid) ~= "table" or not GridGrid.InRange(col, row) then return false end
-- 床的校验必须在该床所在的维度里做：别的维度的方块表里这一格不是床
    local isBed = Blocks.WithViewDim(dim, function() return IsBedCell(col, row) end)
    if not isBed then return false end
    return Apply(pid, team, col, row, serial, dim)
end
-- 床被移除：清掉所有登记在这两格上的复活点；返回清掉的条数
-- silent = true（地形清理 / 重放）时不给本机玩家弹"失效"提示
function BS.Invalidate(col, row, silent)
    local c, r = tonumber(col), tonumber(row)
    if c == nil or r == nil then return 0 end
    c, r = math.floor(c), math.floor(r)
    local root = Root(false)
    if root == nil then return 0 end
    local myPid = LocalPid()
    local removed = 0
    for key, entry in pairs(root) do
        if type(entry) == "table"
            and math.floor(tonumber(entry.col) or -1) == c
            and math.floor(tonumber(entry.row) or -1) == r then
            root[key] = nil
            removed = removed + 1
            if silent ~= true and myPid ~= nil and tonumber(key) == myPid then
                Toast("bed_spawn_lost", "Temporary respawn point lost")
            end
        end
    end
    if removed > 0 and type(Grid.Utils) == "table"
        and type(Grid.Utils.LogBoth) == "function" then
        MCF_Invoke(Grid.Utils.LogBoth, "bed spawn invalidated: cell="
            .. tostring(c) .. "," .. tostring(r) .. " removed=" .. tostring(removed))
    end
    return removed
end
-- 新一局：登记表整份作废（重进 / 中途加入不清，靠 data 还原）
function BS.Reset()
    if type(data) == "table" then data.mcfBedSpawns = nil end
    return true
end
