--  grid/probe.lua —— 模块探测的框架侧接收端
--  模块（_MCF_blocks）加载后会 MCF_CallScript 到本模组根脚本的 mcf_probe_pong，
--  这里把结果写进日志，方便判断"框架 + 模块模组"这条路通不通。
--  MCF_CallScript 只能调根 script.lua 里的全局函数，所以这个函数必须留在
--  script.lua 里（不在这个文件里）。
-- 这个文件只放框架侧的探测结果记录，真正的入口函数在 script.lua 末尾
Grid = Grid or {}
Grid.Probe = Grid.Probe or {}
Grid.Probe.calls = 0
Grid.Probe.lastFrom = nil
function Grid.Probe.Record(from, version)
    Grid.Probe.calls = Grid.Probe.calls + 1
    Grid.Probe.lastFrom = tostring(from)
    if Grid.Utils ~= nil and type(Grid.Utils.LogWide) == "function" then
        Grid.Utils.LogBoth("probe: module " .. tostring(from) .. " version " .. tostring(version) .. " connected to framework (call " .. tostring(Grid.Probe.calls) .. ")", L"[MCF] 探针: 模块 ", tostring(from),
            L" v", tostring(version), L" 已连通框架 (第 ", Grid.Probe.calls, L" 次调用)")
    end
end
