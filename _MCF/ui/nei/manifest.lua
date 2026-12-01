-- 百科面板沿用已打包的九宫格、定尺控件与图标。边框单位为原图像素。
local manifest = { scale = 2, slices = {}, fixed = {}, icons = {} }
local parts = { "tl", "t", "tr", "l", "c", "r", "bl", "b", "br" }
local function slice(name, left, right, top, bottom)
    local item = { border = { left, right, top, bottom } }
    for i = 1, #parts do
        local part = parts[i]
        item[part] = "MCF_NEI_SLICE_" .. string.upper(name) .. "_" .. string.upper(part)
    end
    manifest.slices[name] = item
end

slice("bookmark", 16, 16, 16, 16)
slice("bookmark_slot", 4, 4, 4, 4)
slice("btn", 6, 6, 6, 6)
slice("btn_down", 6, 6, 6, 6)
slice("btn_down_hl", 6, 6, 6, 6)
slice("btn_hl", 6, 6, 6, 6)
slice("btn_off", 6, 6, 6, 6)
slice("card", 16, 16, 16, 16)
slice("card_preview", 16, 16, 16, 16)
slice("list", 16, 16, 16, 16)
slice("list_slot", 4, 4, 4, 4)
slice("overlay", 1, 1, 1, 1)
slice("panel", 16, 16, 16, 16)
slice("scroll_bar", 2, 2, 2, 1)
slice("scroll_bg", 6, 6, 6, 6)
slice("search", 6, 6, 6, 6)
slice("shadow", 4, 4, 4, 4)
slice("slot", 4, 4, 4, 4)
slice("tab", 8, 9, 8, 8)
slice("tab_sel", 8, 9, 8, 8)
slice("tooltip", 16, 16, 16, 16)

manifest.fixed.button = { sprite = "MCF_NEI_FIXED_BUTTON", w = 40, h = 40 }
manifest.fixed.button_disabled = { sprite = "MCF_NEI_FIXED_BUTTON_DISABLED", w = 40, h = 40 }
manifest.fixed.button_highlight = { sprite = "MCF_NEI_FIXED_BUTTON_HIGHLIGHT", w = 40, h = 40 }
manifest.fixed.button_pressed = { sprite = "MCF_NEI_FIXED_BUTTON_PRESSED", w = 40, h = 40 }
manifest.fixed.catalyst_slot = { sprite = "MCF_NEI_FIXED_CATALYST_SLOT", w = 36, h = 36 }
manifest.fixed.output_slot = { sprite = "MCF_NEI_FIXED_OUTPUT_SLOT", w = 52, h = 52 }
manifest.fixed.recipe_arrow = { sprite = "MCF_NEI_FIXED_RECIPE_ARROW", w = 44, h = 32 }
manifest.fixed.recipe_arrow_filled = { sprite = "MCF_NEI_FIXED_RECIPE_ARROW_FILLED", w = 44, h = 32 }
manifest.fixed.recipe_plus = { sprite = "MCF_NEI_FIXED_RECIPE_PLUS", w = 26, h = 26 }
manifest.fixed.scroll_marker = { sprite = "MCF_NEI_FIXED_SCROLL_MARKER", w = 24, h = 60 }
manifest.fixed.scroll_track = { sprite = "MCF_NEI_FIXED_SCROLL_TRACK", w = 28, h = 120 }
manifest.fixed.slot_bg = { sprite = "MCF_NEI_FIXED_SLOT_BG", w = 36, h = 36 }
manifest.fixed.slot_plain = { sprite = "MCF_NEI_FIXED_SLOT_PLAIN", w = 36, h = 36 }
manifest.fixed.tab = { sprite = "MCF_NEI_FIXED_TAB", w = 48, h = 48 }
manifest.fixed.tab_selected = { sprite = "MCF_NEI_FIXED_TAB_SELECTED", w = 48, h = 48 }

manifest.icons.arrow_next = { sprite = "MCF_NEI_ICONS_ARROW_NEXT", w = 18, h = 14 }
manifest.icons.arrow_prev = { sprite = "MCF_NEI_ICONS_ARROW_PREV", w = 18, h = 14 }
manifest.icons.badge = { sprite = "MCF_NEI_ICONS_BADGE", w = 18, h = 18 }
manifest.icons.config = { sprite = "MCF_NEI_ICONS_CONFIG", w = 32, h = 32 }
manifest.icons.flame = { sprite = "MCF_NEI_ICONS_FLAME", w = 28, h = 28 }
manifest.icons.flame_empty = { sprite = "MCF_NEI_ICONS_FLAME_EMPTY", w = 28, h = 28 }
manifest.icons.page_first = { sprite = "MCF_NEI_ICONS_PAGE_FIRST", w = 32, h = 32 }
manifest.icons.shapeless = { sprite = "MCF_NEI_ICONS_SHAPELESS", w = 64, h = 64 }
manifest.icons.transfer = { sprite = "MCF_NEI_ICONS_TRANSFER", w = 14, h = 14 }

MCF_NEI_MANIFEST = manifest
return manifest
