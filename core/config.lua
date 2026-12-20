-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

local Config = {
    SCHEMA_VERSION = 10,
}

local function toSet(list)
    local set = {}
    for _, v in ipairs(list) do
        set[v] = true
    end
    return set
end

-- Status bar (custom header / custom footer) vocabularies (SSOT).
Config.STATUS_SLOTS = {
    "none", "chapter_title", "book_title", "author", "clock", "clock_12h", "battery",
    "time_battery", "time_battery_icon", "reading_percent", "page_progress", "page_progress_compact",
    "page_number", "chapter_page_progress_cn", "progress_combo",
    "time_left_chapter", "time_left_book", "book_title_page_progress_cn", "custom_text",
}
Config.STATUS_PRESETS = {
    "minimal", "modern", "classic", "wechat_reading", "fanqie", "classic_folio",
    "kobo_split", "vertical_classic", "custom",
}
Config.STATUS_DIVIDERS = {
    "none", "solid", "dashed", "dots_small", "progress_bar",
}

-- Numeric bounds shared by normalize(), PresetCodec, and spin widgets.
Config.STATUS_FONT_MIN = 8
Config.STATUS_FONT_MAX = 28
Config.STATUS_DIVIDER_THICKNESS_MAX = 3
Config.STATUS_OFFSET_MAX = 60
Config.STATUS_PADDING_MAX = 30

-- Font color SSOT (shared by body_color, dialogue_style, css_templates, preset_codec, tweak_menus).
-- Vivid, well-separated reading palette tuned for colour e-ink panels while
-- keeping enough contrast for comfortable long-form reading on white paper.
Config.FONT_COLOR_PRESETS = {
    { id = "default",  hex = nil,       label = "Default" },
    { id = "black",    hex = "#000000", label = "Pure black" },
    { id = "dark",     hex = "#3D3D3D", label = "Dark gray" },
    { id = "medium",   hex = "#6E6E6E", label = "Medium gray" },
    { id = "light",    hex = "#9A9A9A", label = "Light gray" },
    { id = "ink_blue", hex = "#1E5AA8", label = "Ink blue" },
    { id = "indigo",   hex = "#4B3F9E", label = "Indigo" },
    { id = "slate",    hex = "#2E7D9A", label = "Slate blue" },
    { id = "forest",   hex = "#2E8B57", label = "Forest green" },
    { id = "teal",     hex = "#0E8F86", label = "Deep teal" },
    { id = "sepia",    hex = "#8B5A2B", label = "Warm sepia" },
    { id = "ochre",    hex = "#C58A1A", label = "Warm ochre" },
    { id = "burgundy", hex = "#A62B4F", label = "Burgundy" },
    { id = "crimson",  hex = "#D13B30", label = "Crimson" },
    { id = "plum",     hex = "#8E44AD", label = "Deep plum" },
}

Config.FONT_COLOR_IDS = {}
Config.FONT_COLOR_HEX = {}
Config.FONT_COLOR_LABELS = {}
for _, entry in ipairs(Config.FONT_COLOR_PRESETS) do
    table.insert(Config.FONT_COLOR_IDS, entry.id)
    Config.FONT_COLOR_LABELS[entry.id] = entry.label
    if entry.hex then
        Config.FONT_COLOR_HEX[entry.id] = entry.hex
    end
end
Config.FONT_COLOR_SET = toSet(Config.FONT_COLOR_IDS)

-- Dialogue background tint color SSOT (tuned for colour e-ink highlighter look).
Config.TINT_COLOR_PRESETS = {
    { id = "gray",   hex = nil,       label = "Default gray" },
    { id = "yellow", hex = "#F2C94C", label = "Warm yellow" },
    { id = "amber",  hex = "#F2994A", label = "Amber orange" },
    { id = "green",  hex = "#4CAF50", label = "Mint green" },
    { id = "teal",   hex = "#26A69A", label = "Soft teal" },
    { id = "blue",   hex = "#3B82F6", label = "Sky blue" },
    { id = "indigo", hex = "#6366F1", label = "Soft indigo" },
    { id = "pink",   hex = "#EC4899", label = "Blush pink" },
    { id = "red",    hex = "#E55353", label = "Coral red" },
    { id = "purple", hex = "#9B51E0", label = "Lavender" },
    { id = "sepia",  hex = "#C49A6C", label = "Parchment" },
}
Config.TINT_COLOR_IDS = {}
Config.TINT_COLOR_HEX = {}
Config.TINT_COLOR_LABELS = {}
for _, entry in ipairs(Config.TINT_COLOR_PRESETS) do
    table.insert(Config.TINT_COLOR_IDS, entry.id)
    Config.TINT_COLOR_LABELS[entry.id] = entry.label
    if entry.hex then
        Config.TINT_COLOR_HEX[entry.id] = entry.hex
    end
end
Config.TINT_COLOR_SET = toSet(Config.TINT_COLOR_IDS)

Config.TINT_ALPHA = {
    gray  = { light = 0.08, medium = 0.16, strong = 0.25 },
    color = { light = 0.16, medium = 0.28, strong = 0.42 },
}
Config.TINT_HEIGHT_MIN = 20
Config.TINT_HEIGHT_MAX = 120
Config.TINT_HEIGHT_DEFAULT = 100

-- Vertical typesetting SSOT.
Config.VERTICAL_LINE_SIDES = { "left", "right" }
Config.VERTICAL_PARAGRAPH_MODES = { "flow", "column" }
Config.VERTICAL_HEADING_STYLES = { "modern", "classic" }
Config.VERTICAL_RULE_STYLES = { "none", "columns", "single", "left_right_double", "double" }
Config.UNDERLINE_MODES = { "every_line", "single" }
Config.UNDERLINE_EXTENTS = { "text", "full" }
Config.UNDERLINE_POSITIONS = { "auto", "bottom", "top", "left", "right" }
-- Built-in vertical presets are full first-class presets: they own their own
-- typography, margins, colors, status bars and vertical layout instead of
-- layering vertical_layout on top of whatever horizontal preset was active.
Config.VERTICAL_PRESET_ORDER = { "classic" }
Config.VERTICAL_PRESETS = {
    classic = {
        underline = "none",
        line_thickness = "1.5px",
        dash_pattern = "normal",
        underline_mode = "every_line",
        underline_extent = "text",
        underline_gap = 0,
        underline_position = "auto",
        tweaks = {},
        tweak_params = {},
        skip_headings = true,
        skip_blockquotes = true,
        koreader_settings = {
            font_face = "Noto Serif CJK SC",
            copt_font_size = 20,
            copt_line_spacing = 145,
            copt_h_page_margins = { 12, 12 },
            copt_t_page_margin = 34,
            copt_b_page_margin = 34,
            copt_sync_t_b_page_margins = 1,
        },
        custom_header = {
            enabled = true,
            preset = "vertical_classic",
            left = "none",
            center = "chapter_title",
            right = "none",
            font_size = 11,
            font_bold = false,
            divider_style = "none",
            divider_position = "auto",
            top_offset = 12,
            hide_on_chapter_start = false,
            margin_inset = false,
        },
        custom_footer = {
            enabled = true,
            preset = "vertical_classic",
            left = "none",
            center = "book_title_page_progress_cn",
            right = "none",
            font_size = 11,
            font_bold = false,
            divider_style = "none",
            divider_position = "auto",
            bottom_offset = 12,
            hide_on_chapter_start = false,
            margin_inset = false,
        },
        vertical_layout = {
            enabled = true,
            highlight_support = true,
            underline_side = "left",
            first_line_indent = 2,
            paragraph_mode = "flow",
            column_spacing = 0,
            char_spacing = 112,
            heading_style = "classic",
            rule_style = "left_right_double",
            frame_thickness = 1,
            frame_padding = 6,
            rtl_page_turn = true,
        },
    },
}

-- Shared geometry for the vertical-mode side status bars (header on the right
-- edge, footer on the left edge). Used by both StatusBarHelper and the vertical
-- page layout so the reserved margin always matches the painted column.
Config.STATUS_SIDE_GAP = 10
function Config.statusBarSideMetrics(bar, role, scale_fn)
    if type(bar) ~= "table" or bar.enabled ~= true then return nil end
    local scale = scale_fn or function(value) return value end
    local font_size = tonumber(bar.font_size) or (role == "footer" and 12 or 13)
    local face_px = math.max(1, scale(font_size))
    local col_w = math.max(8, math.floor(face_px * 1.05))
    local offset_key = (role == "footer") and "bottom_offset" or "top_offset"
    local offset = scale(tonumber(bar[offset_key]) or 12)
    local gap = scale(Config.STATUS_SIDE_GAP)
    local extra_divider = 0
    local div_style = bar.divider_style
    if type(div_style) == "string" then
        div_style = Config.STATUS_DIVIDER_ALIASES[div_style] or div_style
    end
    if type(div_style) == "string" and div_style ~= "" and div_style ~= "none" then
        local outer_side = (role == "header" and bar.divider_position == "above")
            or (role == "footer" and bar.divider_position == "below")
        if not outer_side then
            local pad_key = (role == "footer") and "padding_top" or "padding_bottom"
            local div_gap = scale(tonumber(bar[pad_key]) or 6)
            local div_th = math.max(1, scale(tonumber(bar.divider_thickness) or 1))
            extra_divider = div_gap + div_th
        end
    end
    return {
        face_px = face_px,
        col_w = col_w,
        char_step = math.max(8, math.floor(face_px * 1.15)),
        offset = offset,
        gap = gap,
        reserve = offset + col_w + extra_divider + gap,
    }
end

-- Legacy aliases so saved configs and older .typefolio.json presets migrate cleanly.
Config.STATUS_SLOT_ALIASES = {
    chapter = "chapter_title",
    clock_battery = "time_battery",
    battery_time = "time_battery",
    progress_percent = "reading_percent",
    pages_left_in_chapter = "time_left_chapter",
    pages_left_chapter = "time_left_chapter",
    page_progress_cn = "page_progress",
    progress_combo_cn = "progress_combo",
    time_left_book_pages = "time_left_book",
}
Config.STATUS_PRESET_ALIASES = {
    reading = "classic",
    ireader = "classic",
    hanvon = "modern",
    minimal_pages = "minimal",
    modern_full = "modern",
}
Config.STATUS_DIVIDER_ALIASES = {
    custom = "solid",
    dots_big = "dots_small",
    vertical_bar = "dashed",
    bars = "dashed",
    slash = "dashed",
    slashes = "dashed",
    double_slash = "dashed",
    double_slashes = "dashed",
}
Config.UNDERLINE_ALIASES = {
    all_lines_dashed_compat = { underline = "all_lines", dash_pattern = "normal" },
    all_lines_dashed = { underline = "all_lines", dash_pattern = "normal" },
    all_lines_solid = { underline = "all_lines", dash_pattern = "solid" },
    all_lines_dotted = { underline = "all_lines", dash_pattern = "dense" },
    thick_lines = { underline = "all_lines", dash_pattern = "solid", line_thickness = "2.5px" },
    para_dashed = { underline = "all_lines", dash_pattern = "normal" },
    para_dotted = { underline = "all_lines", dash_pattern = "dense" },
    para = { underline = "all_lines" },
    em_only = { underline = "none" },
    marker = { underline = "none" },
}

local UNDERLINE_SET = toSet({ "none", "all_lines" })
local DASH_PATTERN_SET = toSet({ "solid", "normal", "dense" })
local UNDERLINE_MODE_SET = toSet(Config.UNDERLINE_MODES)
local UNDERLINE_EXTENT_SET = toSet(Config.UNDERLINE_EXTENTS)
local UNDERLINE_POSITION_SET = toSet(Config.UNDERLINE_POSITIONS)
local STATUS_SLOT_SET = toSet(Config.STATUS_SLOTS)
local STATUS_PRESET_SET = toSet(Config.STATUS_PRESETS)
local STATUS_DIVIDER_SET = toSet(Config.STATUS_DIVIDERS)
local DIVIDER_POSITION_SET = toSet({ "auto", "above", "below" })
local VERTICAL_LINE_SIDE_SET = toSet(Config.VERTICAL_LINE_SIDES)
local VERTICAL_PARAGRAPH_MODE_SET = toSet(Config.VERTICAL_PARAGRAPH_MODES)
local VERTICAL_HEADING_STYLE_SET = toSet(Config.VERTICAL_HEADING_STYLES)
local VERTICAL_RULE_STYLE_SET = toSet(Config.VERTICAL_RULE_STYLES)

local VERTICAL_LAYOUT_DEFAULTS = {
    enabled = false,
    highlight_support = true,
    underline_side = "left",
    first_line_indent = 2,
    paragraph_mode = "flow",
    column_spacing = 0,
    char_spacing = 112,
    heading_style = "modern",
    rule_style = "none",
    frame_thickness = 1,
    frame_padding = 3,
    rtl_page_turn = true,
}

local CUSTOM_HEADER_DEFAULTS = {
    enabled = false,
    preset = "modern",
    left = "chapter_title",
    center = "none",
    right = "time_battery",
    custom_text = "",
    font_size = 13,
    font_bold = false,
    divider_style = "solid",
    divider_position = "auto",
    divider_thickness = 1,
    top_offset = 12,
    padding_bottom = 6,
    hide_on_chapter_start = false,
    chapter_ticks = true,
    margin_inset = true,
    page_number_title_line = false,
}

local CUSTOM_FOOTER_DEFAULTS = {
    enabled = false,
    preset = "modern",
    left = "time_left_chapter",
    center = "none",
    right = "reading_percent",
    custom_text = "",
    font_size = 12,
    font_bold = false,
    divider_style = "none",
    divider_position = "auto",
    divider_thickness = 1,
    bottom_offset = 12,
    padding_top = 6,
    hide_on_chapter_start = false,
    chapter_ticks = true,
    margin_inset = true,
}

local function clone(value, seen)
    if type(value) ~= "table" then return value end
    seen = seen or {}
    if seen[value] then return seen[value] end
    local copy = {}
    seen[value] = copy
    for key, child in pairs(value) do
        copy[clone(key, seen)] = clone(child, seen)
    end
    return copy
end

local function booleanOr(value, default)
    if type(value) == "boolean" then return value end
    return default
end

local function dividerThicknessOr(value, default)
    if type(value) ~= "number" or value % 1 ~= 0 or value < 1 then return default end
    return math.min(value, Config.STATUS_DIVIDER_THICKNESS_MAX)
end

local function canonical(value, aliases)
    if type(value) ~= "string" then return value end
    return aliases[value] or value
end

-- Sanitizes a user/imported font-family name before it reaches CSS.
function Config.sanitizeFontFamily(value)
    if type(value) ~= "string" then return "" end
    local trimmed = value:gsub("^%s+", ""):gsub("%s+$", "")
    if trimmed == "" or #trimmed > 120 then return "" end
    if trimmed:find("[%c;{}\"'\\:<>]") then return "" end
    return trimmed
end

-- Normalizes #RGB / RGB / #RRGGBB / RRGGBB hex color strings to uppercase "#RRGGBB", or nil.
function Config.normalizeHexColor(value)
    if type(value) ~= "string" then return nil end
    local trimmed = value:gsub("^%s+", ""):gsub("%s+$", "")
    local hex = trimmed:match("^#?([0-9a-fA-F]+)$")
    if not hex then return nil end
    if #hex == 3 then
        local r, g, b = hex:sub(1, 1), hex:sub(2, 2), hex:sub(3, 3)
        hex = r .. r .. g .. g .. b .. b
    elseif #hex ~= 6 then
        return nil
    end
    return "#" .. hex:upper()
end

function Config.normalizeFontColor(value)
    if type(value) ~= "string" then return "default" end
    if Config.FONT_COLOR_SET[value] then return value end
    return Config.normalizeHexColor(value) or "default"
end

function Config.resolveFontColorHex(value)
    if type(value) ~= "string" or value == "" or value == "default" then return nil end
    if Config.FONT_COLOR_HEX[value] then return Config.FONT_COLOR_HEX[value] end
    return Config.normalizeHexColor(value)
end

function Config.isValidFontColor(value)
    if type(value) ~= "string" then return false end
    if Config.FONT_COLOR_SET[value] then return true end
    return Config.normalizeHexColor(value) ~= nil
end

function Config.normalizeTintColor(value)
    if type(value) ~= "string" or value == "" or value == "default" or value == "gray" then
        return "gray"
    end
    if Config.TINT_COLOR_SET[value] then return value end
    return Config.normalizeHexColor(value) or "gray"
end

function Config.isValidTintColor(value)
    if type(value) ~= "string" then return false end
    if value == "default" or Config.TINT_COLOR_SET[value] then return true end
    return Config.normalizeHexColor(value) ~= nil
end

function Config.resolveTintColorHex(value)
    if type(value) ~= "string" or value == "" or value == "default" or value == "gray" then
        return nil
    end
    if Config.TINT_COLOR_HEX[value] then return Config.TINT_COLOR_HEX[value] end
    return Config.normalizeHexColor(value)
end

function Config.resolveTintColorRGB(value)
    local hex = Config.resolveTintColorHex(value)
    if not hex then return nil end
    local r = tonumber(hex:sub(2, 3), 16)
    local g = tonumber(hex:sub(4, 5), 16)
    local b = tonumber(hex:sub(6, 7), 16)
    if not (r and g and b) then return nil end
    return r, g, b
end

function Config.resolveTintAlpha(tint_color, tint_level)
    local r = Config.resolveTintColorRGB(tint_color)
    local bucket = r and Config.TINT_ALPHA.color or Config.TINT_ALPHA.gray
    return bucket[tint_level] or bucket.light
end

function Config.resolveTintCss(tint_color, tint_level)
    local alpha = Config.resolveTintAlpha(tint_color, tint_level)
    local r, g, b = Config.resolveTintColorRGB(tint_color)
    if not r then
        return string.format("rgba(0, 0, 0, %.2f)", alpha)
    end
    return string.format("rgba(%d, %d, %d, %.2f)", r, g, b, alpha)
end

function Config.resolveTintBlendedHex(tint_color, tint_level)
    local alpha = Config.resolveTintAlpha(tint_color, tint_level)
    local r, g, b = Config.resolveTintColorRGB(tint_color)
    if not r then
        r, g, b = 0, 0, 0
    end
    local br = math.floor(r * alpha + 255 * (1 - alpha) + 0.5)
    local bg = math.floor(g * alpha + 255 * (1 - alpha) + 0.5)
    local bb = math.floor(b * alpha + 255 * (1 - alpha) + 0.5)
    return string.format("#%02X%02X%02X", br, bg, bb)
end

function Config.normalizeTintHeight(value)
    local num = tonumber(value)
    if not num or num ~= num then
        return Config.TINT_HEIGHT_DEFAULT
    end
    local rounded = math.floor(num + 0.5)
    if rounded < Config.TINT_HEIGHT_MIN then return Config.TINT_HEIGHT_MIN end
    if rounded > Config.TINT_HEIGHT_MAX then return Config.TINT_HEIGHT_MAX end
    return rounded
end

function Config.defaults()
    return {
        schema_version = Config.SCHEMA_VERSION,
        underline = "none",
        line_thickness = "1.5px",
        dash_pattern = "normal",
        underline_mode = "every_line",
        underline_extent = "text",
        underline_gap = 0,
        underline_position = "auto",
        tweaks = {},
        tweak_params = {},
        skip_headings = true,
        skip_blockquotes = true,
        vertical_layout = clone(VERTICAL_LAYOUT_DEFAULTS),
        custom_header = clone(CUSTOM_HEADER_DEFAULTS),
        custom_footer = clone(CUSTOM_FOOTER_DEFAULTS),
        koreader_settings = {},
    }
end

function Config.clone(value)
    return clone(value)
end

local function normalizeBar(source, defaults, is_footer)
    source = type(source) == "table" and source or {}
    local bar = {}
    for key, default in pairs(defaults) do
        local val = source[key]
        bar[key] = val == nil and default or val
    end
    bar.enabled = booleanOr(bar.enabled, false)
    bar.preset = canonical(bar.preset, Config.STATUS_PRESET_ALIASES)
    bar.preset = STATUS_PRESET_SET[bar.preset] and bar.preset or defaults.preset
    bar.left = canonical(bar.left, Config.STATUS_SLOT_ALIASES)
    bar.center = canonical(bar.center, Config.STATUS_SLOT_ALIASES)
    bar.right = canonical(bar.right, Config.STATUS_SLOT_ALIASES)
    bar.left = STATUS_SLOT_SET[bar.left] and bar.left or defaults.left
    bar.center = STATUS_SLOT_SET[bar.center] and bar.center or defaults.center
    bar.right = STATUS_SLOT_SET[bar.right] and bar.right or defaults.right
    bar.custom_text = type(bar.custom_text) == "string" and bar.custom_text or ""
    bar.font_size = (type(bar.font_size) == "number"
        and bar.font_size >= Config.STATUS_FONT_MIN and bar.font_size <= Config.STATUS_FONT_MAX)
        and bar.font_size or defaults.font_size
    bar.font_bold = booleanOr(bar.font_bold, false)
    bar.divider_style = canonical(bar.divider_style, Config.STATUS_DIVIDER_ALIASES)
    bar.divider_style = STATUS_DIVIDER_SET[bar.divider_style] and bar.divider_style or defaults.divider_style
    bar.divider_position = DIVIDER_POSITION_SET[bar.divider_position]
        and bar.divider_position or "auto"
    if is_footer and bar.preset == "classic_folio" and bar.divider_style == "progress_bar"
            and bar.divider_position == "auto" then
        bar.divider_position = "below"
    end
    bar.divider_thickness = dividerThicknessOr(bar.divider_thickness, 1)
    if is_footer then
        bar.bottom_offset = (type(bar.bottom_offset) == "number" and bar.bottom_offset >= 0
            and bar.bottom_offset <= Config.STATUS_OFFSET_MAX)
            and bar.bottom_offset or 12
        bar.padding_top = (type(bar.padding_top) == "number" and bar.padding_top >= 0
            and bar.padding_top <= Config.STATUS_PADDING_MAX)
            and bar.padding_top or 6
    else
        bar.top_offset = (type(bar.top_offset) == "number" and bar.top_offset >= 0
            and bar.top_offset <= Config.STATUS_OFFSET_MAX)
            and bar.top_offset or 12
        bar.padding_bottom = (type(bar.padding_bottom) == "number" and bar.padding_bottom >= 0
            and bar.padding_bottom <= Config.STATUS_PADDING_MAX)
            and bar.padding_bottom or 6
    end
    bar.hide_on_chapter_start = booleanOr(bar.hide_on_chapter_start, false)
    bar.chapter_ticks = booleanOr(bar.chapter_ticks, true)
    bar.margin_inset = booleanOr(bar.margin_inset, true)
    if not is_footer then
        bar.page_number_title_line = booleanOr(bar.page_number_title_line, false)
    end
    return bar
end

function Config.normalize(value)
    local config = type(value) == "table" and clone(value) or Config.defaults()
    config.koreader_settings = type(config.koreader_settings) == "table"
        and clone(config.koreader_settings) or {}
    config.underline = type(config.underline) == "string" and config.underline or "none"
    config.line_thickness = type(config.line_thickness) == "string"
        and config.line_thickness or "1.5px"
    config.dash_pattern = type(config.dash_pattern) == "string"
        and config.dash_pattern or "normal"

    local alias = Config.UNDERLINE_ALIASES[config.underline]
    if alias then
        config.underline = alias.underline
        if alias.dash_pattern then config.dash_pattern = alias.dash_pattern end
        if alias.line_thickness then config.line_thickness = alias.line_thickness end
    end
    if config.dash_pattern == "thick" then
        config.dash_pattern = "solid"
        if config.line_thickness == "1.5px" then
            config.line_thickness = "2.5px"
        end
    end
    if not UNDERLINE_SET[config.underline] then config.underline = "none" end
    if not DASH_PATTERN_SET[config.dash_pattern] then config.dash_pattern = "normal" end
    config.underline_mode = UNDERLINE_MODE_SET[config.underline_mode] and config.underline_mode or "every_line"
    config.underline_extent = UNDERLINE_EXTENT_SET[config.underline_extent] and config.underline_extent or "text"
    local underline_gap = tonumber(config.underline_gap)
    config.underline_gap = (underline_gap and underline_gap >= 0 and underline_gap <= 40)
        and underline_gap or 0
    config.underline_position = UNDERLINE_POSITION_SET[config.underline_position]
        and config.underline_position or "auto"

    config.tweaks = type(config.tweaks) == "table" and config.tweaks or {}
    config.tweak_params = type(config.tweak_params) == "table" and config.tweak_params or {}
    for _, dead_tweak in ipairs({ "custom_hr_dashed", "body_bold", "body_italic", "pure_black" }) do
        config.tweaks[dead_tweak] = nil
        config.tweak_params[dead_tweak] = nil
    end

    -- Migrate renamed blockquote params (bar_thickness -> bar, bg_tint -> tint).
    local bq_params = config.tweak_params.blockquote_box
    if type(bq_params) == "table" then
        if bq_params.bar == nil and bq_params.bar_thickness ~= nil then
            bq_params.bar = bq_params.bar_thickness
        end
        bq_params.bar_thickness = nil
        if bq_params.tint == nil and bq_params.bg_tint ~= nil then
            bq_params.tint = bq_params.bg_tint
        end
        bq_params.bg_tint = nil
    end
    local dlg_params = config.tweak_params.dialogue_style
    if type(dlg_params) == "table" then
        if dlg_params.font_family ~= nil then
            dlg_params.font_family = Config.sanitizeFontFamily(dlg_params.font_family)
        end
        if dlg_params.font_color ~= nil then
            dlg_params.font_color = Config.normalizeFontColor(dlg_params.font_color)
        end
        if dlg_params.tint_color ~= nil then
            dlg_params.tint_color = Config.normalizeTintColor(dlg_params.tint_color)
        end
        if dlg_params.tint_height ~= nil then
            dlg_params.tint_height = Config.normalizeTintHeight(dlg_params.tint_height)
        end
    end
    local body_params = config.tweak_params.body_color
    if type(body_params) == "table" then
        body_params.font_color = Config.normalizeFontColor(body_params.font_color)
        body_params.include_headings = booleanOr(body_params.include_headings, false)
    end
    local indent_params = config.tweak_params.first_line_indent
    if type(indent_params) == "table" then
        local indent = indent_params.indent
        if indent ~= "none" and indent ~= "1em" and indent ~= "2em" then
            indent_params.indent = "keep"
        end
    end

    config.skip_headings = booleanOr(config.skip_headings, true)
    config.skip_blockquotes = booleanOr(config.skip_blockquotes, true)

    -- Drop removed v3.x subsystems.
    config.folio_scene = nil
    config.awareness = nil
    config.semantic_drawing = nil
    config.dialogue_painter = nil
    config.emphasis_painter = nil

    local vl_source = type(config.vertical_layout) == "table" and config.vertical_layout or {}
    config.vertical_layout = {}
    for key, default in pairs(VERTICAL_LAYOUT_DEFAULTS) do
        local val = vl_source[key]
        config.vertical_layout[key] = val == nil and default or val
    end
    local vl = config.vertical_layout
    vl.enabled = booleanOr(vl.enabled, false)
    vl.highlight_support = booleanOr(vl.highlight_support, true)
    vl.underline_side = VERTICAL_LINE_SIDE_SET[vl.underline_side] and vl.underline_side or "left"
    local indent = tonumber(vl.first_line_indent)
    vl.first_line_indent = (indent and indent == math.floor(indent) and indent >= 0 and indent <= 2)
        and indent or 2
    vl.paragraph_mode = VERTICAL_PARAGRAPH_MODE_SET[vl.paragraph_mode] and vl.paragraph_mode or "flow"
    local column = tonumber(vl.column_spacing)
    vl.column_spacing = (column and column >= 0 and column <= 200) and column or 0
    local char = tonumber(vl.char_spacing)
    vl.char_spacing = (char and char >= 100 and char <= 140) and char or 112
    vl.heading_style = VERTICAL_HEADING_STYLE_SET[vl.heading_style] and vl.heading_style or "modern"
    vl.rule_style = VERTICAL_RULE_STYLE_SET[vl.rule_style] and vl.rule_style or "none"
    local frame_thickness = tonumber(vl.frame_thickness)
    vl.frame_thickness = (frame_thickness and frame_thickness == math.floor(frame_thickness)
        and frame_thickness >= 1 and frame_thickness <= 6) and frame_thickness or 1
    local frame_padding = tonumber(vl.frame_padding)
    vl.frame_padding = (frame_padding and frame_padding >= 0 and frame_padding <= 30)
        and frame_padding or 3
    vl.rtl_page_turn = booleanOr(vl.rtl_page_turn, true)
    config.custom_header = normalizeBar(config.custom_header, CUSTOM_HEADER_DEFAULTS, false)
    config.custom_footer = normalizeBar(config.custom_footer, CUSTOM_FOOTER_DEFAULTS, true)
    config.schema_version = Config.SCHEMA_VERSION
    return config
end

return Config
