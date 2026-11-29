-- 手持风弹（配件组件）：复用动画首帧 wind_charge/frame_001.png（一份资产两处用）
--  0.55 与火药（gunpowder，同为 block 持握的可投掷材料）一致；block 类不镜像
dofile(path .. "/sid.lua")
dofile(MCF_SID.Join("effects/part_common.lua"))
MCF_Effect("mcf-actor-tool-wind_charge", "wind_charge/frame_001.png", 0.55, -0.54)
