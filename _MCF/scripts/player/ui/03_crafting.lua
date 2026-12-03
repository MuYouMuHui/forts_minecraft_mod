-- crafting：与同组脚本共用显式局部依赖。
local __MCF_SCOPE = MCFModules.inventory_ui -- 本机模块上下文
-- 合成开关：起床战争禁用合成（需求），判据只有 Grid.BedWars.CraftBlocked 一处。
-- 返回 true = 本局禁止合成。
local function CraftBlocked()
    if type(Grid) == "table" and type(Grid.BedWars) == "table"
        and type(Grid.BedWars.CraftBlocked) == "function" then
        local ok, blocked = MCF_Invoke(Grid.BedWars.CraftBlocked)
        return ok and blocked == true
    end
    return false
end
__MCF_SCOPE.CraftBlocked = CraftBlocked
-- 被拒时给一次 HUD 提示（同一秒内不重复刷屏）
local lastDeniedAt = nil
function __MCF_SCOPE.CraftDeniedToast(nowSec)
    local now = tonumber(nowSec) or 0
    if lastDeniedAt ~= nil and math.abs(now - lastDeniedAt) < 1.0 then return false end
    lastDeniedAt = now
    if type(Grid) == "table" and type(Grid.BedWars) == "table"
        and type(Grid.BedWars.Toast) == "function" then
        MCF_Invoke(Grid.BedWars.Toast, "mcf_bw_craft_off",
            "Crafting is disabled in Bed Wars")
        return true
    end
    return false
end
function __MCF_SCOPE.UI.Build(actor)
    return __MCF_SCOPE.RunScreen(function()
        if __MCF_SCOPE.Exists() then __MCF_SCOPE.UI.Close() end
        if type(AddSpriteControl) ~= "function" then
            if type(Log) == "function" then
                MCF_Invoke(Log, "[MCF.Players] inventory: AddSpriteControl missing")
            end
            return false
        end
        if type(AddTextControl) ~= "function" then
            if type(Log) == "function" then
                MCF_Invoke(Log, "[MCF.Players] inventory: AddTextControl missing")
            end
            return false
        end
-- 打开背包 = 销毁快捷栏。
    local s = __MCF_SCOPE.UI.settings
    local ux, uy = __MCF_SCOPE.UX(), __MCF_SCOPE.UY()
-- 右下角 1x1 透明探针：用来拿实际屏幕尺寸，提示框贴边翻转不写死分辨率。
-- 必须在建面板之前建：背包要按「屏幕宽 - JEI 宽」算位置，得先拿到真实屏幕尺寸。
    __MCF_SCOPE.DeleteOne("", __MCF_SCOPE.SCREEN_PROBE)
    local probeOk = MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.SCREEN_PROBE, "MCFP_EMPTY",
        ANCHOR_BOTTOM_RIGHT, { x = 1, y = 1, z = 0 }, { x = 0, y = 0, z = 0 }, false)
    if not probeOk then
        MCF_Invoke(AddSpriteControl, "", __MCF_SCOPE.SCREEN_PROBE, "",
            ANCHOR_BOTTOM_RIGHT, { x = 1, y = 1, z = 0 }, { x = 0, y = 0, z = 0 }, false)
    end
-- 背包整体贴向 JEI：JEI 面板钉在屏幕右侧，背包右缘和它保持固定间隙（先算位置再建面板）
    __MCF_SCOPE.AnchorToJEI()
    if not __MCF_SCOPE.AddBackground() then
        if type(Log) == "function" then
            MCF_Invoke(Log, "[MCF.Players] inventory: background control failed")
        end
        return false
    end
-- 副手槽关闭：背景贴图自带的小格用面板底色盖住
    if s.offhandSlots == false then
        local fi = 1  -- 贴图小格的 1px 外框
        local sx, sy = __MCF_SCOPE.OffhandSlotOrigin()
        local okCover = MCF_Invoke(AddSpriteControl, __MCF_SCOPE.ROOT, "MCFP_OFFHAND_COVER",
            "MCFP_TIP_SOLID", ANCHOR_TOP_LEFT,
            { x = s.stepX * ux, y = s.stepY * uy, z = 0 },
            { x = (sx - fi) * ux, y = (sy - fi) * uy, z = 1 }, false)
        if okCover then
            MCF_Invoke(SetControlColour, __MCF_SCOPE.ROOT, "MCFP_OFFHAND_COVER",
                __MCF_SCOPE.ToColour(198, 198, 198, 255))
        end
    end
-- 标题（锚点 + 偏移统一换算；默认 top_center + y=4 = 水平居中、距顶 4 像素）
    if s.title ~= "" then
        local titleText = s.title
        if s.titleCustom ~= true and type(MCFPlayers.LangPick) == "function" then
            titleText = MCFPlayers.LangPick("背包", "Inventory")
        end
        local titleX, titleY = __MCF_SCOPE.AnchorPos(s.titleAnchor, s.width, s.height,
            s.titleOffsetX * ux, s.titleOffsetY * uy)
        local titleOk = MCF_Invoke(AddTextControl, __MCF_SCOPE.ROOT, __MCF_SCOPE.TITLE, titleText, s.titleAnchor,
            { x = titleX, y = titleY, z = s.countZ }, false, s.titleStyle)
        if not titleOk and s.titleStyle ~= "Heading" then
            MCF_Invoke(AddTextControl, __MCF_SCOPE.ROOT, __MCF_SCOPE.TITLE, titleText, s.titleAnchor,
                { x = titleX, y = titleY, z = s.countZ }, false, "Heading")
        end
    end
-- 槽位：图标 + 数量文字。
-- 数量文字挂在对应图标下面：SetControlText 只会重排这一个图标的子节点，
-- 不会把整块面板的 70 多个控件一起重新布局。
    local iconW = s.iconSize * ux
    local iconH = s.iconSize * uy
    local countX, countY = __MCF_SCOPE.AnchorPos(s.countAnchor, iconW, iconH,
        s.countOffsetX * ux, s.countOffsetY * uy)
    for i = 1, s.slotCount do
        local sx, sy = __MCF_SCOPE.SlotOrigin(i)
        local iconX = (sx + s.iconOffsetX) * ux
        local iconY = (sy + s.iconOffsetY) * uy
        local iconName = __MCF_SCOPE.ITEM_PREFIX .. i
        local ok = MCF_Invoke(AddSpriteControl, __MCF_SCOPE.ROOT, iconName, s.emptyItemSprite,
            ANCHOR_TOP_LEFT, { x = iconW, y = iconH, z = 0 },
            { x = iconX, y = iconY, z = s.iconZ }, false)
        if not ok then
-- 空槽贴图没注册时用空精灵名，至少把图标控件建出来，后面还能换成物品图。
            ok = MCF_Invoke(AddSpriteControl, __MCF_SCOPE.ROOT, iconName, "",
                ANCHOR_TOP_LEFT, { x = iconW, y = iconH, z = 0 },
                { x = iconX, y = iconY, z = s.iconZ }, false)
            if not ok and type(ControlExists) == "function" then
                ok = ControlExists(__MCF_SCOPE.ROOT, iconName)
            end
        end
        if ok then
            local textOk = MCF_Invoke(AddTextControl, iconName, __MCF_SCOPE.COUNT_PREFIX .. i, "",
                s.countAnchor, { x = countX, y = countY, z = s.countZ },
                false, s.countStyle)
            if not textOk and s.countStyle ~= "Fine" then
                MCF_Invoke(AddTextControl, iconName, __MCF_SCOPE.COUNT_PREFIX .. i, "",
                    s.countAnchor, { x = countX, y = countY, z = s.countZ },
                    false, "Fine")
            end
        end
-- 每格一对耐久条控件（彩条 + 灰底垫条，MC 风格画在图标底边内侧）：
-- 这里只建控件、默认隐藏；ApplyInventory 按槽位实例耐久统一刷新。
        if type(__MCF_SCOPE.UI.DurBarBuild) == "function" then
            __MCF_SCOPE.UI.DurBarBuild(iconName, __MCF_SCOPE.BAR_PREFIX .. i,
                __MCF_SCOPE.BARBG_PREFIX .. i, iconW, iconH)
        end
    end
-- 背包贴图自带 2x2 合成格 + 结果槽：
-- 这里把它们的图标控件建出来（位置按 inventory.png 量出的原版坐标，
-- 可在 config.lua 的 Settings.Inventory.craftCells / craftResult 里改）。
-- 玩家把物品拖进这 4 格后，UI 会把整张合成表提交给 _MCF_functions 核对；
-- 有对应配方就点亮结果槽，点结果槽才真正合成并消耗格子里的材料。
    for i = 1, __MCF_SCOPE.CRAFT_CELLS do
        local p = __MCF_SCOPE.CraftPos(i)
        local name = __MCF_SCOPE.CRAFT_ICON .. tostring(i)
        local px, py = __MCF_SCOPE.IconRectRel(p)
        local ok = MCF_Invoke(AddSpriteControl, __MCF_SCOPE.ROOT, name, s.emptyItemSprite,
            ANCHOR_TOP_LEFT, { x = iconW, y = iconH, z = 0 },
            { x = px, y = py, z = s.iconZ }, false)
        if not ok then
            MCF_Invoke(AddSpriteControl, __MCF_SCOPE.ROOT, name, "",
                ANCHOR_TOP_LEFT, { x = iconW, y = iconH, z = 0 },
                { x = px, y = py, z = s.iconZ }, false)
        end
        if __MCF_SCOPE.ExistsControl(__MCF_SCOPE.ROOT, name) then
            MCF_Invoke(AddTextControl, name, __MCF_SCOPE.COUNT_PREFIX .. "craft" .. tostring(i), "",
                s.countAnchor, { x = countX, y = countY, z = s.countZ },
                false, s.countStyle)
        end
    end
-- 结果槽（比普通格大一圈：靠 craftResultPad 撑开；位置走 IconRectRel，
-- 因为这是 ROOT 的子控件，要用相对面板的坐标）
    local pad = s.craftResultPad or 0
    local resW = (s.iconSize + pad * 2) * ux
    local resH = (s.iconSize + pad * 2) * uy
    local rx, ry = __MCF_SCOPE.IconRectRel(__MCF_SCOPE.CraftResultPos(), pad)
    local resOk = MCF_Invoke(AddSpriteControl, __MCF_SCOPE.ROOT, __MCF_SCOPE.CRAFT_RESULT, s.emptyItemSprite,
        ANCHOR_TOP_LEFT, { x = resW, y = resH, z = 0 },
        { x = rx, y = ry, z = s.iconZ }, false)
    if not resOk then
        MCF_Invoke(AddSpriteControl, __MCF_SCOPE.ROOT, __MCF_SCOPE.CRAFT_RESULT, "",
            ANCHOR_TOP_LEFT, { x = resW, y = resH, z = 0 },
            { x = rx, y = ry, z = s.iconZ }, false)
    end
    if __MCF_SCOPE.ExistsControl(__MCF_SCOPE.ROOT, __MCF_SCOPE.CRAFT_RESULT) then
        MCF_Invoke(AddTextControl, __MCF_SCOPE.CRAFT_RESULT, __MCF_SCOPE.COUNT_PREFIX .. "result", "",
            s.countAnchor, { x = countX, y = countY, z = s.countZ },
            false, s.countStyle)
    end
-- 护具槽：4 个竖排（头盔 / 胸甲 / 护腿 / 靴子）
    if s.armorSlots ~= false then
        for i = 1, __MCF_SCOPE.ARMOR_CELLS do
            local sx, sy = __MCF_SCOPE.ArmorSlotOrigin(i)
            local name = __MCF_SCOPE.ARMOR_ICON .. tostring(i)
            local ax = (sx + s.iconOffsetX) * ux
            local ay = (sy + s.iconOffsetY) * uy
            local okA = MCF_Invoke(AddSpriteControl, __MCF_SCOPE.ROOT, name, s.emptyItemSprite,
                ANCHOR_TOP_LEFT, { x = iconW, y = iconH, z = 0 },
                { x = ax, y = ay, z = s.iconZ }, false)
            if not okA then
                MCF_Invoke(AddSpriteControl, __MCF_SCOPE.ROOT, name, "",
                    ANCHOR_TOP_LEFT, { x = iconW, y = iconH, z = 0 },
                    { x = ax, y = ay, z = s.iconZ }, false)
            end
-- 护具槽同样挂一对耐久条控件：身上穿的护甲被打也会掉耐久，格子上一并显示。
            if __MCF_SCOPE.ExistsControl(__MCF_SCOPE.ROOT, name)
                and type(__MCF_SCOPE.UI.DurBarBuild) == "function" then
                __MCF_SCOPE.UI.DurBarBuild(name, __MCF_SCOPE.BAR_PREFIX .. "armor" .. tostring(i),
                    __MCF_SCOPE.BARBG_PREFIX .. "armor" .. tostring(i), iconW, iconH)
            end
        end
    end
-- 副手槽：1 个，贴图自带小格，这里只叠图标 + 数量文字
    if s.offhandSlots ~= false then
        local ox0, oy0 = __MCF_SCOPE.OffhandSlotOrigin()
        local name = __MCF_SCOPE.OFFHAND_ICON
        local ax = (ox0 + s.iconOffsetX) * ux
        local ay = (oy0 + s.iconOffsetY) * uy
        local okO = MCF_Invoke(AddSpriteControl, __MCF_SCOPE.ROOT, name, s.emptyItemSprite,
            ANCHOR_TOP_LEFT, { x = iconW, y = iconH, z = 0 },
            { x = ax, y = ay, z = s.iconZ }, false)
        if not okO then
            MCF_Invoke(AddSpriteControl, __MCF_SCOPE.ROOT, name, "",
                ANCHOR_TOP_LEFT, { x = iconW, y = iconH, z = 0 },
                { x = ax, y = ay, z = s.iconZ }, false)
        end
        if __MCF_SCOPE.ExistsControl(__MCF_SCOPE.ROOT, name) then
            MCF_Invoke(AddTextControl, name, __MCF_SCOPE.COUNT_PREFIX .. "offhand", "",
                s.countAnchor, { x = countX, y = countY, z = s.countZ },
                false, s.countStyle)
        end
    end
    __MCF_SCOPE.UI.built = true
    __MCF_SCOPE.UI.visible = true
    if type(actor) == "table" then
        __MCF_SCOPE.UI.actorId = actor.id
        __MCF_SCOPE.UI.playerKey = __MCF_SCOPE.ActorKey(actor)
    else
        __MCF_SCOPE.UI.actorId = nil
        __MCF_SCOPE.UI.playerKey = nil
    end
    __MCF_SCOPE.UI.ResetCache()
    return __MCF_SCOPE.Exists()
    end)
end
-- 数据 -> 槽位
-- 背包真实数据是 36 个槽位（P.Slots）；UI 直接按槽号渲染，
-- 这样鼠标把物品从一格挪到另一格后，刷新不会按物品名重排。
function __MCF_SCOPE.CollectItems(actor)
    local out = {}
    if __MCF_SCOPE.P.Slots == nil then return out end
    local ok, slots = MCF_Invoke(__MCF_SCOPE.P.Slots, actor)
    if not ok or type(slots) ~= "table" then return out end
    for i = 1, __MCF_SCOPE.UI.settings.slotCount do
        out[i] = slots[i]
    end
    return out
end
-- 护具槽的渲染条目（和背包格同构：{ item=, count=, worn=true, dur=, ench= }）
function __MCF_SCOPE.ArmorEntry(actor, index)
    if actor == nil or type(index) ~= "number" then return nil end
    local slot = __MCF_SCOPE.P.ARMOR_SLOT_ORDER and __MCF_SCOPE.P.ARMOR_SLOT_ORDER[index]
    if slot == nil then return nil end
    local item = nil
    if type(__MCF_SCOPE.P.WornSlot) == "function" then
        local ok, got = MCF_Invoke(__MCF_SCOPE.P.WornSlot, actor, slot)
        if ok then item = got end
    end
    if type(item) ~= "string" or item == "" then return nil end
-- 耐久随条目带出：悬浮提示框读 entry.dur 显示"耐久 X / Y"
    local dur = nil
    if type(__MCF_SCOPE.P.WornDur) == "function" then
        local okDur, gotDur = MCF_Invoke(__MCF_SCOPE.P.WornDur, actor, slot)
        if okDur and type(gotDur) == "number" and gotDur > 0 then dur = math.floor(gotDur) end
    end
-- 附魔随条目带出：护具槽的 tooltip 词条行与 glint 遮罩都读 entry.ench
    local ench = nil
    if type(__MCF_SCOPE.P.WornEnch) == "function" then ench = __MCF_SCOPE.P.WornEnch(actor, slot) end
    return { item = item, count = 1, worn = true, slot = slot, dur = dur, ench = ench }
end
-- 副手槽的渲染条目：{ item=, count=, dur=, ench= }；空槽返回 nil
function __MCF_SCOPE.OffhandEntry(actor)
    if actor == nil or type(__MCF_SCOPE.P.Offhand) ~= "function" then return nil end
    local ok, info = MCF_Invoke(__MCF_SCOPE.P.Offhand, actor)
    if not ok or type(info) ~= "table" then return nil end
    if type(info.item) ~= "string" or info.item == "" then return nil end
    local count = math.floor(tonumber(info.count) or 0)
    if count <= 0 then return nil end
    return { item = info.item, count = count, dur = tonumber(info.dur), ench = info.ench }
end
function __MCF_SCOPE.UI.ApplyInventory(actor)
    return __MCF_SCOPE.RunScreen(function()
        if not __MCF_SCOPE.UI.built or not __MCF_SCOPE.Exists() then return false end
        __MCF_SCOPE.SyncItemSprites()
    local s = __MCF_SCOPE.UI.settings
-- 图标像素尺寸：耐久条按图标大小定形（与 Build 里同一套算式，不能差一像素）
    local ux, uy = __MCF_SCOPE.UX(), __MCF_SCOPE.UY()
    local iconW = s.iconSize * ux
    local iconH = s.iconSize * uy
-- 起床战争局禁用耐久系统：格子 / 护具槽一律按"不显示"走（每次刷新只查一次模式，
-- 换局前残留的旧条也会被账本收掉）
    local durEnabled = true
    if type(__MCF_SCOPE.P.DurabilityDisabled) == "function" then
        durEnabled = __MCF_SCOPE.P.DurabilityDisabled() ~= true
    end
    local items = __MCF_SCOPE.CollectItems(actor)
-- 手持的那一格（弩的"蓄力中"图只给手持的这把；和第 ① 条"已装填"一样走共享解析）
    local heldSlot = nil
    if type(__MCF_SCOPE.SelectedFor) == "function" and type(__MCF_SCOPE.SlotIndexFor) == "function" then
        local okSel, sel = MCF_Invoke(__MCF_SCOPE.SelectedFor, actor)
        if okSel and type(sel) == "number" then
            local okSlot, slotN = MCF_Invoke(__MCF_SCOPE.SlotIndexFor, sel)
            if okSlot and type(slotN) == "number" then heldSlot = slotN end
        end
    end
-- 图标解析统一走 __MCF_SCOPE.ItemIconFor（背包格 / HUD 工具栏 / JEI 同一套规则：
-- 已装填的弩在哪里都显示带箭图）。这里不再直接取 UI.itemSprites ——
-- 那正是"背包里空弦、工具栏上带箭"的成因。
    local function iconOf(entry, slot)
        local fallback = __MCF_SCOPE.UI.itemSprites[entry.item] or s.missingItemSprite
        if type(__MCF_SCOPE.ItemIconFor) ~= "function" then return fallback end
        return __MCF_SCOPE.ItemIconFor(actor, entry.item, slot, slot ~= nil and slot == heldSlot)
    end
    local setSprite = type(SetControlSpriteByParent) == "function"
        and SetControlSpriteByParent or SetControlSprite
    for i = 1, s.slotCount do
        local entry = items[i]
        local sprite = s.emptyItemSprite
        local text = ""
        if type(entry) == "table" and type(entry.item) == "string" and entry.item ~= "" then
            sprite = iconOf(entry, i)
            local count = tonumber(entry.count) or 0
            if count > 1 then text = tostring(math.floor(count)) end
        end
        if __MCF_SCOPE.UI.lastSprite[i] ~= sprite and setSprite ~= nil then
            local ok
            if setSprite == SetControlSpriteByParent then
                ok = MCF_Invoke(setSprite, __MCF_SCOPE.ROOT, __MCF_SCOPE.ITEM_PREFIX .. i, sprite)
            else
                ok = MCF_Invoke(setSprite, __MCF_SCOPE.ITEM_PREFIX .. i, sprite)
            end
            if ok then __MCF_SCOPE.UI.lastSprite[i] = sprite end
        end
        if __MCF_SCOPE.UI.lastText[i] ~= text and type(SetControlText) == "function" then
            local ok = MCF_Invoke(SetControlText, __MCF_SCOPE.ITEM_PREFIX .. i, __MCF_SCOPE.COUNT_PREFIX .. i, text)
            if not ok then
-- 兜底：数量文字万一被引擎挂到根节点而不是图标下面。
                ok = MCF_Invoke(SetControlText, "", __MCF_SCOPE.COUNT_PREFIX .. i, text)
            end
            if ok then __MCF_SCOPE.UI.lastText[i] = text end
        end
-- 耐久条：有耐久定义且已消耗（剩余 < 上限）才显示；entry.dur 没写 = 满耐久
--（惰性初始化没跑到也当满的看，扣过一次之后这里就跟着走了）。
        local barFrac = nil  -- 剩余耐久比例（nil = 不显示）
        if durEnabled and type(entry) == "table" and type(entry.item) == "string"
            and type(__MCF_SCOPE.P.MaxDurOf) == "function" then
            local maxDur = __MCF_SCOPE.P.MaxDurOf(entry.item)
            if (maxDur or 0) > 0 then
                local curDur = tonumber(entry.dur) or maxDur
                if curDur < maxDur then
                    barFrac = curDur / maxDur
                    if barFrac < 0 then barFrac = 0 end
                    if barFrac > 1 then barFrac = 1 end
                end
            end
        end
        local barState = (barFrac == nil) and "hidden" or tostring(math.floor(barFrac * 1000))
        if __MCF_SCOPE.UI.lastBars[i] ~= barState then
            __MCF_SCOPE.UI.lastBars[i] = barState
            if type(__MCF_SCOPE.UI.DurBarUpdate) == "function" then
                __MCF_SCOPE.UI.DurBarUpdate(__MCF_SCOPE.ITEM_PREFIX .. i,
                    __MCF_SCOPE.BAR_PREFIX .. i, __MCF_SCOPE.BARBG_PREFIX .. i,
                    barFrac, { w = iconW, h = iconH })
            end
        end
-- 附魔闪光遮罩层：附魔物品 / 附魔书在格子图标上叠循环 glint（图标子控件）
        __MCF_SCOPE.EnchGlintPaint(__MCF_SCOPE.ITEM_PREFIX .. i, "__glint", entry, iconW,
            __MCF_SCOPE.UI.lastGlints, __MCF_SCOPE.UI.glintCounter)
    end
-- 2x2 合成格 + 结果槽
    local craftMatched, craftRecipe = __MCF_SCOPE.UI.SubmitCraft()
    for ci = 1, __MCF_SCOPE.CRAFT_CELLS do
        local entry = __MCF_SCOPE.UI.craftCells[ci]
        local name = __MCF_SCOPE.CRAFT_ICON .. tostring(ci)
        local sprite = s.emptyItemSprite
        local text = ""
        if type(entry) == "table" and type(entry.item) == "string" then
-- 合成格不是背包槽（slot = nil）：那里的弩永远是静态图 —— 拖进合成格时
-- PruneCrossbowMarks 已经把那格的上膛标记清掉了，本来就不可能是"已装填"。
            sprite = iconOf(entry, nil)
            local count = tonumber(entry.count) or 0
            if count > 1 then text = tostring(math.floor(count)) end
        end
        local key = "c" .. tostring(ci)
        if __MCF_SCOPE.UI.lastSprite[key] ~= sprite and setSprite ~= nil then
            local ok
            if setSprite == SetControlSpriteByParent then
                ok = MCF_Invoke(setSprite, __MCF_SCOPE.ROOT, name, sprite)
            else
                ok = MCF_Invoke(setSprite, name, sprite)
            end
            if ok then __MCF_SCOPE.UI.lastSprite[key] = sprite end
        end
        if __MCF_SCOPE.UI.lastText[key] ~= text and type(SetControlText) == "function" then
            local ok = MCF_Invoke(SetControlText, name,
                __MCF_SCOPE.COUNT_PREFIX .. "craft" .. tostring(ci), text)
            if not ok then
                ok = MCF_Invoke(SetControlText, "", __MCF_SCOPE.COUNT_PREFIX .. "craft" .. tostring(ci), text)
            end
            if ok then __MCF_SCOPE.UI.lastText[key] = text end
        end
-- 附魔闪光遮罩层：合成格内的附魔物品同样叠一层
        __MCF_SCOPE.EnchGlintPaint(name, "__glint", entry, iconW,
            __MCF_SCOPE.UI.lastGlints, __MCF_SCOPE.UI.glintCounter)
    end
-- 结果槽：有匹配配方时显示产物，否则空
    local resSprite = s.emptyItemSprite
    local resText = ""
    if craftRecipe ~= nil then
        resSprite = iconOf({ item = craftRecipe.output.item }, nil)
        if (tonumber(craftRecipe.output.count) or 0) > 1 then
            resText = tostring(math.floor(craftRecipe.output.count))
        end
    end
    if __MCF_SCOPE.UI.lastSprite.result ~= resSprite and setSprite ~= nil then
        local ok
        if setSprite == SetControlSpriteByParent then
            ok = MCF_Invoke(setSprite, __MCF_SCOPE.ROOT, __MCF_SCOPE.CRAFT_RESULT, resSprite)
        else
            ok = MCF_Invoke(setSprite, __MCF_SCOPE.CRAFT_RESULT, resSprite)
        end
        if ok then __MCF_SCOPE.UI.lastSprite.result = resSprite end
    end
    if __MCF_SCOPE.UI.lastText.result ~= resText and type(SetControlText) == "function" then
        local ok = MCF_Invoke(SetControlText, __MCF_SCOPE.CRAFT_RESULT, __MCF_SCOPE.COUNT_PREFIX .. "result", resText)
        if not ok then
            ok = MCF_Invoke(SetControlText, "", __MCF_SCOPE.COUNT_PREFIX .. "result", resText)
        end
        if ok then __MCF_SCOPE.UI.lastText.result = resText end
    end
-- 护具槽（4 个）
    if s.armorSlots ~= false then
        for i = 1, __MCF_SCOPE.ARMOR_CELLS do
            local entry = __MCF_SCOPE.ArmorEntry(actor, i)
            local sprite = s.emptyItemSprite
            if entry ~= nil then
                sprite = __MCF_SCOPE.UI.itemSprites[entry.item] or s.missingItemSprite
            end
            local key = "armor" .. tostring(i)
            if __MCF_SCOPE.UI.lastSprite[key] ~= sprite and setSprite ~= nil then
                local ok
                if setSprite == SetControlSpriteByParent then
                    ok = MCF_Invoke(setSprite, __MCF_SCOPE.ROOT, __MCF_SCOPE.ARMOR_ICON .. tostring(i), sprite)
                else
                    ok = MCF_Invoke(setSprite, __MCF_SCOPE.ARMOR_ICON .. tostring(i), sprite)
                end
                if ok then __MCF_SCOPE.UI.lastSprite[key] = sprite end
            end
-- 护具耐久条：ArmorEntry 把 dur 一起带出；没写 = 满耐久（不显示）。
            local barFrac = nil  -- 剩余耐久比例（nil = 不显示）
            if durEnabled and entry ~= nil and type(__MCF_SCOPE.P.MaxDurOf) == "function" then
                local maxDur = __MCF_SCOPE.P.MaxDurOf(entry.item)
                if (maxDur or 0) > 0 then
                    local curDur = tonumber(entry.dur) or maxDur
                    if curDur < maxDur then
                        barFrac = curDur / maxDur
                        if barFrac < 0 then barFrac = 0 end
                        if barFrac > 1 then barFrac = 1 end
                    end
                end
            end
            local barState = (barFrac == nil) and "hidden" or tostring(math.floor(barFrac * 1000))
            if __MCF_SCOPE.UI.lastBars[key] ~= barState then
                __MCF_SCOPE.UI.lastBars[key] = barState
                if type(__MCF_SCOPE.UI.DurBarUpdate) == "function" then
                    __MCF_SCOPE.UI.DurBarUpdate(__MCF_SCOPE.ARMOR_ICON .. tostring(i),
                        __MCF_SCOPE.BAR_PREFIX .. key, __MCF_SCOPE.BARBG_PREFIX .. key,
                        barFrac, { w = iconW, h = iconH })
                end
            end
-- 附魔闪光遮罩层：护具槽与背包格同款
            __MCF_SCOPE.EnchGlintPaint(__MCF_SCOPE.ARMOR_ICON .. tostring(i), "__glint", entry, iconW,
                __MCF_SCOPE.UI.lastGlints, __MCF_SCOPE.UI.glintCounter)
        end
    end
-- 副手槽（1 个）：图标 + 数量文字
    if s.offhandSlots ~= false then
        local entry = __MCF_SCOPE.OffhandEntry(actor)
        local sprite = s.emptyItemSprite
        local text = ""
        if entry ~= nil then
            sprite = __MCF_SCOPE.UI.itemSprites[entry.item] or s.missingItemSprite
            if entry.count > 1 then text = tostring(entry.count) end
        end
        if __MCF_SCOPE.UI.lastSprite.offhand ~= sprite and setSprite ~= nil then
            local ok
            if setSprite == SetControlSpriteByParent then
                ok = MCF_Invoke(setSprite, __MCF_SCOPE.ROOT, __MCF_SCOPE.OFFHAND_ICON, sprite)
            else
                ok = MCF_Invoke(setSprite, __MCF_SCOPE.OFFHAND_ICON, sprite)
            end
            if ok then __MCF_SCOPE.UI.lastSprite.offhand = sprite end
        end
        if __MCF_SCOPE.UI.lastText.offhand ~= text and type(SetControlText) == "function" then
            local ok = MCF_Invoke(SetControlText, __MCF_SCOPE.OFFHAND_ICON,
                __MCF_SCOPE.COUNT_PREFIX .. "offhand", text)
            if not ok then
                ok = MCF_Invoke(SetControlText, "", __MCF_SCOPE.COUNT_PREFIX .. "offhand", text)
            end
            if ok then __MCF_SCOPE.UI.lastText.offhand = text end
        end
-- 附魔闪光遮罩层：副手槽与背包格同款
        __MCF_SCOPE.EnchGlintPaint(__MCF_SCOPE.OFFHAND_ICON, "__glint", entry, iconW,
            __MCF_SCOPE.UI.lastGlints, __MCF_SCOPE.UI.glintCounter)
    end
    return true
    end)
end
-- 每显示帧只推进遮罩帧：背包对账 0.4 秒一次，靠 ApplyInventory 驱动会几十秒转一圈。
function __MCF_SCOPE.UI.RefreshGlint(actor, timeDelta)
    if not __MCF_SCOPE.UI.built or not __MCF_SCOPE.UI.visible then return end
    if type(__MCF_SCOPE.EnchGlintPaint) ~= "function" then return end
    __MCF_SCOPE.UI.glintClock = __MCF_SCOPE.EnchGlintNow(timeDelta)
    local counter = __MCF_SCOPE.UI.glintClock * 60
    __MCF_SCOPE.UI.glintCounter = counter
    local s = __MCF_SCOPE.UI.settings
    local iconW = s.iconSize * __MCF_SCOPE.UX()
    local cache = __MCF_SCOPE.UI.lastGlints
    local items = __MCF_SCOPE.CollectItems(actor)
    local i
    for i = 1, s.slotCount do
        __MCF_SCOPE.EnchGlintPaint(__MCF_SCOPE.ITEM_PREFIX .. i, "__glint",
            items[i], iconW, cache, counter)
    end
    if type(__MCF_SCOPE.UI.craftCells) == "table" then
        for i = 1, __MCF_SCOPE.CRAFT_CELLS do
            __MCF_SCOPE.EnchGlintPaint(__MCF_SCOPE.CRAFT_ICON .. tostring(i), "__glint",
                __MCF_SCOPE.UI.craftCells[i], iconW, cache, counter)
        end
    end
    if s.armorSlots ~= false then
        for i = 1, __MCF_SCOPE.ARMOR_CELLS do
            __MCF_SCOPE.EnchGlintPaint(__MCF_SCOPE.ARMOR_ICON .. tostring(i), "__glint",
                __MCF_SCOPE.ArmorEntry(actor, i), iconW, cache, counter)
        end
    end
    if s.offhandSlots ~= false then
        __MCF_SCOPE.EnchGlintPaint(__MCF_SCOPE.OFFHAND_ICON, "__glint",
            __MCF_SCOPE.OffhandEntry(actor), iconW, cache, counter)
    end
end
-- 合成格（背包 2x2）
function __MCF_SCOPE.CallFunctions(fnName, args)
    if type(MCF_CallScript) ~= "function" then return nil end
    local ok, ret = MCF_Invoke(MCF_CallScript, MCF_Target("_mcf_functions"), -1,
        fnName, args or {}, nil)
    if not ok then return nil end
    if type(ret) == "table" and ret.ok == false then return nil end
    if type(ret) == "table" and ret.data ~= nil then return ret.data end
    return ret
end
-- 把 4 个合成格打包成一张表提交给功能模块；返回 (result, recipe)
function __MCF_SCOPE.UI.SubmitCraft()
    -- 起床战争禁用合成：连"结果槽点亮"都不给 —— 玩家把材料摆进去也不会出现产物，
    -- 自然就没法点结果槽取东西（这里直接短路，省掉一次跨模组查询）。
    if CraftBlocked() then
        __MCF_SCOPE.UI.craftMatched = nil
        __MCF_SCOPE.UI.craftSignature = ""
        return nil, nil
    end
    local cells = {}
    local any = false
    for i = 1, __MCF_SCOPE.CRAFT_CELLS do
        local entry = __MCF_SCOPE.UI.craftCells[i]
        if type(entry) == "table" and type(entry.item) == "string"
            and (tonumber(entry.count) or 0) > 0 then
            cells[i] = { item = entry.item, count = math.floor(entry.count) }
            any = true
        else
            cells[i] = false
        end
    end
    if not any then
        __MCF_SCOPE.UI.craftMatched = nil
        __MCF_SCOPE.UI.craftSignature = ""
        return nil, nil
    end
-- 用"格子内容"做签名，内容没变就不重复跨模组查询
    local signature = {}
    for i = 1, __MCF_SCOPE.CRAFT_CELLS do
        local c = cells[i]
        signature[i] = c and (c.item .. "x" .. c.count) or "-"
    end
    signature = table.concat(signature, "|")
    if signature == __MCF_SCOPE.UI.craftSignature and __MCF_SCOPE.UI.craftMatched ~= nil then
        return __MCF_SCOPE.UI.craftMatched, __MCF_SCOPE.UI.craftMatched.recipe
    end
    local result = __MCF_SCOPE.CallFunctions("mcf_craft_match", { cells, 2 })
    __MCF_SCOPE.UI.craftSignature = signature
    if __MCF_SCOPE.UI.craftDiagSig ~= signature and type(Log) == "function" then
        __MCF_SCOPE.UI.craftDiagSig = signature
        MCF_Invoke(Log, "[MCF][DIAG] craft sig=" .. signature
            .. " ret=" .. type(result)
            .. " matched=" .. tostring(type(result) == "table" and result.matched)
            .. " err=" .. tostring(type(result) == "table" and result.err_msg))
    end
    if type(result) == "table" and result.matched == true then
        __MCF_SCOPE.UI.craftMatched = result
        return result, result.recipe
    end
    __MCF_SCOPE.UI.craftMatched = nil
    return nil, nil
end
-- 写一格合成格（本机 UI 用）：改数据 + 广播
-- dur 可选 = 随格携带的耐久（损坏的工具放进合成格再取回不回满）
-- ench 可选 = 随格携带的附魔（附魔工具放进合成格再取回不掉词条）
function __MCF_SCOPE.SetCraftCell(actor, index, item, count, dur, ench)
    if actor == nil or __MCF_SCOPE.P.SetCraftSlot == nil then return false end
    local ok = __MCF_SCOPE.P.SetCraftSlot(actor, index, item, count, dur, ench)
    if ok then
        __MCF_SCOPE.UI.craftCells[index] = (type(item) == "string" and item ~= ""
            and (tonumber(count) or 0) > 0)
            and { item = item, count = math.floor(tonumber(count)), dur = tonumber(dur), ench = ench } or nil
        local pid = actor.playerId or actor.id
        if type(SendScriptEvent) == "function" and pid ~= nil then
            local payload = tostring(pid) .. "|" .. tostring(index) .. "|"
                .. tostring(item or "") .. "|" .. tostring(count or 0)
            MCF_Invoke(SendScriptEvent, "MCF_PlayerCraftSet",
                string.format("%q", payload), MCF_Target("_mcf_players"), true)
        end
    end
    return ok
end
-- 从数据层重新读一次合成格（开面板 / 收到同步时用）
function __MCF_SCOPE.UI.SyncCraftCells(actor)
    __MCF_SCOPE.UI.craftCells = {}
    if actor == nil or __MCF_SCOPE.P.CraftSlot == nil then return end
    for i = 1, __MCF_SCOPE.CRAFT_CELLS do
        local entry = __MCF_SCOPE.P.CraftSlot(actor, i)
        if type(entry) == "table" and type(entry.item) == "string"
            and (tonumber(entry.count) or 0) > 0 then
-- 耐久随格子带出：合成格的悬停提示与"拿起再放下"都用这份缓存；附魔同理
            __MCF_SCOPE.UI.craftCells[i] = {
                item = entry.item,
                count = entry.count,
                dur = tonumber(entry.dur),
                ench = entry.ench,
            }
        end
    end
    __MCF_SCOPE.UI.craftSignature = ""  -- 强制重新核对
end
-- 点结果槽：消耗格子里的材料，产物进鼠标（拿在手上）
function __MCF_SCOPE.TakeCraftResult(actor, targetSlot)
    if CraftBlocked() then
        local now = 0
        if type(GetRealTime) == "function" then
            local okT, t = MCF_Invoke(GetRealTime)
            if okT then now = tonumber(t) or 0 end
        end
        __MCF_SCOPE.CraftDeniedToast(now)
        return false
    end
    local _, recipe = __MCF_SCOPE.UI.SubmitCraft()
    if recipe == nil then return false end
    -- [Codex 2026-11-20] One craft may fill an empty or compatible numbered slot.
    local output = recipe.output
    local targetCount = nil
    if targetSlot ~= nil then
        if type(output) ~= "table" or type(output.item) ~= "string" or output.item == "" then return false end
        local made = tonumber(output.count) or 1
        if made < 1 or made ~= math.floor(made) then return false end
        local dst = __MCF_SCOPE.SlotEntry(actor, targetSlot)
        if dst ~= nil and (type(dst) ~= "table" or dst.item ~= output.item) then return false end
        targetCount = (dst and tonumber(dst.count) or 0) + made
        if targetCount > __MCF_SCOPE.P.MaxStackOf(output.item) then return false end
    end
    local cells = {}
    for i = 1, __MCF_SCOPE.CRAFT_CELLS do cells[i] = __MCF_SCOPE.UI.craftCells[i] or false end
    local consumed = __MCF_SCOPE.CallFunctions("mcf_craft_consume_grid",
        { cells, 2, recipe.id })
    local after = nil
    if type(consumed) == "table" and type(consumed.cells) == "table" then
        after = consumed.cells
    end
    if after == nil then
-- 材料不够 / 配方已失效：不动任何格子
        __MCF_SCOPE.UI.craftSignature = ""
        return false
    end
    if targetSlot ~= nil and not __MCF_SCOPE.SetSlotAndBroadcast(actor, targetSlot, output.item, targetCount) then
        return false -- [Codex 2026-11-20] Do not consume inputs if destination write fails.
    end
    for i = 1, __MCF_SCOPE.CRAFT_CELLS do
        local cell = after[i]
        if type(cell) == "table" and type(cell.item) == "string"
            and (tonumber(cell.count) or 0) > 0 then
-- 剩余物写回（如容器类副产物）：耐久跟着回格；扣减结果不带 dur 时沿用原格
            local prev = __MCF_SCOPE.UI.craftCells[i]
            local cellDur = cell.dur
            if cellDur == nil and type(prev) == "table" and prev.item == cell.item then
                cellDur = prev.dur
            end
            __MCF_SCOPE.SetCraftCell(actor, i, cell.item, cell.count, cellDur)
        else
            __MCF_SCOPE.SetCraftCell(actor, i, nil, 0)
        end
    end
-- 产物拿在鼠标上：鼠标上已有别的东西时先放回背包
    if targetSlot ~= nil then
        __MCF_SCOPE.UI.craftSignature = "" -- [Codex 2026-11-20]
        return true
    end
    local out = recipe.output
    if __MCF_SCOPE.UI.cursor ~= nil and (__MCF_SCOPE.UI.cursor.item ~= out.item
        or __MCF_SCOPE.UI.cursor.count + out.count > __MCF_SCOPE.P.MaxStackOf(out.item)) then
        __MCF_SCOPE.UI.ReturnCursor()
    end
    if __MCF_SCOPE.UI.cursor == nil then
        __MCF_SCOPE.UI.cursor = { item = out.item, count = out.count }
    else
        __MCF_SCOPE.UI.cursor.count = __MCF_SCOPE.UI.cursor.count + out.count
    end
    __MCF_SCOPE.UI.craftSignature = ""
    return true
end
-- 鼠标：命中测试 / 拿起放下 / 悬停提示 / 鼠标上的物品
function __MCF_SCOPE.MousePos()
    if type(GetMousePos) ~= "function" then return nil, nil end
    local ok, pos = MCF_Invoke(GetMousePos)
    if not ok then return nil, nil end
    local x, y
    if type(pos) == "table" then
        x, y = tonumber(pos.x), tonumber(pos.y)
        if x == nil then x, y = tonumber(pos.X), tonumber(pos.Y) end
        if x == nil then x, y = tonumber(pos[1]), tonumber(pos[2]) end
    end
    if x == nil or y == nil or x ~= x or y ~= y then
        if type(Log) == "function" and __MCF_SCOPE.UI.mouseDiag ~= true then
            __MCF_SCOPE.UI.mouseDiag = true
            MCF_Invoke(Log, "[MCF][DIAG] GetMousePos unusable type=" .. type(pos)
                .. " x=" .. tostring(x) .. " y=" .. tostring(y))
        end
        return nil, nil
    end
    return x, y
end
function __MCF_SCOPE.CurrentActor()
    if type(MCFActors) ~= "table" or type(MCFActors.Get) ~= "function" then return nil end
    if __MCF_SCOPE.UI.actorId == nil then return nil end
    return MCFActors.Get(__MCF_SCOPE.UI.actorId)
end
-- 槽格外框矩形（屏幕坐标）。
function __MCF_SCOPE.SlotRect(i)
    local s = __MCF_SCOPE.UI.settings
    local ux, uy = __MCF_SCOPE.UX(), __MCF_SCOPE.UY()
    local sx, sy = __MCF_SCOPE.SlotOrigin(i)
    local fi = s.frameInset or 0
    -- [Codex 2026-11-20] Adjacent inventory cells share a boundary without dead gaps.
    return s.x + (sx - fi) * ux, s.y + (sy - fi) * uy,
        s.stepX * ux, s.stepY * uy
end
-- 第 i 个护具槽的屏幕矩形（和背包格一样大）
function __MCF_SCOPE.ArmorSlotRect(i)
    local s = __MCF_SCOPE.UI.settings
    local ux, uy = __MCF_SCOPE.UX(), __MCF_SCOPE.UY()
    local sx, sy = __MCF_SCOPE.ArmorSlotOrigin(i)
    local fi = s.frameInset or 0
    -- [Codex 2026-11-20] Armor cells use the same gapless hit height.
    return s.x + (sx - fi) * ux, s.y + (sy - fi) * uy,
        s.stepX * ux, s.stepY * uy
end
-- 副手槽的屏幕矩形（和背包格一样大）
function __MCF_SCOPE.OffhandSlotRect()
    local s = __MCF_SCOPE.UI.settings
    local ux, uy = __MCF_SCOPE.UX(), __MCF_SCOPE.UY()
    local sx, sy = __MCF_SCOPE.OffhandSlotOrigin()
    local fi = s.frameInset or 0
    return s.x + (sx - fi) * ux, s.y + (sy - fi) * uy,
        (s.stepX - fi) * ux, (s.stepY - fi) * uy
end
function __MCF_SCOPE.PanelContains(mx, my)
    local s = __MCF_SCOPE.UI.settings
    return mx >= s.x and mx <= s.x + s.width
        and my >= s.y and my <= s.y + s.height
end
-- 屏幕尺寸：右下角放一个 1x1 透明控件，用绝对坐标 + 尺寸探测；
-- 失败时退回 config 的 screenWidth / screenHeight。
function __MCF_SCOPE.ScreenSize()
    local s = __MCF_SCOPE.UI.settings
    if __MCF_SCOPE.ExistsControl("", __MCF_SCOPE.SCREEN_PROBE)
        and type(GetControlAbsolutePos) == "function"
        and type(GetControlSize) == "function" then
        local okPos, pos = MCF_Invoke(GetControlAbsolutePos, "", __MCF_SCOPE.SCREEN_PROBE)
        local okSize, size = MCF_Invoke(GetControlSize, "", __MCF_SCOPE.SCREEN_PROBE)
        if okPos and okSize and type(pos) == "table" and type(size) == "table" then
            local w = (tonumber(pos.x) or 0) + (tonumber(size.x) or 0)
            local h = (tonumber(pos.y) or 0) + (tonumber(size.y) or 0)
            if w > 32 and h > 32 then return w, h end
        end
    end
    return s.screenWidth, s.screenHeight
end
-- 背包右缘贴住 JEI 面板左缘：JEI 钉在屏幕右侧，这里按真实屏幕宽反推背包左上角 x。
-- 换分辨率、改 JEI 列数或格子大小都会自动跟随。
-- **默认不启用**：配置里 anchorJEI = false 时这里直接返回固定 x（01_layout.lua 的 x），
-- 背包完全按自己的坐标摆，不受 JEI 影响。要自动贴 JEI 才把 anchorJEI 设成 true。
function __MCF_SCOPE.AnchorToJEI()
    local s = __MCF_SCOPE.UI.settings
    local base = tonumber(__MCF_SCOPE.DEFAULTS and __MCF_SCOPE.DEFAULTS.x) or 300
    if s.anchorJEI ~= true then
        s.anchorPending = nil
        s.anchorX = nil
        s.anchorScreenW = nil
        return tonumber(s.x) or base
    end
-- 已经算过一次就用缓存值：重建时探针刚建、还没量到尺寸，
-- 若这里再"回退到原位"，刚校正好的位置又会被打回去，来回拉锯。
    if type(s.anchorX) == "number" then
        s.x = s.anchorX
        s.anchorPending = nil
        return s.x
    end
    local cfg = (MCFActors and MCFActors.Settings and MCFActors.Settings.JEI) or {}
    local cols = tonumber(cfg.cols) or 9
    local cell = tonumber(cfg.cell) or 36
    local padX = tonumber(cfg.padX) or 6
    local margin = tonumber(cfg.margin) or 12
    local gap = tonumber(s.jeiGap) or 14
    local sw = __MCF_SCOPE.ScreenSize()
-- 探针刚建出来、这一帧还没量到真实尺寸时绝不能拿它算位置：
-- 以前回退成 1920 算，1372 宽的窗口上背包直接被推到屏幕外（用户直接找不到背包）。
-- 这里先按原位摆好保证看得见，剩下的交给 UI.Refresh 在探针就绪后补一次校正。
    if type(sw) ~= "number" or sw <= 320 then
        s.anchorPending = true
        s.x = base
        return s.x
    end
-- 面板宽没算出来时按贴图比例兜底，避免算出 0 让背包压到 JEI 上面
    local panelW = tonumber(s.width)
    if panelW == nil or panelW <= 0 then
        panelW = (tonumber(s.atlasWidth) or 176) * (tonumber(s.scale) or 2)
    end
    local jeiW = cols * cell + padX * 2
    local x = sw - margin - jeiW - gap - panelW
    if x < 0 then x = 0 end
    s.anchorX = math.floor(x + 0.5)
    s.anchorScreenW = sw
    s.anchorPending = nil
    s.x = s.anchorX
    return s.x
end
function __MCF_SCOPE.SlotAtPoint(mx, my)
    if not __MCF_SCOPE.PanelContains(mx, my) then return nil end
    for i = 1, __MCF_SCOPE.UI.settings.slotCount do
        local x, y, w, h = __MCF_SCOPE.SlotRect(i)
        if mx >= x and mx < x + w and my >= y and my < y + h then
            return i
        end
    end
    -- [Codex 2026-11-20] Bridge small atlas gaps, including the main/hotbar seam.
    local best, bestDistance = nil, math.huge
    local toleranceX, toleranceY = 2 * __MCF_SCOPE.UX(), 2 * __MCF_SCOPE.UY()
    for i = 1, __MCF_SCOPE.UI.settings.slotCount do
        local x, y, w, h = __MCF_SCOPE.SlotRect(i)
        local dx = math.max(x - mx, 0, mx - (x + w))
        local dy = math.max(y - my, 0, my - (y + h))
        if dx <= toleranceX and dy <= toleranceY then
            local distance = dx * dx + dy * dy
            if distance < bestDistance then best, bestDistance = i, distance end
        end
    end
    if best ~= nil then return best end
    return nil
end
-- 鼠标落在哪个护具槽上（1..4）；不是返回 nil
function __MCF_SCOPE.ArmorSlotAtPoint(mx, my)
    if __MCF_SCOPE.UI.settings.armorSlots == false then return nil end
    if not __MCF_SCOPE.PanelContains(mx, my) then return nil end
    for i = 1, __MCF_SCOPE.ARMOR_CELLS do
        local x, y, w, h = __MCF_SCOPE.ArmorSlotRect(i)
        if mx >= x and mx < x + w and my >= y and my < y + h then return i end
    end
    return nil
end
-- 鼠标是否落在副手槽上；是返回 true
function __MCF_SCOPE.OffhandSlotAtPoint(mx, my)
    if __MCF_SCOPE.UI.settings.offhandSlots == false then return nil end
    if type(__MCF_SCOPE.P.OffhandDisabled) == "function"
        and __MCF_SCOPE.P.OffhandDisabled() then return nil end
    if not __MCF_SCOPE.PanelContains(mx, my) then return nil end
    local x, y, w, h = __MCF_SCOPE.OffhandSlotRect()
    if mx >= x and mx < x + w and my >= y and my < y + h then return true end
    return nil
end
-- 2x2 合成格的屏幕矩形（原版像素 -> 屏幕像素）
-- 鼠标落在哪个合成格上（1..4）；不是返回 nil
function __MCF_SCOPE.CraftCellAtPoint(mx, my)
    if not __MCF_SCOPE.PanelContains(mx, my) then return nil end
    for i = 1, __MCF_SCOPE.CRAFT_CELLS do
        local x, y, w, h = __MCF_SCOPE.CellRect(__MCF_SCOPE.CraftPos(i))
        local px, py = __MCF_SCOPE.UX(), __MCF_SCOPE.UY() -- [Codex 2026-11-20]
        x, y, w, h = x - px, y - py, w + 2 * px, h + 2 * py
        if mx >= x and mx < x + w and my >= y and my < y + h then return i end
    end
    return nil
end
-- 鼠标是否落在结果槽上
function __MCF_SCOPE.ResultAtPoint(mx, my)
    if not __MCF_SCOPE.PanelContains(mx, my) then return nil end
    local x, y, w, h = __MCF_SCOPE.CellRect(__MCF_SCOPE.CraftResultPos())
    if mx >= x and mx < x + w and my >= y and my < y + h then return true end
    return nil
end
-- 合成格：鼠标拿放（dur / ench 随格携带）
function __MCF_SCOPE.SetCraftCellLocal(actor, index, item, count, dur, ench)  -- 区别只是"放下"先落在合成格里，等点结果槽才真正消耗。
    return __MCF_SCOPE.SetCraftCell(actor, index, item, count, dur, ench)
end
-- 左键点合成格：手上空就拿整格，手上有东西就放下 / 合并 / 交换
