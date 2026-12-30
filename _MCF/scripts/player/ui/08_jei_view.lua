-- 08_jei_view.lua —— 自 08_jei.lua 拆出（原 977-1566 行）
-- 共享状态经全局环境表 MCF_JEI_ENV 注入；本文件的定义在文件尾写回 E 供后续文件使用。
-- 早加载文件的定义直接解包；晚加载的（相互调用）走晚绑定包装。
local E = MCF_JEI_ENV
local AddFlat = E.AddFlat
local AddSlot = E.AddSlot
local AddSprite = E.AddSprite
local AddText = E.AddText
local ClipUtf8 = E.ClipUtf8
local Del = E.Del
local JEI = E.JEI
local LogLine = E.LogLine
local PFX = E.PFX
local ReadBaseX = E.ReadBaseX
local STYLE_SMALL = E.STYLE_SMALL
local STYLE_TITLE = E.STYLE_TITLE
local SetColour = E.SetColour
local SetPos = E.SetPos
local SetSprite = E.SetSprite
local SetText = E.SetText
local ShowCtl = E.ShowCtl
local UI = E.UI
local __MCF_SCOPE = E.__MCF_SCOPE
-- 以下为原 08_jei.lua 原文（未改动，除标注处）
function JEI.Build(keepHidden)
    if JEI.settings == nil then JEI.ApplySettings() end
    if JEI.settings.enabled == false then return false end
    if type(AddSpriteControl) ~= "function" then return false end
    JEI.Destroy()
    local m = JEI.M()
    local sw = JEI.ScreenW()
    JEI.sw = sw
    JEI.baseX = sw - m.margin - m.width
    __MCF_SCOPE.SyncItemSprites()
    if JEI.items == nil or #(JEI.items or {}) == 0 then JEI.LoadItems() end
    JEI.EnsureRecipes()
    if JEI.top == nil then JEI.top = 1 end
    JEI.rpage = 1
    JEI.hover = nil
    JEI.tipFor = nil
    local okBuild = __MCF_SCOPE.RunScreen(function()
-- 底板自己必须建在根节点上（它是父控件），所以建它时先把"面板模式"关掉，
-- 建完再打开 —— 之后下发的控件全部是底板的子控件。
        JEI.__panel = false
        if not AddFlat(JEI.MASK, m, 0, 0, m.width, m.height, 1,
            JEI.settings.maskColour) then
            return false
        end
-- 盖住（表现为蒙一层灰 / 看不清），挂成底板的子控件才会画在底板之上。
-- 从这里往下的坐标一律是**底板局部坐标**，也不用再 ScreenX —— 底板钉在右缘，
-- 子控件跟着它走，改分辨率不漂。
        JEI.__panel = true
        local slotSprite = JEI.settings.slotSprite or "MCFP_JEI_SLOT"
        local slotTint = JEI.settings.slotTint or { 176, 180, 192, 178 }
        local countColour = JEI.settings.slotCountColour or JEI.settings.textColour
        local flameSprite = JEI.settings.flameSprite or "MCFP_JEI_FLAME"
-- 选中：纯色块（染色 selColour）。
        if not AddFlat(JEI.SEL, m, 0, 0, m.cell, m.cell, 3, JEI.settings.selColour) then
            return false
        end
        ShowCtl(JEI.SEL, false)
-- 悬停：与背包 ShowHoverRect 同款白框（MCFP_HOVER_2，失败降级边框 / 万能格纹）。
-- ★ 必须挂根节点 + 绝对屏幕坐标（与背包悬浮框同款结构）：曾挂在底板 MASK 下
-- 靠兄弟 z 抬层级，实测整框还是被压在面板下方；根级 + 高 z 才是背包悬浮
-- 被验证过的置顶渲染路径。z=8：盖过 MASK(1) 与其全部子控件(2..6)，压在
-- 提示框（TipRender z=10）之下。绝对坐标由 FrameImpl 每帧用 PanelRect
-- 换算并自愈对齐。
        JEI.HL_Z = 8
        local anchorTL = (__MCF_SCOPE.ANCHORS ~= nil
            and __MCF_SCOPE.ANCHORS.top_left) or 0
        local hlBaseX = (JEI.baseX or 0) + m.padX
        local hlBaseY = (m.top or 0) + m.titleH
        local hlSprites = { "MCFP_HOVER_2", "MCFP_HOVER_BORDER", "MCFP_SLOT" }
        local hlOk = false
        for i = 1, #hlSprites do
            MCF_Invoke(AddSpriteControl, "", JEI.HL, hlSprites[i], anchorTL,
                { x = m.cell, y = m.cell, z = 0 },
                { x = hlBaseX, y = hlBaseY, z = JEI.HL_Z }, false)
            if type(ControlExists) ~= "function" then
                hlOk = true
                break
            end
            local okC, created = MCF_Invoke(ControlExists, "", JEI.HL)
            if okC and created == true then
                hlOk = true
                break
            end
-- 贴图没注册：删掉半成品再试下一级
            __MCF_SCOPE.DeleteOne("", JEI.HL)
        end
        if not hlOk then
            return false
        end
        MCF_Invoke(ShowControl, "", JEI.HL, false)
        AddText(JEI.TITLE, "", m.padX, 6, 5, STYLE_TITLE)
        SetColour(JEI.TITLE, JEI.settings.textColour)
-- 页脚整块不要了（页码 / 翻页箭头都删掉）：翻页只走滚轮，
-- 标题里已经带"第几件-第几件/共几件"的位置信息
-- 物品格：一格底 + 一格图标。底的边长就是 cell、位置就是 cell 的左上角，
-- 图标居中（(cell-icon)/2 的边距），相邻两格的边线正好相接 = 一整块网格。
        for i = 1, m.pageSize do
            local col = (i - 1) % m.cols
            local row = math.floor((i - 1) / m.cols)
            local sx = m.padX + col * m.cell
            local sy = m.titleH + row * m.cell
            local rx = sx + math.floor((m.cell - m.icon) / 2)
            local ry = sy + math.floor((m.cell - m.icon) / 2)
            AddSlot(JEI.SLOT .. i, slotSprite, sx, sy, m.cell, m.cell, 2, slotTint)
            ShowCtl(JEI.SLOT .. i, false)
            if not AddSprite(JEI.ITEM .. i, "MCF_GRID_TEX",
                rx, ry, m.icon, m.icon, 4) then
                return false
            end
            ShowCtl(JEI.ITEM .. i, false)
        end
-- 配方视图：返回 + 标题 + 每页 blockH 条配方
        AddText(JEI.BACK, "< " .. JEI.Lang("返回", "Back"), m.padX, 6, 5, STYLE_TITLE)
        SetColour(JEI.BACK, { 150, 200, 255, 255 })
        ShowCtl(JEI.BACK, false)
        AddText(JEI.RTITLE, "", m.padX + 62, 6, 5, STYLE_TITLE)
        SetColour(JEI.RTITLE, JEI.settings.textColour)
        ShowCtl(JEI.RTITLE, false)
        for b = 1, m.recipeRows do
            local by = m.titleH + (b - 1) * m.blockH + 6
            local step = m.rstep    -- 配方格步长 = 物品格步长（几何见 JEI.M()）
            local iconR = m.ricon   -- 配方图标 = 物品图标，居中压在格子底上
            for j = 1, 9 do
                local col = (j - 1) % 3
                local row = math.floor((j - 1) / 3)
                local rx = m.padX + col * step
                local ry = by + row * step
-- 格子底 = step x step：底铺满整个格位，图标再居中压在上面
                AddSlot(JEI.RSB .. b .. "_" .. j, slotSprite, rx, ry, step, step, 2, slotTint)
                ShowCtl(JEI.RSB .. b .. "_" .. j, false)
                local ix = rx + math.floor((step - iconR) / 2)
                local iy = ry + math.floor((step - iconR) / 2)
                if not AddSprite(JEI.RB .. b .. "_" .. j, "MCF_GRID_TEX",
                    ix, iy, iconR, iconR, 4) then
                    return false
                end
                ShowCtl(JEI.RB .. b .. "_" .. j, false)
-- 数量压在图标右下角内侧一格
                AddText(JEI.RC .. b .. "_" .. j, "", ix + iconR - 11, iy + iconR - 10,
                    5, STYLE_SMALL)
                SetColour(JEI.RC .. b .. "_" .. j, countColour)
                ShowCtl(JEI.RC .. b .. "_" .. j, false)
            end
            local ax = m.rax
            AddText(JEI.RARROW .. b, ">", ax, by + m.rosy + 11, 5, STYLE_SMALL)
            SetColour(JEI.RARROW .. b, JEI.settings.dimColour)
            ShowCtl(JEI.RARROW .. b, false)
-- 熔炼火苗：只有熔炼配方打开它（合成台配方这个控件一直关着）。
-- 建失败（贴图没注册）不算致命错误 —— 熔炼配方照样有输入/燃料两格和文字，
-- 只是少了中间那团火，不能因为一张图把整块面板建废。
            AddSlot(JEI.RFLAME .. b, flameSprite, m.rflx, by + m.rfly,
                m.flamePx, m.flamePx, 4, nil)
            ShowCtl(JEI.RFLAME .. b, false)
            local ox = m.rox
            local osy = by + m.rosy
-- 产物格：与物品格同尺寸（cell 见方的底 + icon 图标），一眼看出"这是成品"
            AddSlot(JEI.ROSB .. b, slotSprite, m.rosx, osy, m.cell, m.cell, 2, slotTint)
            ShowCtl(JEI.ROSB .. b, false)
            if not AddSprite(JEI.RO .. b, "MCF_GRID_TEX",
                ox, osy + 2, iconR, iconR, 4) then
                return false
            end
            ShowCtl(JEI.RO .. b, false)
            AddText(JEI.ROC .. b, "", ox + 21, osy + 21, 5, STYLE_SMALL)
            SetColour(JEI.ROC .. b, countColour)
            ShowCtl(JEI.ROC .. b, false)
            AddText(JEI.RL .. b, "", ox + 38, osy - 2, 5, STYLE_SMALL)
            SetColour(JEI.RL .. b, JEI.settings.textColour)
            ShowCtl(JEI.RL .. b, false)
            AddText(JEI.RS .. b, "", ox + 38, osy + 16, 5, STYLE_SMALL)
            SetColour(JEI.RS .. b, JEI.settings.dimColour)
            ShowCtl(JEI.RS .. b, false)
        end
-- 提示框不在这里建：换悬浮目标时才整块建（文字带内容建，见 JEI.ShowTip）。
-- 建面板时建一个空串的文本控件，部分引擎版本不会随 SetControlText 重新排版，
-- 结果就是"框出来了、字没有"。
        return true
    end)
    if okBuild ~= true then
        LogLine("build failed")
        JEI.Destroy()
        return false
    end
    JEI.built = true
-- 建好之后默认是隐藏的：面板控件只在第一次进来时建一回，之后打开/关闭只是
-- 切换可见性（JEI.Show / JEI.Hide），不再删除重建 —— 每帧重建控件是这里最大
-- 的一笔开销。keepHidden == true 时连一帧都不显示。
    JEI.visible = (keepHidden ~= true)
-- 控件建出来默认是可见的：隐藏建（Load 阶段）必须显式把整块收起来，
-- 否则面板会在开场几帧闪一下。
    if JEI.visible ~= true then JEI.SetControlsVisible(false) end
    local bx = ReadBaseX()
    if bx ~= nil then JEI.baseX = bx end
-- 面板重建（改分辨率 / 界面闪断 / 30 帧重试）时别把人踢回物品列表：
-- 上一帧在看配方就继续看配方，否则表现为"点开合成表又自己跳回去了"。
    if JEI.selectedItem ~= nil and JEI.view == "recipes" then
        local list = JEI.RecipesFor(JEI.selectedItem)
        if #list == 0 then list = JEI.QueryRecipesFor(JEI.selectedItem) end
        if #list > 0 then
            JEI.recipes = list
            JEI.ShowView("recipes")
            return true
        end
    end
    JEI.ShowView("items")
    return true
end
function JEI.Destroy()
    local m = JEI.M()
-- 子控件全在底板下面（JEI.__panel == true），必须**先删子控件再删底板**：
-- 先删底板会让这批子控件成孤儿，parent 一变就再也删不掉，下一次同名 Add
-- 静默失败 —— 表现就是"重建之后面板还是老样子"。
    JEI.__panel = true
    __MCF_SCOPE.RunScreen(function()
        Del(JEI.HL)
        Del(JEI.SEL)
        Del(JEI.TITLE)
        Del(JEI.BACK)
        Del(JEI.RTITLE)
        -- 提示框整块交给封装删（它认识自己那套子控件名，含异常残留的兜底清理）
        __MCF_SCOPE.TipRender.Delete({
            root = JEI.TIP,
            prefix = PFX .. "TIP_",
            maxLines = 8,
        })
        for i = 1, m.pageSize do
            if type(__MCF_SCOPE.DeleteOne) == "function" then
                __MCF_SCOPE.DeleteOne(JEI.ITEM .. i, "__glint")
            end
            Del(JEI.ITEM .. i)
            Del(JEI.SLOT .. i)
        end
        for b = 1, m.recipeRows do
            for j = 1, 9 do
                Del(JEI.RB .. b .. "_" .. j)
                Del(JEI.RC .. b .. "_" .. j)
                Del(JEI.RSB .. b .. "_" .. j)
            end
            Del(JEI.RARROW .. b)
            Del(JEI.RFLAME .. b)
            Del(JEI.RO .. b)
            Del(JEI.ROC .. b)
            Del(JEI.RL .. b)
            Del(JEI.RS .. b)
            Del(JEI.ROSB .. b)
        end
-- 底板最后删（ParentFor 对 JEI.MASK 恒返回根节点，不受 __panel 影响）
        Del(JEI.MASK)
        return true
    end)
    JEI.__panel = false
    JEI.built = false
    JEI.hover = nil
    JEI.tipFor = nil
    JEI.lastGlints = {}
    JEI.glintClock = 0
    JEI.glintCounter = 0
end
-- 视图 -----------------------------------------------------------------------
function JEI.ShowView(view)
    if not JEI.built then return end
    JEI.view = view
    local items = (view == "items")
-- 隐藏状态下（刚 Load 好、还没打开）也照常走完整流程把文字/位置铺好，
-- 只是所有 ShowCtl 都带 shown=false —— 打开时就只剩一次可见性切换。
    local shown = JEI.visible == true
    ShowCtl(JEI.TITLE, shown and items)
    ShowCtl(JEI.BACK, shown and not items)
    ShowCtl(JEI.RTITLE, shown and not items)
    if not items then
        ShowCtl(JEI.SEL, false)
        JEI.hover = nil
    end
-- 悬停白框两个视图共用，由 FrameImpl 每帧接管显隐与位置（配方视图也有高亮了）
    for b = 1, JEI.M().recipeRows do
        ShowCtl(JEI.RARROW .. b, false)
        ShowCtl(JEI.RFLAME .. b, false)
        ShowCtl(JEI.RO .. b, false)
        ShowCtl(JEI.ROC .. b, false)
        ShowCtl(JEI.RL .. b, false)
        ShowCtl(JEI.RS .. b, false)
-- 格子底跟着图标一起收：配方视图用 RSB_/ROSB_，物品视图用 SLOT_
        ShowCtl(JEI.ROSB .. b, false)
-- 配方格图标（RB_）与数量文字（RC_）必须在这里一起关：RefreshRecipes 只在被调用时
-- 才重置它们，而切回物品视图走的是 Refresh —— 漏关就会把上一份配方留在面板上。
        for j = 1, 9 do
            ShowCtl(JEI.RSB .. b .. "_" .. j, false)
            ShowCtl(JEI.RB .. b .. "_" .. j, false)
            ShowCtl(JEI.RC .. b .. "_" .. j, false)
        end
    end
    for i = 1, JEI.M().pageSize do
        if not items then
            ShowCtl(JEI.ITEM .. i, false)
            ShowCtl(JEI.SLOT .. i, false)
        end
    end
    if items then
        JEI.Refresh()
    else
        JEI.RefreshRecipes()
    end
end
-- 物品列表的滚动窗口 -----------------------------------------------------------
-- JEI.top = 当前页左上角那件物品的序号（1 起）。
-- ★ 现在滚轮是**整页翻**，所以 top 必须对齐到页边界（1, pageSize+1, 2*pageSize+1 …），
--   否则翻几次之后画面就会错开半页，页号也算不准。
--   这里先把 top 吸附到最近的页首，再夹到"最后一页的页首"（不是 total-pageSize+1），
--   保证每一页都是完整的 pageSize 格，最后一页不满就空着。
function JEI.ClampTop()
    local m = JEI.M()
    local total = #(JEI.items or {})
    local ps = math.max(1, m.pageSize)
    local pages = math.max(1, math.ceil(total / ps))
    local page = math.floor((math.floor(tonumber(JEI.top) or 1) - 1) / ps + 0.5)
    if page < 0 then page = 0 end
    if page > pages - 1 then page = pages - 1 end
    local top = page * ps + 1
    JEI.top = top
    return top, total
end
-- 位置信息全部由标题的页码承担（第几页/共几页）
function JEI.Refresh()
    if not JEI.built then return end
    local m = JEI.M()
    local list = JEI.items or {}
    local top, total = JEI.ClampTop()
    local start = top - 1
    local shown = JEI.visible == true
    __MCF_SCOPE.RunScreen(function()
        for i = 1, m.pageSize do
            local it = list[start + i]
            local name = JEI.ITEM .. i
-- 格子底是整块网格的一部分：这一页有没有物品都照铺，缺格才不是"空白一片"
            ShowCtl(JEI.SLOT .. i, shown)
            if type(it) == "table" then
-- 图标解析统一走 ItemIconFor（fallback 保持 JEI 原来的 MCF_GRID_TEX）。
-- JEI 是"图鉴"，没有背包槽：slot = nil ⇒ 弩永远静态图，和背包格的
-- "已装填 -> 带箭图"不冲突（那个状态只属于真的有一格物品的时候）。
                local sprite = (UI.itemSprites or {})[it.item] or "MCF_GRID_TEX"
                if type(__MCF_SCOPE.ItemIconFor) == "function" then
                    sprite = __MCF_SCOPE.ItemIconFor(nil, it.item, nil, false, "MCF_GRID_TEX")
                end
                SetSprite(name, sprite)
                ShowCtl(name, shown)
            else
                ShowCtl(name, false)
            end
        end
-- 选中格高亮
        local selIndex = nil
        if JEI.selectedItem ~= nil then
            for i = 1, m.pageSize do
                local it = list[start + i]
                if type(it) == "table" and it.item == JEI.selectedItem then
                    selIndex = i
                    break
                end
            end
        end
        if selIndex ~= nil then
            local rx = m.padX + ((selIndex - 1) % m.cols) * m.cell
            local ry = m.titleH + math.floor((selIndex - 1) / m.cols) * m.cell
            SetPos(JEI.SEL, rx, ry, 3)
            ShowCtl(JEI.SEL, shown)
        else
            ShowCtl(JEI.SEL, false)
        end
        local title = JEI.Lang("物品", "Items")
        if JEI.CheatActive() then title = title .. JEI.Lang("·作弊", " · Cheat") end
-- 标题写"第几页 / 共几页"，因为滚轮现在是整页翻，页号比序号区间直观
        if total > 0 then
            local pageSize = math.max(1, m.pageSize)
            local pages = math.max(1, math.ceil(total / pageSize))
            local page = math.min(pages, math.floor((top - 1) / pageSize) + 1)
            SetText(JEI.TITLE, string.format("%s  %d/%d",
                title, page, pages))
        else
            SetText(JEI.TITLE, title)
        end
        return true
    end)
end
-- 图鉴格子的附魔遮罩：只画当前物品页，时钟独立推进；glint 开关关闭时直接跳过
function JEI.RefreshGlint(timeDelta)
    if not JEI.built or JEI.visible ~= true or JEI.view ~= "items" then return end
    local s = JEI.settings or {}
    if s.glint ~= true then return end
    if type(__MCF_SCOPE.EnchGlintPaint) ~= "function" then return end
    JEI.glintClock = __MCF_SCOPE.EnchGlintNow(timeDelta)
    local counter = JEI.glintClock * 60
    JEI.glintCounter = counter
    local m = JEI.M()
    local list = JEI.items or {}
    local top = JEI.ClampTop()
    local cache = JEI.lastGlints or {}
    JEI.lastGlints = cache
    for i = 1, m.pageSize do
        __MCF_SCOPE.EnchGlintPaint(JEI.ITEM .. i, "__glint", list[top - 1 + i],
            m.icon, cache, counter)
    end
end
function JEI.RefreshRecipes()
    if not JEI.built then return end
    local m = JEI.M()
    local list = JEI.recipes or {}
    local per = m.recipeRows
    local pages = math.max(1, math.ceil(#list / per))
    if JEI.rpage == nil or JEI.rpage < 1 then JEI.rpage = 1 end
    if JEI.rpage > pages then JEI.rpage = pages end
    local start = (JEI.rpage - 1) * per
    local shown = JEI.visible == true
    __MCF_SCOPE.RunScreen(function()
        for b = 1, per do
            local entry = list[start + b]
            if type(entry) == "table" then
                local rec = entry.rec or {}
                for j = 1, 9 do
                    ShowCtl(JEI.RB .. b .. "_" .. j, false)
                    ShowCtl(JEI.RC .. b .. "_" .. j, false)
-- 格子底不再跟图标一一对应：配方用到的格位（合成 3x3 / 熔炉 2 与 8）不管有没有
-- 材料都铺底，否则面板上只剩孤零零几个图标、空位直接透出后面的地形，看着像漏了贴图。
                    ShowCtl(JEI.RSB .. b .. "_" .. j, false)
                end
-- 熔炼配方画成熔炉布局：输入格在 3x3 的中上（第 2 格），火苗压在正中心
-- （第 5 格的位置），燃料格在中下（第 8 格）。绝不能像以前那样把输入/燃料塞进
-- 第 1、2 格 —— 那样看起来和"工作台合成"的左上角起铺一模一样，用户根本分不出
-- 这条配方该下熔炉还是该下合成台。
                ShowCtl(JEI.RFLAME .. b, false)
                if entry.kind == "smelt" then
                    local arr = { rec.input, rec.fuel }
                    local slots = { 2, 8 }   -- 2 = 中上（输入）, 8 = 中下（燃料）
                    for k = 1, 2 do
                        local j = slots[k]
                        -- 熔炉那两个格位无条件铺底：燃料格空着（比如配方没写燃料）也要有格子
                        ShowCtl(JEI.RSB .. b .. "_" .. j, shown)
                        local sprite, count = JEI.CellInfo(arr[k])
                        if sprite ~= nil then
                            SetSprite(JEI.RB .. b .. "_" .. j, sprite)
                            if count > 1 then
                                SetText(JEI.RC .. b .. "_" .. j,
                                    tostring(math.floor(count)))
                            end
                            ShowCtl(JEI.RB .. b .. "_" .. j, shown)
                            if count > 1 then ShowCtl(JEI.RC .. b .. "_" .. j, shown) end
                        end
                    end
-- 有输入就亮火苗：燃料格空着也照样画火（配方就是"要烧"）
                    if JEI.CellInfo(rec.input) ~= nil then
                        ShowCtl(JEI.RFLAME .. b, shown)
                    end
                elseif entry.kind == "brew" then
                    -- 酿造配方画成"基底 + 材料 -> 产物"的横向两步：
                    -- 第 1 格放基底（水瓶），第 2 格放材料，
                    -- 与合成 / 熔炼一样读作"左边两样合成右边那件"。
                    local brewCells = { rec.base, rec.material }
                    for k = 1, 2 do
                        ShowCtl(JEI.RSB .. b .. "_" .. k, shown)
                        local sprite, count = JEI.CellInfo(brewCells[k])
                        if sprite ~= nil then
                            SetSprite(JEI.RB .. b .. "_" .. k, sprite)
                            ShowCtl(JEI.RB .. b .. "_" .. k, shown)
                            if count > 1 then
                                SetText(JEI.RC .. b .. "_" .. k,
                                    tostring(math.floor(count)))
                                ShowCtl(JEI.RC .. b .. "_" .. k, shown)
                            end
                        end
                    end
                elseif type(rec.cells) == "table" or type(rec.ingredients) == "table" then
                    local cells, cw, ch = JEI.RecipeCells(rec)
                    -- 合成配方的 3x3 整块铺底（不看 cw x ch）：小配方（1x1、2x2）也占满
                    -- 这块网格，和物品列表长得一致；材料只摆在它该在的格子上。
                    for j = 1, 9 do
                        ShowCtl(JEI.RSB .. b .. "_" .. j, shown)
                    end
                    for r = 1, ch do
                        local row = cells and cells[r]
                        if type(row) == "table" then
                            for c = 1, cw do
                                local j = (r - 1) * 3 + c
                                local sprite, count = JEI.CellInfo(row[c])
                                if sprite ~= nil then
                                    SetSprite(JEI.RB .. b .. "_" .. j, sprite)
                                    ShowCtl(JEI.RB .. b .. "_" .. j, shown)
                                    if count > 1 then
                                        SetText(JEI.RC .. b .. "_" .. j,
                                            tostring(math.floor(count)))
                                        ShowCtl(JEI.RC .. b .. "_" .. j, shown)
                                    end
                                end
                            end
                        end
                    end
                end
                local outSprite, outCount = JEI.CellInfo(rec.output)
                if outSprite ~= nil then
                    SetSprite(JEI.RO .. b, outSprite)
                    ShowCtl(JEI.RO .. b, shown)
                    ShowCtl(JEI.ROSB .. b, shown)
                    ShowCtl(JEI.RARROW .. b, shown)
                    if outCount > 1 then
                        SetText(JEI.ROC .. b, tostring(math.floor(outCount)))
                        ShowCtl(JEI.ROC .. b, shown)
                    else
                        ShowCtl(JEI.ROC .. b, false)
                    end
                else
                    ShowCtl(JEI.RO .. b, false)
                    ShowCtl(JEI.ROSB .. b, false)
                    ShowCtl(JEI.ROC .. b, false)
                    ShowCtl(JEI.RARROW .. b, false)
                end
-- 右侧文字永远写"这条配方做出什么"（role=use 时产物是别的物品，不能写"用于合成"）
                local head = JEI.ItemLabel(type(rec.output) == "table" and rec.output.item or "")
-- 熔炼配方在**产物名**前面挂"熔炼"两个字：挂在材料行会把这行挤爆（材料行本身
-- 就可能有两项 ×N），挂名字这行长度富余，而且和"熔炉竖排布局"互相印证。
                if entry.kind == "smelt" then
                    local tag = tostring(JEI.settings.smeltTag or "熔炼")
                    head = (head == "") and tag or (tag .. " " .. head)
                elseif entry.kind == "brew" then
                    local tag = JEI.Lang("酿造", "Brewing")
                    head = (head == "") and tag or (tag .. " " .. head)
                end
                SetText(JEI.RL .. b, ClipUtf8(head, 11))
                ShowCtl(JEI.RL .. b, shown)
-- 材料行不再罗列“铜锭×9”这种清单：材料本身已经用图标摆在 3x3 格子里，
-- 重复誊一遍既挤又没用。这行改成写**配方类型**：有序 / 无序 / 熔炼配方。
                local kindText
                if entry.kind == "smelt" then
                    kindText = JEI.Lang("熔炼配方", "Smelting")
                elseif entry.kind == "brew" then
                    kindText = JEI.Lang("酿造配方", "Brewing")
                elseif rec.shaped == false then
                    kindText = JEI.Lang("无序配方", "Shapeless")
                else
                    kindText = JEI.Lang("有序配方", "Shaped")
                end
                SetText(JEI.RS .. b, ClipUtf8(kindText, 12))
                ShowCtl(JEI.RS .. b, shown)
            else
                for j = 1, 9 do
                    ShowCtl(JEI.RB .. b .. "_" .. j, false)
                    ShowCtl(JEI.RC .. b .. "_" .. j, false)
                    ShowCtl(JEI.RSB .. b .. "_" .. j, false)
                end
                ShowCtl(JEI.RARROW .. b, false)
                ShowCtl(JEI.RFLAME .. b, false)
                ShowCtl(JEI.RO .. b, false)
                ShowCtl(JEI.ROSB .. b, false)
                ShowCtl(JEI.ROC .. b, false)
                ShowCtl(JEI.RL .. b, false)
                ShowCtl(JEI.RS .. b, false)
            end
        end
        local count = #list
        local head = string.format("%s  %s", JEI.ItemLabel(JEI.selectedItem or ""),
            count > 0 and tostring(count) or JEI.Lang("无配方", "no recipe"))
-- 一条配方都没有时，把通道自检结果直接铺在标题上（截图即可定位卡在哪一段）
        if count == 0 and type(JEI.probe) == "string" and JEI.probe ~= "" then
            head = ClipUtf8(head .. " [" .. JEI.probe .. "]", 44)
        end
        SetText(JEI.RTITLE, head)
        return true
    end)
end
function JEI.SelectItem(item)
    if type(item) ~= "string" or item == "" then return false end
    if JEI.selectedItem == item and JEI.view == "recipes" then return false end
    JEI.selectedItem = item
    local list = JEI.RecipesFor(item)
    if #list == 0 then
-- 配方表可能还没同步过来、或跨模组调用把嵌套表截断了：强制重取一次，
-- 再退到"按物品单独查"的小接口。宁可多问一次，也别让配方视图空着。
        JEI.LoadRecipes()
        list = JEI.RecipesFor(item)
    end
    if #list == 0 then list = JEI.QueryRecipesFor(item) end
    JEI.recipes = list
    JEI.rpage = 1
    JEI.ShowView("recipes")
    if JEI.settings and JEI.settings.debug then
        LogLine(string.format("select %s recipes=%d craft=%d smelt=%d", tostring(item),
            #list, #(JEI.craftList or {}), #(JEI.smeltList or {})))
    end
    return true
end
-- 命中 -----------------------------------------------------------------------
function JEI.PanelRect()
    local m = JEI.M()
    return (JEI.baseX or 0), m.top, m.width, m.height
end
function JEI.HitPanel(mx, my)
    local x, y, w, h = JEI.PanelRect()
    return mx >= x and mx < x + w and my >= y and my < y + h
end
-- 物品视图返回 ("item", 物品名)；配方视图返回 ("cell", 物品名) / ("back") / ("blank")
function JEI.HitAt(mx, my)
    local m = JEI.M()
    local x, y = JEI.PanelRect()
    local lx, ly = mx - x, my - y
    if lx < 0 or ly < 0 or lx >= m.width or ly >= m.height then return nil, nil end
    if JEI.view == "recipes" then
        if lx < 62 and ly < m.titleH then return "back", nil end
        for b = 1, m.recipeRows do
            local by = m.titleH + (b - 1) * m.blockH + 6
            local step = m.rstep
            local entry = (JEI.recipes or {})[((JEI.rpage or 1) - 1) * m.recipeRows + b]
            for j = 1, 9 do
                local cx = m.padX + ((j - 1) % 3) * step
                local cy = by + math.floor((j - 1) / 3) * step
                if lx >= cx and lx < cx + step and ly >= cy and ly < cy + step then
                    if type(entry) == "table" then
                        local rec = entry.rec
                        local cell
                        if entry.kind == "smelt" then
                            -- 熔炼配方的输入画在 2 号格（中上）、燃料画在 8 号格（中下），
                            -- 这里以前写成 1/2，于是悬停输入格弹的是燃料的提示框 —— 用户看到的
                            -- "被烧制物品显示的是燃料的介绍"。两边必须严格对齐 RefreshRecipes
                            -- 里的 local slots = { 2, 8 }。
                            if j == 2 then cell = rec.input
                            elseif j == 8 then cell = rec.fuel end
                        elseif entry.kind == "brew" then
                            -- 与 RefreshRecipes 的 brewCells = { 基底, 材料 } 严格对齐
                            if j == 1 then cell = rec.base
                            elseif j == 2 then cell = rec.material end
                        elseif type(rec.cells) == "table" or type(rec.ingredients) == "table" then
                            local cells = JEI.RecipeCells(rec)
                            local row, col = math.floor((j - 1) / 3) + 1, (j - 1) % 3 + 1
                            if type(cells) == "table" and type(cells[row]) == "table" then
                                cell = cells[row][col]
                            end
                        end
                        if type(cell) == "table" then
                            local name = cell.item
                            if type(name) ~= "string" or name == "" then
                                name = JEI.TagLookup(cell.tag)
                            end
                            return "cell", name
                        end
                    end
                    return "cell", nil
                end
            end
-- 产物格的命中矩形与建控件时用的是同一组派生值（m.rosx / m.cell），改一处就对得上
            local ox = m.rosx
            if lx >= ox and lx < ox + m.cell
                and ly >= by + m.rosy and ly < by + m.rosy + m.cell then
                if type(entry) == "table" and type(entry.rec.output) == "table" then
                    return "cell", entry.rec.output.item
                end
                return "cell", nil
            end
        end
        return "blank", nil
    end
-- 物品列表
    if ly < m.titleH or ly >= m.titleH + m.rows * m.cell then return "blank", nil end
    local col = math.floor((lx - m.padX) / m.cell)
    local row = math.floor((ly - m.titleH) / m.cell)
    if col < 0 or col >= m.cols or row < 0 or row >= m.rows then return "blank", nil end
    local idx = row * m.cols + col + 1
    local it = (JEI.items or {})[(JEI.top or 1) + idx - 1]
    if type(it) == "table" then return "item", it.item end
    return "blank", nil
end
-- 提示框 ---------------------------------------------------------------------
-- 建 / 删 / 挪全部委托 __MCF_SCOPE.TipRender（04_tooltip_render.lua），
-- 与背包走同一份实现。这里只保留 JEI 自己的三件事：行内容、内缩/行高、配色。
-- 三条实测约束（曾导致"黑框没字"）已经由封装保证：
-- 1) 文本控件必须挂在**底板下面**（放根节点同层会被底板盖住 = 纯黑方块）；
-- 2) HUD 层数有限，z 写 90/91 会被压到同一层，所以层值统一压在 0..20；
-- 3) 空串建出来的文本控件不一定随 SetControlText 重排，所以换目标时整块重建。
