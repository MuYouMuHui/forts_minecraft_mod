--  scripts/bedwars/sound.lua —— 经验收集 / 升级音效
--  ★ 与羊毛的放置 / 破坏音效保持同一条通路：
--    config/sound.lua 的 C.World / C.Tables -> scripts/sound.lua 的
--    S.PlayAt（全模组唯一发声点）。绝不直接 SpawnEffect。
Grid = Grid or {}
Grid.BedWarsSound = Grid.BedWarsSound or {}
local BWS = Grid.BedWarsSound
local function Sound()
    return (type(Grid) == "table") and Grid.Sound or nil
end
local function Conf()
    return (type(Grid) == "table") and Grid.SoundConfig or nil
end
--  name = "xpCollect" / "levelUp"；x, y 为世界坐标；z 省略时用 C.Settings.Z
function BWS.XP(name, x, y, z)
    local S = Sound()
    local conf = Conf()
    if type(S) ~= "table" or type(S.PlayAt) ~= "function" then return false end
    if type(conf) ~= "table" then return false end
    local entry = (type(conf.World) == "table") and conf.World[name] or nil
    if entry == nil then
        --  bank 里没有独立经验事件时降级到羊毛的 place 路径（配置一定存在）
        local tables = conf.Tables or {}
        local wool = tables.wool or tables.generic
        entry = (type(wool) == "table") and (wool.place or wool.mine) or nil
    end
    if entry == nil then return false end
    local ok, played = MCF_Invoke(S.PlayAt, entry, x, y,
        z or (type(conf.Settings) == "table" and conf.Settings.Z or 0))
    return ok and played == true
end
--  同族接口：Grid.Sound.World(kind, x, y, z) 与
--  Grid.Sound.Block(kind, id, col, row) 共用同一个 S.PlayAt。
if type(Grid.Sound) == "table" and type(Grid.Sound.World) ~= "function" then
    function Grid.Sound.World(kind, x, y, z)
        return BWS.XP(kind, x, y, z)
    end
end
