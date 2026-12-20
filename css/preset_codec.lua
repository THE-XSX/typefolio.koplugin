-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

local item_path = debug.getinfo(1, "S").source:sub(2)
local PLUGIN_ROOT = item_path:match("(.*[/\\]typefolio%.koplugin[/\\])")
    or item_path:match("^(.*)css[/\\]") or item_path:match("(.*[/\\])")
    or "plugins/typefolio.koplugin/"
local ModuleLoader = dofile(PLUGIN_ROOT .. "core/module_loader.lua")
local Config = ModuleLoader.load(PLUGIN_ROOT, "core/config.lua")

local PresetCodec = {
    FORMAT = "typefolio-preset",
    FORMAT_VERSION = 1,
}

local function validName(value)
    return type(value) == "string" and value:match("%S") ~= nil and #value <= 120
end

local function oneOf(value, allowed)
    for _, candidate in ipairs(allowed) do
        if value == candidate then return true end
    end
    return false
end

local function onlyKeys(value, allowed, label)
    for key in pairs(value) do
        if not allowed[key] then return nil, "unknown " .. label .. ": " .. tostring(key) end
    end
    return true
end

local function validateVerticalLayout(value)
    if value == nil then return true end
    if type(value) ~= "table" then return nil, "vertical_layout must be an object" end
    local ok, err = onlyKeys(value, {
        enabled = true, mode = true, highlight_support = true,
        underline_side = true, rtl_page_turn = true,
        vertical_font = true, native_line_height = true,
        first_line_indent = true, column_spacing = true, char_spacing = true,
        paragraph_mode = true, heading_style = true, rule_style = true,
        frame_thickness = true, frame_padding = true,
    }, "vertical layout field")
    if not ok then return nil, err end
    for _, name in ipairs({ "enabled", "highlight_support", "rtl_page_turn" }) do
        if value[name] ~= nil and type(value[name]) ~= "boolean" then
            return nil, "vertical_layout." .. name .. " must be a boolean"
        end
    end
    if value.first_line_indent ~= nil then
        local indent = value.first_line_indent
        if type(indent) ~= "number" or indent ~= indent
                or indent < 0 or indent > 2 or indent % 1 ~= 0 then
            return nil, "vertical_layout.first_line_indent is out of range"
        end
    end
    if value.column_spacing ~= nil then
        local spacing = value.column_spacing
        if type(spacing) ~= "number" or spacing ~= spacing
                or spacing < 0 or spacing > 200 then
            return nil, "vertical_layout.column_spacing is out of range"
        end
    end
    if value.char_spacing ~= nil then
        local spacing = value.char_spacing
        if type(spacing) ~= "number" or spacing ~= spacing
                or spacing < 100 or spacing > 140 then
            return nil, "vertical_layout.char_spacing is out of range"
        end
    end
    if value.mode ~= nil and not oneOf(value.mode, { "canvas", "rotated", "native_css" }) then
        return nil, "vertical_layout.mode has an unsupported value"
    end
    if value.paragraph_mode ~= nil and not oneOf(value.paragraph_mode, Config.VERTICAL_PARAGRAPH_MODES) then
        return nil, "vertical_layout.paragraph_mode has an unsupported value"
    end
    if value.heading_style ~= nil and not oneOf(value.heading_style, Config.VERTICAL_HEADING_STYLES) then
        return nil, "vertical_layout.heading_style has an unsupported value"
    end
    if value.rule_style ~= nil and not oneOf(value.rule_style, Config.VERTICAL_RULE_STYLES) then
        return nil, "vertical_layout.rule_style has an unsupported value"
    end
    if value.frame_thickness ~= nil then
        local thickness = value.frame_thickness
        if type(thickness) ~= "number" or thickness ~= thickness
                or thickness < 1 or thickness > 6 or thickness % 1 ~= 0 then
            return nil, "vertical_layout.frame_thickness is out of range"
        end
    end
    if value.frame_padding ~= nil then
        local padding = value.frame_padding
        if type(padding) ~= "number" or padding ~= padding
                or padding < 0 or padding > 30 then
            return nil, "vertical_layout.frame_padding is out of range"
        end
    end
    if value.underline_side ~= nil and not oneOf(value.underline_side, Config.VERTICAL_LINE_SIDES) then
        return nil, "vertical_layout.underline_side has an unsupported value"
    end
    if value.vertical_font ~= nil then
        if type(value.vertical_font) ~= "string" or #value.vertical_font > 120 then
            return nil, "vertical_layout.vertical_font must be a string"
        end
        if value.vertical_font:match("%S") and Config.sanitizeFontFamily(value.vertical_font) == "" then
            return nil, "vertical_layout.vertical_font contains unsupported characters"
        end
    end
    if value.native_line_height ~= nil then
        local lh = value.native_line_height
        if type(lh) ~= "number" or lh ~= lh or lh < 1.2 or lh > 3.0 then
            return nil, "vertical_layout.native_line_height is out of range"
        end
    end
    return true
end

local PARAM_RULES = {
    body_color = {
        font_color = "font_color",
        include_headings = "boolean",
    },
    dialogue_style = {
        tint = "boolean",
        tint_level = { "light", "medium", "strong" },
        tint_color = "tint_color",
        tint_height = { min = Config.TINT_HEIGHT_MIN, max = Config.TINT_HEIGHT_MAX },
        font_color = "font_color",
        bold = "boolean",
        italic = "boolean",
        font_family = "font_family",
    },
    chapter_pagebreak = {
        include_centered = "boolean",
    },
    header_border = {
        border = { "both", "bottom", "top", "left", "none" },
        line_style = { "solid", "dashed", "dotted" },
        thickness = { min = 1, max = 5 },
        centered = "boolean",
        include_centered = "boolean",
        bold = "boolean",
        title_size = { "keep", "1.0", "1.1", "1.2", "1.3", "1.4" },
        title_spacing = { "keep", "compact", "normal", "airy" },
    },
    paragraph_spacing = {
        gap = { min = 0, max = 1.5, fractional = true },
    },
    first_line_indent = {
        indent = { "keep", "none", "1em", "2em" },
    },
    text_align = {
        align = { "keep", "left", "justify" },
    },
    blockquote_box = {
        bar = { min = 0, max = 10 },
        tint = { "none", "light", "medium" },
        italic = "boolean",
    },
    drop_caps = {
        scale = { min = 1.5, max = 3.5, fractional = true },
        bold = "boolean",
    },
    pure_black = {},
    body_bold = {},
    body_italic = {},
}

local function validateParams(config)
    for key, enabled in pairs(config.tweaks) do
        if PARAM_RULES[key] == nil then return nil, "unknown effect: " .. tostring(key) end
        if type(enabled) ~= "boolean" then return nil, "effect flags must be booleans" end
    end
    for effect, params in pairs(config.tweak_params) do
        local rules = PARAM_RULES[effect]
        if rules == nil then return nil, "unknown effect parameters: " .. tostring(effect) end
        if type(params) ~= "table" then return nil, "effect parameters must be objects" end
        for name, value in pairs(params) do
            local rule = rules[name]
            if rule == nil then return nil, "unknown parameter: " .. tostring(name) end
            if rule == "boolean" then
                if type(value) ~= "boolean" then return nil, name .. " must be a boolean" end
            elseif rule == "font_family" then
                if type(value) ~= "string" or #value > 120 then
                    return nil, name .. " must be a string"
                end
                if value:match("%S") and Config.sanitizeFontFamily(value) == "" then
                    return nil, name .. " contains unsupported characters"
                end
            elseif rule == "font_color" then
                if type(value) ~= "string" or not Config.isValidFontColor(value) then
                    return nil, name .. " has an unsupported value"
                end
            elseif rule == "tint_color" then
                if type(value) ~= "string" or not Config.isValidTintColor(value) then
                    return nil, name .. " has an unsupported value"
                end
            elseif rule.min then
                if type(value) ~= "number" or value ~= value
                    or value < rule.min or value > rule.max then
                    return nil, name .. " is out of range"
                end
                if not rule.fractional and value % 1 ~= 0 then
                    return nil, name .. " must be a whole number"
                end
            elseif not oneOf(value, rule) then
                return nil, name .. " has an unsupported value"
            end
        end
    end
    return true
end

local function fieldSet(defaults)
    local set = {}
    for key in pairs(defaults) do set[key] = true end
    -- Accept legacy status bar fields from pre-v3.6.0 exported presets; Config.normalize strips them.
    set.divider_custom_char = true
    set.facing_pages = true
    set.font_italic = true
    return set
end

local BAR_DEFAULTS = Config.defaults()
local HEADER_FIELDS = fieldSet(BAR_DEFAULTS.custom_header)
local FOOTER_FIELDS = fieldSet(BAR_DEFAULTS.custom_footer)

local function canonicalBarId(id, aliases)
    if type(id) ~= "string" then return id end
    return aliases[id] or id
end

local function validateBar(value, fields, label)
    if value == nil then return true end
    if type(value) ~= "table" then return nil, label .. " must be an object" end
    local ok, err = onlyKeys(value, fields, label .. " field")
    if not ok then return nil, err end
    if value.enabled ~= nil and type(value.enabled) ~= "boolean" then
        return nil, "enabled must be a boolean"
    end
    if value.preset ~= nil
            and not oneOf(canonicalBarId(value.preset, Config.STATUS_PRESET_ALIASES),
                Config.STATUS_PRESETS) then
        return nil, "preset has an unsupported value"
    end
    for _, slot in ipairs({ "left", "center", "right" }) do
        if value[slot] ~= nil
                and not oneOf(canonicalBarId(value[slot], Config.STATUS_SLOT_ALIASES),
                    Config.STATUS_SLOTS) then
            return nil, slot .. " has an unsupported value"
        end
    end
    if value.divider_style ~= nil
            and not oneOf(canonicalBarId(value.divider_style, Config.STATUS_DIVIDER_ALIASES),
                Config.STATUS_DIVIDERS) then
        return nil, "divider_style has an unsupported value"
    end
    if value.divider_position ~= nil
            and not oneOf(value.divider_position, { "auto", "above", "below" }) then
        return nil, "divider_position has an unsupported value"
    end
    if value.divider_thickness ~= nil and (type(value.divider_thickness) ~= "number"
            or value.divider_thickness % 1 ~= 0 or value.divider_thickness < 1
            or value.divider_thickness > Config.STATUS_DIVIDER_THICKNESS_MAX) then
        return nil, "divider_thickness is out of range"
    end
    if value.font_size ~= nil and (type(value.font_size) ~= "number"
            or value.font_size ~= value.font_size
            or value.font_size < Config.STATUS_FONT_MIN
            or value.font_size > Config.STATUS_FONT_MAX) then
        return nil, "font_size is out of range"
    end
    for _, offset_key in ipairs({ "top_offset", "bottom_offset" }) do
        local offset = value[offset_key]
        if offset ~= nil and (type(offset) ~= "number" or offset ~= offset
                or offset < 0 or offset > Config.STATUS_OFFSET_MAX) then
            return nil, offset_key .. " is out of range"
        end
    end
    for _, pad_key in ipairs({ "padding_top", "padding_bottom" }) do
        local pad = value[pad_key]
        if pad ~= nil and (type(pad) ~= "number" or pad ~= pad
                or pad < 0 or pad > Config.STATUS_PADDING_MAX) then
            return nil, pad_key .. " is out of range"
        end
    end
    return true
end

local function validateConfig(value)
    if type(value) ~= "table" then return nil, "config must be an object" end
    -- Tolerate legacy removed sections in old exported .typefolio.json bundles; normalize() discards them.
    for _, legacy_section in ipairs({ "awareness", "semantic_drawing", "dialogue_painter", "emphasis_painter" }) do
        if value[legacy_section] ~= nil and type(value[legacy_section]) ~= "table" then
            return nil, legacy_section .. " must be an object"
        end
    end
    if value.folio_scene ~= nil and type(value.folio_scene) ~= "string" then
        return nil, "folio_scene must be a string"
    end

    local vl_ok, vl_err = validateVerticalLayout(value.vertical_layout)
    if not vl_ok then return nil, vl_err end
    local header_ok, header_err = validateBar(value.custom_header, HEADER_FIELDS, "custom header")
    if not header_ok then return nil, header_err end
    local footer_ok, footer_err = validateBar(value.custom_footer, FOOTER_FIELDS, "custom footer")
    if not footer_ok then return nil, footer_err end
    if value.underline ~= nil and type(value.underline) ~= "string" then
        return nil, "underline must be a string"
    end
    if value.line_thickness ~= nil and type(value.line_thickness) ~= "string" then
        return nil, "line_thickness must be a string"
    end
    if value.dash_pattern ~= nil and type(value.dash_pattern) ~= "string" then
        return nil, "dash_pattern must be a string"
    end
    if value.underline_mode ~= nil and not oneOf(value.underline_mode, Config.UNDERLINE_MODES) then
        return nil, "underline_mode has an unsupported value"
    end
    if value.underline_extent ~= nil and not oneOf(value.underline_extent, Config.UNDERLINE_EXTENTS) then
        return nil, "underline_extent has an unsupported value"
    end
    if value.underline_gap ~= nil then
        local gap = value.underline_gap
        if type(gap) ~= "number" or gap ~= gap or gap < 0 or gap > 40 then
            return nil, "underline_gap is out of range"
        end
    end
    if value.underline_position ~= nil
            and not oneOf(value.underline_position, Config.UNDERLINE_POSITIONS) then
        return nil, "underline_position has an unsupported value"
    end
    if value.skip_headings ~= nil and type(value.skip_headings) ~= "boolean" then
        return nil, "skip_headings must be a boolean"
    end
    if value.skip_blockquotes ~= nil and type(value.skip_blockquotes) ~= "boolean" then
        return nil, "skip_blockquotes must be a boolean"
    end
    if value.tweaks ~= nil and type(value.tweaks) ~= "table" then
        return nil, "tweaks must be an object"
    end
    if value.tweak_params ~= nil and type(value.tweak_params) ~= "table" then
        return nil, "tweak_params must be an object"
    end
    if type(value.tweak_params) == "table" then
        if type(value.tweak_params.dialogue_style) == "table" then
            local raw_ff = value.tweak_params.dialogue_style.font_family
            if raw_ff ~= nil then
                if type(raw_ff) ~= "string" or #raw_ff > 120 then
                    return nil, "font_family must be a string"
                end
                if raw_ff:match("%S") and Config.sanitizeFontFamily(raw_ff) == "" then
                    return nil, "font_family contains unsupported characters"
                end
            end
            local raw_fc = value.tweak_params.dialogue_style.font_color
            if raw_fc ~= nil and not Config.isValidFontColor(raw_fc) then
                return nil, "font_color has an unsupported value"
            end
            local raw_tc = value.tweak_params.dialogue_style.tint_color
            if raw_tc ~= nil and not Config.isValidTintColor(raw_tc) then
                return nil, "tint_color has an unsupported value"
            end
            local raw_th = value.tweak_params.dialogue_style.tint_height
            if raw_th ~= nil and (type(raw_th) ~= "number" or raw_th ~= raw_th
                    or raw_th < Config.TINT_HEIGHT_MIN or raw_th > Config.TINT_HEIGHT_MAX) then
                return nil, "tint_height is out of range"
            end
        end
        if type(value.tweak_params.body_color) == "table" then
            local raw_fc = value.tweak_params.body_color.font_color
            if raw_fc ~= nil and not Config.isValidFontColor(raw_fc) then
                return nil, "font_color has an unsupported value"
            end
        end
    end
    if value.koreader_settings ~= nil and type(value.koreader_settings) ~= "table" then
        return nil, "koreader_settings must be an object"
    end

    local config = Config.normalize(value)
    local thickness = config.line_thickness:match("^(%d+%.?%d*)px$")
    thickness = tonumber(thickness)
    if not thickness or thickness <= 0 or thickness > 20 then
        return nil, "line thickness is out of range"
    end
    local ok, err = validateParams(config)
    if not ok then return nil, err end
    return config
end

local function loadJson()
    local ok, mod = pcall(require, "rapidjson")
    if ok and type(mod) == "table" and type(mod.encode) == "function" and type(mod.decode) == "function" then
        return mod
    end
    ok, mod = pcall(require, "json")
    if ok and type(mod) == "table" and type(mod.encode) == "function" and type(mod.decode) == "function" then
        return mod
    end
    return nil, "json library unavailable"
end

function PresetCodec.bundle(name, config, plugin_version)
    assert(validName(name), "preset name is required")
    local normalized, err = validateConfig(config)
    if not normalized then
        error(err or "invalid preset config", 0)
    end
    return {
        format = PresetCodec.FORMAT,
        version = PresetCodec.FORMAT_VERSION,
        format_version = PresetCodec.FORMAT_VERSION,
        name = name,
        exported_at = os.date("!%Y-%m-%dT%H:%M:%SZ"),
        plugin_version = plugin_version,
        config = normalized,
    }
end

function PresetCodec.read(bundle)
    if type(bundle) ~= "table" then return nil, "preset must be an object" end
    if bundle.format ~= PresetCodec.FORMAT then
        return nil, "not a Typefolio preset file"
    end
    local ver = bundle.version ~= nil and bundle.version or bundle.format_version
    if ver ~= PresetCodec.FORMAT_VERSION then
        return nil, "unsupported preset version"
    end
    if not validName(bundle.name) then
        return nil, "preset name is missing"
    end
    local config, err = validateConfig(bundle.config)
    if not config then return nil, err end
    return {
        name = bundle.name,
        config = config,
        exported_at = bundle.exported_at,
        plugin_version = type(bundle.plugin_version) == "string" and bundle.plugin_version or nil,
    }
end

PresetCodec.validate = PresetCodec.read

function PresetCodec.encode(name, config, plugin_version)
    local json_mod, err = loadJson()
    if not json_mod then error(err, 0) end
    local payload = PresetCodec.bundle(name, config, plugin_version)
    local ok, encoded = pcall(json_mod.encode, payload, { pretty = true })
    if ok and type(encoded) == "string" then
        return encoded
    end
    return json_mod.encode(payload)
end

function PresetCodec.decode(text)
    if type(text) ~= "string" or text == "" then return nil, "empty preset" end
    local json_mod, err = loadJson()
    if not json_mod then return nil, err end
    local ok, value = pcall(json_mod.decode, text)
    if not ok then return nil, tostring(value) end
    return PresetCodec.read(value)
end

return PresetCodec
