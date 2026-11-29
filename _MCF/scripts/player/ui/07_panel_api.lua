-- 背包面板公开接口，与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.inventory_ui -- 本机模块上下文
function __MCF_SCOPE.UI.Show(actor, show)
    if __MCF_SCOPE.UI.closing then return false end
-- 切换时以“控件真的还在”为准，避免 visible 缓存和引擎控件不同步。
    if show == nil then show = not (__MCF_SCOPE.UI.visible and __MCF_SCOPE.Exists()) end
    local hotbar = nil
    if MCFPlayers ~= nil and MCFPlayers.UI ~= nil
        and type(MCFPlayers.UI.Hotbar) == "table" then
        hotbar = MCFPlayers.UI.Hotbar
    end
    if not show then
        __MCF_SCOPE.UI.Close()
-- 关闭背包：快捷栏的重建由显示帧的 Hotbar.OnFrame 负责，
-- 这里只确保旧控件被删干净。
        return true
    end
    if not __MCF_SCOPE.ActorAlive(actor) then
        __MCF_SCOPE.UI.Close()
        return false
    end
    if __MCF_SCOPE.UI.visible and __MCF_SCOPE.Exists() then
-- 面板本来是 A 的，现在要显示 B：A 鼠标上拿着的物品先放回 A。
        if __MCF_SCOPE.UI.cursor ~= nil and __MCF_SCOPE.UI.playerKey ~= nil
            and __MCF_SCOPE.ActorKey(actor) ~= __MCF_SCOPE.UI.playerKey then
            __MCF_SCOPE.RunScreen(function()
                __MCF_SCOPE.UI.ReturnCursor()
                __MCF_SCOPE.UI.ClearCursorControls()
            end)
        end
        __MCF_SCOPE.UI.actorId = actor.id
        __MCF_SCOPE.UI.playerKey = __MCF_SCOPE.ActorKey(actor)
        __MCF_SCOPE.UI.SyncCraftCells(actor)
        __MCF_SCOPE.UI.ApplyInventory(actor)
        return true
    end
    if not __MCF_SCOPE.UI.Build(actor) then
        if type(Log) == "function" then
            MCF_Invoke(Log, "[MCF.Players] inventory: Build returned false")
        end
        __MCF_SCOPE.UI.Close()
        return false
    end
    if __MCF_SCOPE.UI.__buildDiag ~= true then
        __MCF_SCOPE.UI.__buildDiag = true
        if type(Log) == "function" then
            MCF_Invoke(Log, "[MCF.Players] inventory: built ok visible="
                .. tostring(__MCF_SCOPE.UI.visible)
                .. " exists=" .. tostring(__MCF_SCOPE.Exists()))
        end
    end
-- 打开背包：销毁快捷栏（UI.Close 里已经会做，这里保证顺序正确）。
    if type(hotbar) == "table" and type(hotbar.Destroy) == "function" then
        MCF_Invoke(hotbar.Destroy)
    end
-- 背包开着的时候关掉玩家镜头控制（滚轮缩放 / 拖动平移）
    if MCFPlayers ~= nil and type(MCFPlayers.UIState) == "table"
        and type(MCFPlayers.UIState.Acquire) == "function" then
        MCF_Invoke(MCFPlayers.UIState.Acquire, "inventory")
    end
    __MCF_SCOPE.UI.actorId = actor.id
    __MCF_SCOPE.UI.playerKey = __MCF_SCOPE.ActorKey(actor)
    __MCF_SCOPE.UI.SyncCraftCells(actor)
    __MCF_SCOPE.UI.ApplyInventory(actor)
    return true
end
function __MCF_SCOPE.UI.Toggle(actor)
    if __MCF_SCOPE.UI.visible and __MCF_SCOPE.Exists() then
        __MCF_SCOPE.UI.Close()
        return true
    end
    return __MCF_SCOPE.UI.Show(actor, true)
end
-- 数据变化 / 每帧安全检查。人物死了 / 被删了 / 控件被引擎清了都走这里。
function __MCF_SCOPE.UI.Refresh(actor)
    if __MCF_SCOPE.UI.closing or not __MCF_SCOPE.UI.visible then return false end
    if actor == nil and type(MCFActors) == "table"
        and type(MCFActors.GetControlled) == "function" then
        actor = MCFActors.GetControlled()
    end
-- 面板显示的是 A，就不要拿 B（哪怕 B 已经死了）的数据去刷新/关闭它。
    if actor ~= nil and __MCF_SCOPE.UI.actorId ~= nil and not __MCF_SCOPE.UI.IsShowing(actor) then
        return false
    end
    if not __MCF_SCOPE.ActorAlive(actor) then
        __MCF_SCOPE.UI.Close()
        return false
    end
    if __MCF_SCOPE.UI.actorId == nil then
        __MCF_SCOPE.UI.actorId = actor.id
        __MCF_SCOPE.UI.playerKey = __MCF_SCOPE.ActorKey(actor)
    elseif __MCF_SCOPE.UI.actorId ~= actor.id then
-- 同一个玩家换了新的人物对象（重生成 / 复活），面板继续用新 id。
        __MCF_SCOPE.UI.actorId = actor.id
        __MCF_SCOPE.UI.playerKey = __MCF_SCOPE.ActorKey(actor)
    end
-- 锚点校正：UI.Build 时屏幕探针刚到、还没量到尺寸，只能先按原位（x=300）摆好
-- 保证玩家看得见背包。这里等探针就绪后算一次真实位置，坐标真变了才重建控件树
-- （换分辨率 / 改 JEI 列数时也走这条路，平时零重建）。
    local settings = __MCF_SCOPE.UI.settings
    if settings ~= nil and settings.anchorJEI == true then
        local probeW = __MCF_SCOPE.ScreenSize()
        if type(probeW) == "number" and probeW > 320 then
            local need = false
            if settings.anchorPending == true then
                need = true
            elseif settings.anchorScreenW ~= nil
                and math.abs(probeW - settings.anchorScreenW) > 1 then
                need = true
            end
            if need then
                local before = tonumber(settings.x)
                settings.anchorX = nil
                settings.anchorPending = nil
                local moved = __MCF_SCOPE.AnchorToJEI()
                if __MCF_SCOPE.UI.built and tonumber(moved) ~= before then
                    __MCF_SCOPE.UI.Close()
                    __MCF_SCOPE.UI.Show(actor, true)
                    return true
                end
            end
        end
    end
    if not __MCF_SCOPE.UI.built or not __MCF_SCOPE.Exists() then
        if not __MCF_SCOPE.UI.Build(actor) then
            __MCF_SCOPE.UI.Close()
            return false
        end
    end
    return __MCF_SCOPE.UI.ApplyInventory(actor)
end
