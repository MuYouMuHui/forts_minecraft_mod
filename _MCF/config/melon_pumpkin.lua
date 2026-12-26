MCFMelonPumpkinConfig = {
    kinds = {
        { block = "pumpkin", weight = 1.0 },
        { block = "melon", weight = 1.0 },
    },
    initial = 6,
    cap = 24,
    minGapCells = 6,
    edgeMargin = 8,
    spread = {
        waveFrames = 250,
        probesPerWave = 24,
        chance = 0.28,
    },
    grow = {
        waveFrames = 600,
        maxFruitsChecked = 32,
        chance = 0.3,
        neighbourOffsets = { -1, 1 },
    },
}
