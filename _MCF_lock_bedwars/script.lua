--  _MCF_lock_bedwars —— MCF 模式锁定标记模组（起床战争）
--  本模组不含任何玩法逻辑：主模组 _MCF 开局投票阶段用 ModActive 探测到本模组
--  激活时，直接把本局固定为「起床战争」，跳过整段模式投票阶段
--  （实现见 _MCF/scripts/vote/vote.lua 的 Vote.LockedMode 与
--   _MCF/config/mode.lua 的 Mode.config.LockMods）。
--  联机时模组列表由房主同步：房主的模组列表里必须也启用本模组，
--  否则各端探测结论不一致会造成不同步。
--  这里只在装载时打一行日志，方便在 log.txt 里确认锁定模组已被引擎装载。
function Load(gameStart)
    if type(Log) == "function" then
        Log("[MCF] lock mod active: bedwars (mode vote will be skipped)")
    end
end
