-- modules/players/api.lua
-- （从 modules/players/script.lua 拆出；内容原样搬移，只是分文件存放）
-- actors_* 对外接口（供其它模组 MCF_CallScript 调用）：
-- 生成 / 删除 / 姿态 / 操控 / 背包 / 护具 / 皮肤面板 / 自动拾取 …
local I = MCFPlayers.Internal
local Actors, State, Anim, Control = I.Actors, I.State, I.Anim, I.Control
-- 对外接口
-- 版本信息
function actors_version()
    return Actors.version
end
-- 已注册的动作名列表：{ "crouch", "crouch_walk", "idle", "jump", "run", "swim", "walk" }
function actors_action_list()
    return Anim.Names()
end
-- 当前人物数量
function actors_count()
    return Actors.Count()
end
-- 人物列表（快照）：{ { id, x, y, state, anim, facing }, ... }
function actors_list()
    return Actors.List()
end
-- 在指定世界坐标生成一个人物；不传坐标就用鼠标位置
-- 返回新人物 id（失败返回 false）
function actors_spawn(x, y)
    local actor
    if x == nil or y == nil then
        actor = Actors.TrySpawnAtMouse()
    else
        actor = Actors.Spawn(tonumber(x) or 0, tonumber(y) or 0, {})
    end
    if actor == nil then return false end
    return actor.id
end
-- 在鼠标所在格生成一个人物
function actors_spawn_at_mouse()
    local actor = Actors.TrySpawnAtMouse()
    if actor == nil then return false end
    return actor.id
end
-- 删除一个人物
function actors_remove(id)
    return Actors.Remove(tonumber(id) or -1)
end
-- 清空全部人物
function actors_clear()
    return Actors.RemoveAll()
end
-- 查询一个人物的状态：{ id, x, y, state, anim, facing, grounded, inWater, crouching }
-- 找不到返回 false
function actors_get(id)
    local a = Actors.Get(tonumber(id) or -1)
    if a == nil then return false end
    return {
        id = a.id,
        x = a.x,
        y = a.y,
        state = a.state,
        anim = a.animName,
        facing = a.facing,
        grounded = a.grounded,
        inWater = a.inWater,
        crouching = a.crouching == true,
        dead = a.dead,
        alive = Actors.IsAlive(a),
    }
end
-- 移动一个人物到世界坐标
function actors_set_position(id, x, y)
    local a = Actors.Get(tonumber(id) or -1)
    if a == nil then return false end
    a:SetPosition(x, y)
    return true
end
-- 写入水平速度（决定走/跑/待机）与朝向
function actors_set_velocity(id, vx, vy)
    local a = Actors.Get(tonumber(id) or -1)
    if a == nil then return false end
    a:SetVelocity(vx, vy)
-- 外部显式驱动：WASD 物理让位，直到玩家重新按键
    a.externalDriven = true
    return true
end
-- 设置朝向：1 = 右，-1 = 左
function actors_set_facing(id, dir)
    local a = Actors.Get(tonumber(id) or -1)
    if a == nil then return false end
    a:SetFacing(dir)
    return true
end
-- 设置是否站在地上（false -> 播放跳跃姿态）
function actors_set_grounded(id, on)
    local a = Actors.Get(tonumber(id) or -1)
    if a == nil then return false end
    a:SetGrounded(on)
    a.externalDriven = true
    return true
end
-- 设置是否在水里（true -> 游泳）
function actors_set_in_water(id, on)
    local a = Actors.Get(tonumber(id) or -1)
    if a == nil then return false end
    a:SetInWater(on)
    a.externalDriven = true
    return true
end
-- 设置是否下蹲
function actors_set_crouching(id, on)
    local a = Actors.Get(tonumber(id) or -1)
    if a == nil then return false end
    a:SetCrouching(on)
    a.externalDriven = true
    return true
end
-- 强制播放一个动作（绕开状态机）
-- 动作名见 actors_action_list()，restart = true 时从头播
function actors_play(id, name, restart)
    local a = Actors.Get(tonumber(id) or -1)
    if a == nil then return false end
    return a:PlayAction(tostring(name or "idle"), restart == true)
end
-- 查询一个人物当前的动作名
function actors_get_action(id)
    local a = Actors.Get(tonumber(id) or -1)
    if a == nil then return false end
    return a.animName
end
-- 鼠标所在格（转问框架；框架不在返回 false）
function actors_mouse_cell()
    local cell = Actors.MouseCell()
    if type(cell) ~= "table" then return false end
    return { col = cell.col, row = cell.row }
end
-- 鼠标所在格的世界坐标中心
function actors_mouse_world()
    local x, y, col, row = Actors.MouseWorld()
    if x == nil then return false end
    return { x = x, y = y, col = col, row = row }
end
-- 换局/退出时清理
function actors_reset()
    Actors.RemoveAll()
    State.ctrlDown = false
    State.shiftDown = false
    State.nowSec = 0
    State.bloodmoonBuffs = { melee_dmg = 0, move_speed = 0, armor = 0, toughness = 0, regen_hp = 0, damage_resist = 0, blast_resist = 0, kb_resist = 0, arrow_dmg = 0 }
    State.bloodmoonHold = false
    Control.Clear()
    return true
end
-- 操控接口（WASD）
-- 指定要操控哪个人物；不传 = 操控最新生成的那个
function actors_control(id)
    local actor
    if id == nil then
        actor = State.actors[#State.actors]
    else
        actor = Actors.Get(tonumber(id) or -1)
    end
    if actor == nil then return false end
    Actors.SetupControl()
    Actors.SetControlled(actor)
-- 死亡 / 已删除的人物会被 SetControlled 拒绝，这里不能返回一个假成功。
    if State.controlled ~= actor then return false end
    return actor.id
end
-- 当前被操控的人物**稳定玩家 id**（playerId）；没人返回 false
function actors_controlled()
    local actor = State.controlled
    if actor == nil then return false end
    return actor.playerId or actor.id
end
-- 解除操控（人物还在，只是不再响应 WASD）
function actors_release_control()
    State.controlled = nil
    Control.Clear()
    Actors.ReleaseCamera()
    if MCFPlayers ~= nil and MCFPlayers.UI ~= nil then
        MCF_Invoke(MCFPlayers.UI.Close)
    end
    return true
end
-- 模拟按键（给外部脚本 / 调试用）
-- key 用引擎的键名："a" / "d" / "w" / "s" / "left shift"
function actors_set_key(key, down)
    Control.SetKey(key, down)
    return true
end
-- 清掉所有按下的键（防止卡键）
function actors_clear_keys()
    Control.Clear()
    return true
end
-- 副手槽只读快照：{ item=string, count=int, frame=int }
-- 空槽返回 item="" count=0 frame=0；查不到返回 false
function actors_offhand(id)
    local pid = id
    if pid == nil then
        local actor = State.controlled
        if actor == nil then return false end
        pid = actor.playerId or actor.id
    end
    if MCFPlayers == nil or type(MCFPlayers.Offhand) ~= "function" then return false end
    local ok, info = MCF_Invoke(MCFPlayers.Offhand, pid)
    if not ok or type(info) ~= "table" then return false end
    return info
end
-- 副手槽变更帧：空槽 / 查不到返回 0
function actors_offhand_frame(id)
    local pid = id
    if pid == nil then
        local actor = State.controlled
        if actor == nil then return 0 end
        pid = actor.playerId or actor.id
    end
    if MCFPlayers == nil or type(MCFPlayers.OffhandChangedFrame) ~= "function" then return 0 end
    local ok, frame = MCF_Invoke(MCFPlayers.OffhandChangedFrame, pid)
    if not ok then return 0 end
    return math.floor(tonumber(frame) or 0)
end
-- 被操控人物的运动状态：{ vy, grounded, crouching, jumpsLeft }
function actors_move_state(id)
    local actor
    if id == nil then
        actor = State.controlled
    else
        actor = Actors.Get(tonumber(id) or -1)
    end
    if actor == nil then return false end
    local ms = Control.EnsureState(actor)
    return {
        vy = ms.vy,
        grounded = ms.grounded,
        crouching = ms.crouching,
        jumpsLeft = ms.jumpsLeft,
    }
end
-- 皮肤 / 面板接口
-- 已注册皮肤列表：{ { id = "steve", name = "Steve" }, ... }
function actors_skin_list()
    return Actors.SkinList()
end
-- 当前皮肤 id（被操控人物优先，否则默认皮肤）
function actors_current_skin()
    return Actors.CurrentSkin()
end
-- 某人物的皮肤 id；不传 id = 当前被操控人物
function actors_get_skin(id)
    local actor
    if id == nil then
        actor = State.controlled
    else
        actor = Actors.Get(tonumber(id) or -1)
    end
    if actor == nil then return false end
    return actor.skinId or false
end
-- 切换皮肤：
-- actors_set_skin("steve") -> 切当前被操控人物（没有则只改默认）
-- actors_set_skin(3, "steve") -> 切 id=3 的人物
function actors_set_skin(a, b)
    if b == nil then
        return Actors.SetSkin(a)
    end
    local actor = Actors.Get(tonumber(a) or -1)
    if actor == nil then return false end
    return Actors.SetSkin(b, actor)
end
-- 打开 / 关闭皮肤面板；不传参数 = 切换
function actors_skin_panel(show)
    return Actors.SkinPanel(show)
end
function actors_toggle_skin_panel()
    return Actors.ToggleSkinPanel()
end
-- 面板当前是否可见
function actors_skin_panel_visible()
    return State.skinPanel.visible == true
end
-- 注册外部皮肤包（跨模组注册入口，第三方"皮肤包"模组在开局后 CallScript 调用）：
-- CallScript(_MCF/script.lua, TEAM_ANY, "actors_skin_pack_register", { pack }, { code = "unavailable" })
-- pack = { packPath = "mods/<皮肤包目录>", packName = "...", skins = { {id,name,preview,effect,mirrorEffect,
--          hurtEffect,hurtMirrorEffect}, ... } } —— 全部纯数据（CallScript 不能传函数/共享表）。
-- 皮肤包自带 effects/ 与贴图，特效文件名相对其 effects/ 目录；骨架复用本模组 steve 的 parts。
-- 返回 { code = "ok", registered = n, failed = {...} }；未就绪 / 参数错返回对应 code（包侧据此重试）。
-- 启动期日志只写 log.txt（与 skin/models/init.lua 的 Diag 同款：
-- Write 返回 false（引擎文件出口缺失）时也要回落到下一级出口）
local function SkinPackDiag(text)
    local line = "[MCF.Actors] " .. tostring(text)
    if type(MCFLog) == "table" and type(MCFLog.Write) == "function" then
        local okWrite, wrote = MCF_Invoke(MCFLog.Write, "", line, true)
        if okWrite and wrote ~= false then return end
    end
    if type(LogToFile) == "function" then
        MCF_Invoke(LogToFile, line)
        return
    end
    if type(Log) == "function" then MCF_Invoke(Log, line) end
end
-- 内置模型 id 不允许被皮肤包覆盖（默认皮肤 / 村民被顶掉会让玩法直接崩）
local function IsReservedSkinId(id)
    if type(id) ~= "string" then return false end
    if id == "steve" then return true end
    -- 村民皮肤全部是 villager / villager_<样式>_<职业> 现拼出来的，
    -- 皮肤包占用同名前缀会直接顶掉 NPC 外观
    return id == "villager" or id:sub(1, 10) == "villager_"
end
function actors_skin_pack_register(pack)
    local SkinAPI = (type(MCFActors) == "table") and MCFActors.SkinAPI or nil
    local Settings = (type(MCFActors) == "table") and MCFActors.Settings or nil
    if type(SkinAPI) ~= "table" or type(SkinAPI.RegisterIds) ~= "function"
        or type(Settings) ~= "table" or type(Settings.Models) ~= "table" then
        return { code = "not_ready" } -- 本模组装配未完成，包侧稍后重试
    end
    if type(pack) ~= "table" or type(pack.packPath) ~= "string" or pack.packPath == ""
        or type(pack.skins) ~= "table" or #pack.skins == 0 then
        return { code = "bad_pack" }
    end
    local steve = Settings.Models.steve
    if type(steve) ~= "table" or type(steve.parts) ~= "table" then
        return { code = "no_steve" }
    end
-- packPath 去尾分隔符（与 skin/models/init.lua 的 ResolvePath 对齐）
    local packPath = tostring(pack.packPath):gsub("[/\\]+$", "")
    local Models = Settings.Models
    local ids = {}
    for i = 1, #pack.skins do
        local skin = pack.skins[i]
        if type(skin) == "table" and type(skin.id) == "string" and skin.id ~= ""
            and type(skin.effect) == "table" then
            local id = skin.id
            if IsReservedSkinId(id) then
                SkinPackDiag("skin pack: reserved id rejected: " .. id)
            elseif Settings.Models[id] ~= nil then
-- 皮肤已并入主包（config/skins.lua + characters.lua）：外部包不得顶掉内置皮肤，
-- 否则面板贴图路径被索引到外部包根，外部包缺资源（如旧工坊皮肤包 ui/skin64 为空）就整版报错
                SkinPackDiag("skin pack: built-in id rejected: " .. id)
            else
                Models[id] = {
                    id = id,
                    name = skin.name or id,
                    path = packPath, -- 皮肤包根：BuildModel 用它拼出特效绝对路径
                    effectsDir = "effects",
                    effect = skin.effect,
                    mirrorEffect = skin.mirrorEffect,
                    hurtEffect = skin.hurtEffect,
                    hurtMirrorEffect = skin.hurtMirrorEffect,
                    height = tonumber(skin.height) or 1.9,
                    canvasPx = tonumber(skin.canvasPx) or 128,
                    preview = skin.preview,
                    parts = steve.parts, -- 骨架共享引用（BuildModel 逐部件复制，不会污染 steve）
                    order = steve.order,
                    drawOrder = steve.drawOrder,
                    partNames = steve.partNames,
                }
                ids[#ids + 1] = id
-- ModelOrder 去重追加：首次注册排到面板末尾，重复注册不再插
                local seen = false
                local order = Settings.ModelOrder
                if type(order) == "table" then
                    for j = 1, #order do
                        if order[j] == id then seen = true end
                    end
                else
                    Settings.ModelOrder = {}
                end
                if not seen then table.insert(Settings.ModelOrder, id) end
            end
        end
    end
    if #ids == 0 then
        return { code = "no_valid_skins" }
    end
    local okCount, failed = SkinAPI.RegisterIds(ids)
-- 面板正开着就让下一显示帧整版重建（SkinPanelFrameTick 统一兑现，重建后保持可见态；
-- 直接在这里建控件既会落在非显示帧上下文，也会把已隐藏的面板凭空复活成"幽灵面板"）。
-- 面板关着则什么都不用做：打开面板时 SkinPanelBuild 本来就全量重建，新皮肤自动出现。
    if okCount > 0 and State ~= nil and type(State.skinPanel) == "table" then
        local sp = State.skinPanel
        if sp.visible == true or sp.pendingShow == true then
            sp.pendingRebuild = true
        end
    end
    SkinPackDiag(string.format("skin pack registered: pack=%s ok=%d failed=%d",
        tostring(pack.packName or packPath), okCount, #failed))
    return { code = "ok", registered = okCount, failed = failed }
end
