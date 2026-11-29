-- config/vote.lua —— 投票公共参数（两段式：模式投票 → 详情投票）
-- 选项本体已经搬到 config/mode.lua：那里是"界面上能看到什么"的唯一真源。
-- 这里只留两段投票共用的开关与时长，方便一次性调整节奏。
-- 兼容说明：老代码里读 Vote.config.Options / Vote.config.DefaultOption 的地方
-- 已经全部改走 Mode.config，这份表只保留新旧同名字段，避免外部模组直接读崩。
Vote = Vote or {}
Vote.config = {
-- 启用同步投票：房主与客户端在同一个共同事件里采用结果
    Enabled = true,
-- 两段各自的投票时长（秒）
-- 需求：模式投票 30 秒；模式结算后再给详情投票 30 秒。
-- 两者都写在这里而不是散在文件里，改节奏只改这一处。
    ModeTimeoutSeconds = 30,
    DetailTimeoutSeconds = 30,
    TimeoutSeconds = 30,
-- Forts 固定 25 帧/秒，用来把秒换算成帧
    FramesPerSecond = 25,
-- 无人投票 / 某组一张票都没有时用哪个选项（第一轮 = 模式）
    DefaultOption = "survival",
-- 旧字段：Options 已迁到 Mode.config.Modes，保留空表只为不炸老引用
    Options = {},
}
