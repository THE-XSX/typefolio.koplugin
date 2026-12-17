-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

-- settings/vertical_layout.lua
-- Vertical typesetting settings: built-in upright vertical layout,
-- layout presets, paragraph flow, classic titles/rules, highlight & touch support.
local item_path = debug.getinfo(1, "S").source:sub(2)
local PLUGIN_ROOT = item_path:match("(.*[/\\]typefolio%.koplugin[/\\])")
    or item_path:match("(.*[/\\])settings[/\\]")
    or item_path:match("(.*[/\\])")
    or "plugins/typefolio.koplugin/"

local ModuleLoader = dofile(PLUGIN_ROOT .. "core/module_loader.lua")
local Config = ModuleLoader.load(PLUGIN_ROOT, "core/config.lua")
local SpinWidget = require("ui/widget/spinwidget")
local UIManager = require("ui/uimanager")

local VerticalLayoutSettings = {}

local SIDE_LABELS = {
    left = "Left of column",
    right = "Right of column",
}
local INDENT_LABELS = {
    [0] = "No indent",
    [1] = "One character",
    [2] = "Two characters",
}
local PARAGRAPH_LABELS = {
    flow = "Continuous flow",
    column = "New column per paragraph",
}
local HEADING_LABELS = {
    modern = "Modern heading (larger, bold, centered)",
    classic = "Classic title (same size, regular, centered)",
}
local RULE_LABELS = {
    none = "None",
    columns = "Column rules only",
    single = "Rules + single border",
    left_right_double = "Rules + left/right double border",
    double = "Rules + double border",
}
local function readConfig(ctx)
    if ctx.getReadonlyConfig then
        return ctx.getReadonlyConfig(ctx.ui)
    end
    return ctx.getConfig(ctx.ui)
end

local function getVertical(ctx)
    return readConfig(ctx).vertical_layout or Config.defaults().vertical_layout
end

local function updateVertical(ctx, key, value)
    local config = ctx.getConfig(ctx.ui)
    config.vertical_layout = config.vertical_layout or Config.defaults().vertical_layout
    config.vertical_layout[key] = value
    ctx.applyStyle(config)
end

local function isEnabled(ctx)
    return getVertical(ctx).enabled == true
end

function VerticalLayoutSettings.sideItems(ctx)
    local tr = ctx.tr
    local items = {}
    for _, side in ipairs(Config.VERTICAL_LINE_SIDES) do
        table.insert(items, {
            text = tr(SIDE_LABELS[side] or side),
            radio = true,
            keep_menu_open = true,
            enabled_func = function() return isEnabled(ctx) end,
            checked_func = function() return (getVertical(ctx).underline_side or "left") == side end,
            callback = function(touchmenu_instance)
                updateVertical(ctx, "underline_side", side)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        })
    end
    return items
end

function VerticalLayoutSettings.items(ctx)
    local tr = ctx.tr
    local T = ctx.T
    local on = function() return isEnabled(ctx) end

    local indent_items = {}
    for _, value in ipairs({ 0, 1, 2 }) do
        table.insert(indent_items, {
            text = tr(INDENT_LABELS[value]),
            radio = true,
            keep_menu_open = true,
            enabled_func = on,
            checked_func = function()
                return (tonumber(getVertical(ctx).first_line_indent) or 2) == value
            end,
            callback = function(touchmenu_instance)
                updateVertical(ctx, "first_line_indent", value)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        })
    end

    local function enumItems(key, values, labels, default)
        local items = {}
        for _, value in ipairs(values) do
            table.insert(items, {
                text = tr(labels[value] or value),
                radio = true,
                keep_menu_open = true,
                enabled_func = on,
                checked_func = function()
                    return (getVertical(ctx)[key] or default) == value
                end,
                callback = function(touchmenu_instance)
                    updateVertical(ctx, key, value)
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
            })
        end
        return items
    end

    local function spacingRow(key, title, unit, min, max, step, default, enabled_func)
        return {
            text_func = function()
                local value = tonumber(getVertical(ctx)[key]) or default
                if key == "column_spacing" and value <= 0 then
                    return T(tr("%1: %2"), tr(title), tr("Follow KOReader"))
                end
                return T(tr("%1: %2"), tr(title), tostring(value) .. unit)
            end,
            keep_menu_open = true,
            enabled_func = enabled_func or on,
            callback = function(touchmenu_instance)
                local value = tonumber(getVertical(ctx)[key]) or default
                UIManager:show(SpinWidget:new{
                    title_text = tr(title),
                    value = value,
                    value_min = min,
                    value_max = max,
                    value_step = step,
                    value_hold_step = step * 2,
                    unit = unit,
                    default_value = default,
                    ok_always_enabled = true,
                    callback = function(spin)
                        updateVertical(ctx, key, spin.value)
                        if touchmenu_instance then touchmenu_instance:updateItems() end
                    end,
                })
            end,
        }
    end

    return {
        {
            text_func = function()
                return T(tr("%1: %2"), tr("Vertical typesetting"),
                    on() and tr("Enabled") or tr("Disabled"))
            end,
            keep_menu_open = true,
            checked_func = on,
            callback = function(touchmenu_instance)
                updateVertical(ctx, "enabled", not on())
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
            separator = true,
        },
        {
            text_func = function()
                local mode = getVertical(ctx).paragraph_mode or "flow"
                return T(tr("Paragraph flow: %1"), tr(PARAGRAPH_LABELS[mode] or mode))
            end,
            enabled_func = on,
            sub_item_table = enumItems("paragraph_mode", Config.VERTICAL_PARAGRAPH_MODES,
                PARAGRAPH_LABELS, "flow"),
        },
        {
            text_func = function()
                local value = tonumber(getVertical(ctx).first_line_indent) or 2
                return T(tr("First-line indent: %1"), tr(INDENT_LABELS[value] or tostring(value)))
            end,
            enabled_func = on,
            sub_item_table = indent_items,
        },
        spacingRow("column_spacing", "Column spacing", "%", 0, 200, 5, 0),
        spacingRow("char_spacing", "Character spacing", "%", 100, 140, 1, 112),
        {
            text_func = function()
                local style = getVertical(ctx).heading_style or "modern"
                return T(tr("Heading style: %1"), tr(HEADING_LABELS[style] or style))
            end,
            enabled_func = on,
            sub_item_table = enumItems("heading_style", Config.VERTICAL_HEADING_STYLES,
                HEADING_LABELS, "modern"),
        },
        {
            text_func = function()
                local style = getVertical(ctx).rule_style or "none"
                return T(tr("Rules & border: %1"), tr(RULE_LABELS[style] or style))
            end,
            enabled_func = on,
            sub_item_table = enumItems("rule_style", Config.VERTICAL_RULE_STYLES,
                RULE_LABELS, "none"),
        },
        spacingRow("frame_thickness", "Line thickness", "px", 1, 6, 1, 1, function()
            local style = getVertical(ctx).rule_style or "none"
            return on() and style ~= "none"
        end),
        spacingRow("frame_padding", "Border gap from text", "px", 0, 30, 1, 3, function()
            local style = getVertical(ctx).rule_style or "none"
            return on() and style ~= "none" and style ~= "columns"
        end),
        {
            text = tr("Right-to-left page turn"),
            keep_menu_open = true,
            enabled_func = on,
            checked_func = function() return getVertical(ctx).rtl_page_turn ~= false end,
            callback = function(touchmenu_instance)
                updateVertical(ctx, "rtl_page_turn", getVertical(ctx).rtl_page_turn == false)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
            separator = true,
        },
        {
            text = tr("Highlight & touch support"),
            keep_menu_open = true,
            enabled_func = on,
            checked_func = function() return getVertical(ctx).highlight_support ~= false end,
            callback = function(touchmenu_instance)
                updateVertical(ctx, "highlight_support", getVertical(ctx).highlight_support == false)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        },
        {
            text_func = function()
                local side = getVertical(ctx).underline_side or "left"
                return T(tr("Underline & highlight side: %1"), tr(SIDE_LABELS[side] or side))
            end,
            enabled_func = on,
            sub_item_table_func = function() return VerticalLayoutSettings.sideItems(ctx) end,
            separator = true,
        },
        {
            text = tr("Vertical typesetting guide"),
            keep_menu_open = true,
            callback = function()
                ctx.showInfo(tr("HELP_VERTICAL_LAYOUT"))
            end,
        },
    }
end

function VerticalLayoutSettings.entryItem(ctx)
    local tr = ctx.tr
    return {
        text = tr("Vertical typesetting"),
        keep_menu_open = true,
        checked_func = function() return isEnabled(ctx) end,
        checkmark_callback = function(touchmenu_instance)
            updateVertical(ctx, "enabled", not isEnabled(ctx))
            if touchmenu_instance then touchmenu_instance:updateItems() end
        end,
        sub_item_table_func = function() return VerticalLayoutSettings.items(ctx) end,
    }
end

return VerticalLayoutSettings
