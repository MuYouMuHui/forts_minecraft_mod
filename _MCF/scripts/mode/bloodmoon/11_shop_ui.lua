-- scripts/mode/bloodmoon/11_shop_ui.lua —— 血月筑城补给站本机面板 + 输入路由
-- 本文件只做本机表现：按钮点击转调 B.RequestBuy；不直接写共享 data。
Grid = Grid or {}
Grid.Bloodmoon = Grid.Bloodmoon or {}
local B = Grid.Bloodmoon
local S = {}
Grid.BloodmoonShop = S
B.ShopUI = S
local PFX = "mcf_bm_shop_"
local ROOT = PFX .. "root"
local CLOSE = PFX .. "close"
local BUY_PFX = PFX .. "buy_"
local TITLE = PFX .. "title"
local GOLD = PFX .. "gold"
local HINT = PFX .. "hint"
local ROW_NAME = PFX .. "name_"
local ROW_DESC = PFX .. "desc_"
local FRAME=0 -- 面板控件帧
local TAB=PFX.."tab_" -- 分类前缀
local PREV,NEXT=PFX.."prev",PFX.."next" -- 页码控制
S.tab,S.page=1,1
local Util = Grid.Utils
local Lines = Grid.Lines
local names = {}
S.visible = false
S.built = false
S.openFrame = 0
local function Text(key, fallback)
    if type(MCF_Language) == "table" and type(MCF_Language.GetOr) == "function" then
        local got = MCF_Language.GetOr(key, nil)
        if type(got) == "string" and got ~= "" then return got end
    end
    return fallback or key
end
local function MakeColour(r, g, b, a)
    if type(Lines) == "table" and type(Lines.MakeColour) == "function" then
        return Lines.MakeColour({ r = r, g = g, b = b, a = a })
    end
    if type(Colour) == "function" then
        local ok, col = pcall(Colour, r, g, b, a)
        if ok then return col end
    end
    return nil
end
-- 查询逻辑分辨率，定期跳过本地缓存。
local function ScreenSize(force)
    if type(MCF_ScreenSize) == "function" then
        local ok, sw, sh = pcall(MCF_ScreenSize,force) -- 逻辑宽高
        if ok and tonumber(sw) ~= nil and tonumber(sh) ~= nil then
            return math.floor(sw), math.floor(sh)
        end
    end
    return 1600, 900
end
local function Remember(name)
    names[#names + 1] = name
    return name
end
local function AddText(name, text, x, y, style, colour, parent)
    if type(AddTextControl) ~= "function" then return nil end
    local par = parent or ROOT
    local ok = MCF_Invoke(AddTextControl, par, name, tostring(text or ""),
        ANCHOR_TOP_LEFT or 0, { x = x, y = y, z = 3 }, false, style or "Fine")
    if ok == false then return nil end
    if colour ~= nil and type(SetControlColour) == "function" then
        MCF_Invoke(SetControlColour, par, name, colour)
    end
    Remember(name)
    return name
end
local function AddButton(name, text, x, y, w, h, colour, parent)
    if type(AddTextButtonControl) ~= "function" then return nil end
    local par = parent or ROOT
    local ok = MCF_Invoke(AddTextButtonControl, par, name, tostring(text or ""),
        ANCHOR_TOP_LEFT or 0, { x = x, y = y, z = 4 }, false, B.Config().ShopUI.Style)
    if ok == false then return nil end
    if type(SetControlSize) == "function" then
        MCF_Invoke(SetControlSize, par, name, { x = w, y = h, z = 0 })
    end
    if colour ~= nil and type(SetControlColour) == "function" then
        MCF_Invoke(SetControlColour, par, name, colour)
    end
    Remember(name)
    return name
end
local function DestroyUi()
    if type(DeleteControl) == "function" then
        local function RemoveAll()
            for i = #names, 1, -1 do
                pcall(DeleteControl, ROOT, names[i])
            end
            pcall(DeleteControl, "", ROOT)
        end
        if type(Util) == "table" and type(Util.WithControlFrame) == "function" then
            pcall(Util.WithControlFrame, FRAME, RemoveAll)
        else
            RemoveAll()
        end
    end
    names = {}
    S.visible = false
    S.built = false
end
local function ModeActive()
    if type(Mode) == "table" and type(Mode.Is) == "function" and Mode.ID_BLOODMOON ~= nil then
        return Mode.Is(Mode.ID_BLOODMOON) == true
    end
    return B.Shared(false) ~= nil
end
local function LocalAlive()
    local rec = B.PlayerRecord(B.LocalPid())
    if type(rec) ~= "table" then return false, "no_player" end
    local v = type(rec.vitals) == "table" and rec.vitals or nil
    if v == nil then return true end
    if v.dead == true or (tonumber(v.hp) ~= nil and tonumber(v.hp) <= 0) then
        return false, "dead"
    end
    return true
end
local function CanOpen()
    if not ModeActive() then return false, "finished" end
    local st = B.Shared(false)
    if st == nil or st.finished == true then return false, "finished" end
    local alive, why = LocalAlive()
    if not alive then return false, why end
    return true
end
function S.Close(instant)
    DestroyUi()
    return true
end
-- 将颜色表转换成当前引擎颜色。
local function Ink(t) return MakeColour(t[1],t[2],t[3],t[4]) end
-- 生成背景、分隔线或建材图标。
local function Tile(name,x,y,w,h,colour,sprite)
    local parent=name==ROOT and "" or ROOT -- 根面板挂在 HUD 上
    local ok=MCF_Invoke(AddSpriteControl,parent,name,sprite or "MCF_GRID_TEX",ANCHOR_TOP_LEFT or 0,
        {x=w,y=h,z=1},{x=x,y=y,z=1},false) -- 本机控件创建结果
    if ok then
        if colour and SetControlColour then MCF_Invoke(SetControlColour,parent,name,Ink(colour)) end
        if name~=ROOT then Remember(name) end
    end
    return ok
end
-- 按 UTF-8 字符宽度缩短超长自定义条目，不切开中文或西里尔字符。
local function Fit(text,width)
    local acc,used="",0 -- 可容纳的完整字符
    for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        local n=#ch>=3 and 14 or (#ch==2 and 9 or (ch==" " and 4 or 8)) -- 字符预留宽度
        if used+n>width then return acc end
        acc,used=acc..ch,used+n
    end
    return acc
end
-- 按分类和页码获取当前可见行。
local function Page(cfg)
    local all,items=B.ShopOptions(),{} -- 当前战局可购买的条目
    for i=1,#all do
        if all[i].kind==cfg.Tabs[S.tab] then items[#items+1]=all[i] end
    end
    S.pages=math.max(1,math.ceil(#items/cfg.Rows))
    S.page=math.min(S.page,S.pages)
    return items,(S.page-1)*cfg.Rows
end
-- 商店本机布局。每行说明与名称分开，购买热区独立。
local function BuildUi()
    if not AddSpriteControl or not AddTextControl or not AddTextButtonControl then return false end
    DestroyUi()
    local cfg=B.Config().ShopUI -- 布局和配色
    local sw,sh=ScreenSize() -- 逻辑屏幕
    local compact=sw<cfg.Compact or sh<cfg.Head+cfg.Tab+cfg.Rows*cfg.Row+cfg.Foot+2*cfg.Margin -- 窄屏模式
    local box=compact and cfg.Small or cfg -- 当前边距和间距
    local w=math.min(cfg.Width,sw-2*cfg.Margin) -- 面板宽
    local h=box.Head+box.Tab+cfg.Rows*box.Row+box.Foot -- 面板高
    local pad=box.Pad -- 内边距
    local x,y=math.floor((sw-w)/2),math.floor((sh-h)/2) -- 左上角
    local items,offset=Page(cfg) -- 已分组商品
    local built=false -- 创建结果
    FRAME=cfg.Frame
    S.sw,S.sh,S.lang=sw,sh,MCF_Language and MCF_Language.current
    S.rows,S.values={},{}
    -- 在同一个控件帧创建面板和按钮。
    local function Draw()
        if not Tile(ROOT,x,y,w,h,cfg.Panel) then return end
        Tile(PFX.."top",0,0,w,3,cfg.Accent)
        local titleY=math.floor((box.Head-14)/2) -- 标题基线
        AddText(TITLE,Text("bm_shop_title","Depot"),pad,titleY,compact and cfg.Style or cfg.TitleStyle,Ink(cfg.Main))
        AddText(GOLD,"",w-pad-146,titleY,cfg.Style,Ink(cfg.Gold))
        AddButton(CLOSE,"X",w-pad-30,5,30,box.Head-8,Ink(cfg.Main))
        local tabW=math.floor((w-2*pad)/#cfg.Tabs) -- 分类按钮等宽
        for i=1,#cfg.Tabs do
            local tx=pad+(i-1)*tabW -- 分类左边缘
            AddButton(TAB..i,Text("bm_tab_"..cfg.Tabs[i],cfg.Tabs[i]),tx,box.Head,tabW-3,box.Tab-4,Ink(i==S.tab and cfg.Gold or cfg.Muted))
            if i==S.tab then Tile(PFX.."active",tx,box.Head+box.Tab-3,tabW-3,2,cfg.Gold) end
        end
        for i=1,cfg.Rows do
            local it=items[offset+i] -- 当前货架
            local top=box.Head+box.Tab+(i-1)*box.Row -- 行顶
            if it then
                S.rows[it.id]=true
                Tile(PFX.."card"..i,pad,top+2,w-2*pad,box.Row-4,i%2==1 and cfg.RowA or cfg.RowB)
                local dx=pad+8 -- 内容起点
                local sprite=it.item and Blocks.byName[it.item] and Blocks.byName[it.item].sprite -- 复用方块纹理
                if sprite then
                    Tile(PFX.."icon"..i,dx,top+math.floor((box.Row-box.Icon)/2),box.Icon,box.Icon,nil,sprite)
                    dx=dx+box.Icon+7
                else
                    Tile(PFX.."mark"..i,dx,top+9,3,box.Row-18,cfg.Accent)
                    dx=dx+9
                end
                local buyX=w-pad-box.Buy-6 -- 价格按钮左边缘
                local lineWidth=buyX-dx-5 -- 文字限宽
                local y1=top+math.floor((box.Row-30)/2) -- 双行起点
                AddText(ROW_NAME..it.id,"",dx,y1,cfg.Style,Ink(cfg.Main))
                AddText(ROW_DESC..i,Fit(Text(it.desc_key,""),lineWidth),dx,y1+16,cfg.Style,Ink(cfg.Muted))
                AddButton(BUY_PFX..it.id,"",buyX,top+7,box.Buy,box.Row-14,Ink(cfg.Good))
            end
        end
        local foot=h-box.Foot -- 页脚起点
        AddText(HINT,Text("bm_shop_hint","B / Esc"),pad,foot+math.floor((box.Foot-14)/2),cfg.Style,Ink(cfg.Muted))
        if S.pages>1 then
            AddButton(PREV,"<",w-pad-116,foot+2,32,box.Foot-4,Ink(cfg.Main))
            AddText(PFX.."page",S.page.." / "..S.pages,w-pad-72,foot+math.floor((box.Foot-14)/2),cfg.Style,Ink(cfg.Gold))
            AddButton(NEXT,">",w-pad-32,foot+2,32,box.Foot-4,Ink(cfg.Main))
        end
        built=true
    end
    if Util and Util.WithControlFrame then Util.WithControlFrame(FRAME,Draw) else Draw() end
    S.built,S.visible=built,built
    S.openFrame=data.mcfFrame or 0
    return built
end
-- 相同文本不重复触发布局。
local function Change(id,value)
    if S.values[id]~=value then
        MCF_Invoke(SetControlText,ROOT,id,value)
        S.values[id]=value
    end
end
-- 仅刷新余额、等级、价格和按钮状态。
function S.Refresh()
    if not S.visible or not SetControlText then return end
    local cfg=B.Config().ShopUI -- 商店样式
    local items,offset=Page(cfg) -- 当前商品页
    -- 切回商店所在控件帧。
    local function RefreshRows()
        Change(GOLD,string.format(Text("bm_shop_gold_fmt","Embers %d"),B.GetGold()))
        for i=1,cfg.Rows do
            local it=items[offset+i] -- 列表项目
            if it then
                local suffix=it.count and ("  x"..it.count) or (it.kind=="buff" and ("  "..it.level.."/"..it.max_level) or "") -- 数量与等级
                Change(ROW_NAME..it.id,Text(it.name_key,it.id)..suffix)
                local id=BUY_PFX..it.id -- 交易按钮
                local label=string.format(Text("bm_shop_buy_fmt","Buy %d"),it.price) -- 数值价格
                if it.sold_out then label=Text("bm_shop_sold_out","MAX")
                elseif it.cooldown>0 then label=it.cooldown.." s"
                elseif it.reason=="full" then label=Text("bm_full","Bag full")
                elseif it.reason=="healthy" then label=Text("bm_healthy","Full HP")
                elseif it.reason=="no_ally" then label=Text("bm_wait","Wait") end
                Change(id,label)
                if SetControlColour and S.values[id.."state"]~=it.blocked then
                    MCF_Invoke(SetControlColour,ROOT,id,Ink(it.blocked and cfg.Denied or cfg.Good))
                    S.values[id.."state"]=it.blocked
                end
            end
        end
    end
    if Util and Util.WithControlFrame then Util.WithControlFrame(FRAME,RefreshRows) else RefreshRows() end
end
-- 打开时默认优先展示建材。
function S.Open()
    local can, reason = CanOpen()
    if not can then
        if reason == "dead" then
            B.NotifyText("bm_msg_dead", "Waiting for dawn revive")
        elseif reason == "finished" then
            B.NotifyText("bm_msg_finished", "The match has ended")
        else
            B.NotifyText("bm_msg_no_player", "Local player not found")
        end
        return false
    end
    if S.visible then return true end
    S.tab,S.page=1,1
    if not BuildUi() then return false end
    S.Refresh()
    return true
end
function S.Toggle()
    if S.visible then
        S.Close(true)
        return true
    end
    return S.Open()
end
-- 输入回调（根 OnKey 先于人物快捷键调用）：返回 true = 已认领
function S.OnKey(key, down)
    local k = type(key) == "string" and string.lower(key) or ""
    if S.visible and down and (k == "escape" or k == "esc") then
        S.Close(true)
        return true
    end
    local KB = type(Grid) == "table" and Grid.Keybinds or nil
    if type(KB) == "table" and type(KB.EdgeDown) == "function"
        and KB.EdgeDown("bloodmoon_shop", key, down) then
        if S.visible then
            S.Close(true)
            return true
        end
        if not ModeActive() then return false end
        S.Open()
        return true
    end
    return false
end
function S.OnControlActivated(name)
    if type(name) ~= "string" or string.sub(name, 1, #PFX) ~= PFX then return false end
    if name == CLOSE then
        S.Close(true)
        return true
    end
    if not S.visible then return false end
    local tab=tonumber(name:match("^"..TAB.."(%d+)$")) -- 分类编号
    if tab and B.Config().ShopUI.Tabs[tab] then
        S.tab,S.page=tab,1
    elseif (name==NEXT or name==PREV) and S.pages>1 then
        S.page=(S.page-1+(name==NEXT and 1 or -1))%S.pages+1
    elseif name:sub(1,#BUY_PFX)==BUY_PFX then
        local id=name:sub(#BUY_PFX+1) -- 只响应当前页
        if S.rows[id] then B.RequestBuy(id) end
        return true
    else return true end
    if BuildUi() then S.Refresh() end
    return true
end
-- 尺寸或语言变化时重排，关闭时不再轮询。
function S.OnUpdateDisplay()
    if not S.visible then return end
    if not CanOpen() then S.Close(true);return end
    local f=data.mcfFrame or 0 -- 本机刷新节流
    if f==S.lastRefreshFrame then return end
    S.lastRefreshFrame=f
    local cfg=B.Config().ShopUI -- 轮询间隔
    local w,h=ScreenSize(f%cfg.Probe==0) -- 最新尺寸
    if w~=S.sw or h~=S.sh or (MCF_Language and MCF_Language.current~=S.lang) then
        if BuildUi() then S.Refresh() end
    elseif f%cfg.Refresh==0 then S.Refresh() end
end
-- 退出对局释放控件。
function S.Cleanup()
    DestroyUi()
end
MCF_LOAD_TRACE = MCF_LOAD_TRACE or {}
MCF_LOAD_TRACE["bloodmoon_shop_ui"] = true
return S
