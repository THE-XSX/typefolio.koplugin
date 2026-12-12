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
    "time_battery", "reading_percent", "page_progress", "progress_combo",
    "time_left_chapter", "time_left_book", "book_title_page_progress_cn", "custom_text",
}
Config.STATUS_PRESETS = {
    "minimal", "modern", "classic", "wechat_duokan", "classic_folio", "kobo_split", "custom",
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
Config.FONT_COLOR_PRESETS = {
    { id = "default",  hex = nil,       label = "Default" },
    { id = "black",    hex = "#000000", label = "Pure black" },
    { id = "dark",     hex = "#444444", label = "Dark gray" },
    { id = "medium",   hex = "#666666", label = "Medium gray" },
    { id = "light",    hex = "#888888", label = "Light gray" },
    { id = "ink_blue", hex = "#1D3557", label = "Ink blue" },
    { id = "indigo",   hex = "#2B4C7E", label = "Indigo" },
    { id = "slate",    hex = "#334E68", label = "Slate blue" },
    { id = "forest",   hex = "#1E4D3B", label = "Forest green" },
    { id = "teal",     hex = "#0F5257", label = "Deep teal" },
    { id = "sepia",    hex = "#5C3D2E", label = "Warm sepia" },
    { id = "ochre",    hex = "#8C5319", label = "Warm ochre" },
    { id = "burgundy", hex = "#7A1F2B", label = "Burgundy" },
    { id = "crimson",  hex = "#9B2226", label = "Crimson" },
    { id = "plum",     hex = "#4A2545", label = "Deep plum" },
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

-- Vertical typesetting SSOT.
Config.VERTICAL_LINE_SIDES = { "left", "right" }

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
    boox = "wechat_duokan",
    wechat_reading = "wechat_duokan",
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
local STATUS_SLOT_SET = toSet(Config.STATUS_SLOTS)
local STATUS_PRESET_SET = toSet(Config.STATUS_PRESETS)
local STATUS_DIVIDER_SET = toSet(Config.STATUS_DIVIDERS)
local DIVIDER_POSITION_SET = toSet({ "auto", "above", "below" })
local VERTICAL_LINE_SIDE_SET = toSet(Config.VERTICAL_LINE_SIDES)

local VERTICAL_LAYOUT_DEFAULTS = {
    enabled = false,
    highlight_support = true,
    underline_side = "left",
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
}

local CUSTOM_FOOTER_DEFAULTS = {
    enabled = false,
    preset = "wechat_duokan",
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

function Config.defaults()
    return {
        schema_version = Config.SCHEMA_VERSION,
        underline = "none",
        line_thickness = "1.5px",
        dash_pattern = "normal",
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
    end
    local body_params = config.tweak_params.body_color
    if type(body_params) == "table" then
        body_params.font_color = Config.normalizeFontColor(body_params.font_color)
        body_params.include_headings = booleanOr(body_params.include_headings, false)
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

    config.custom_header = normalizeBar(config.custom_header, CUSTOM_HEADER_DEFAULTS, false)
    config.custom_footer = normalizeBar(config.custom_footer, CUSTOM_FOOTER_DEFAULTS, true)
    config.schema_version = Config.SCHEMA_VERSION
    return config
end

return Config
