dofile(path .. "/sid.lua")
--  db/sprites.lua —— 引擎在 db 阶段只认这个文件名（日志里只有 "Loading db/sprites.lua"）。
--  合并后的世界组把贴图注册拆成两个子文件：群系一套、功能站一套，这里按顺序载入。
MCF_Invoke(dofile, MCF_SID.Join("scripts/sprites/biome.lua"))
MCF_Invoke(dofile, MCF_SID.Join("scripts/sprites/functions.lua"))
