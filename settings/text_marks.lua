-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

-- settings/text_marks.lua
-- Ruled lines & underlines settings: toggle, stroke pattern, thickness, skip rules
local InputDialog = require("ui/widget/inputdialog")
local SpinWidget = require("ui/widget/spinwidget")
local UIManager = require("ui/uimanager")

local TextMarksSettings = {}

local UNDERLINE_MODE_LABELS = {
    every_line = "Every line",
    single = "Single line per page",
}
local UNDERLINE_EXTENT_LABELS = {
    text = "Follow text",
    full = "Full line",
}
local UNDERLINE_POSITION_LABELS = {
    auto = "Auto (follow layout)",
    bottom = "Below / bottom",
    top = "Above / top",
    left = "Left",
    right = "Right",
}

function TextMarksSettings.thicknessDialog(ctx, touchmenu_instance)
    local tr = ctx.tr
    local T = ctx.T
    local getConfig = ctx.getConfig
    local applyStyle = ctx.applyStyle
    local notify = ctx.notify
    local ui = ctx.ui

    local config = getConfig(ui)
    local dialog
    dialog = InputDialog:new{
        title = tr("Enter line thickness in px (e.g. 1.5)"),
        input = config.line_thickness:gsub("px", ""),
        input_type = "number",
        buttons = {{
            {
                text = tr("Cancel"),
                id = "close",
                callback = function() UIManager:close(dialog) end,
            },
            {
                text = tr("Set"),
                is_enter_default = true,
                callback = function()
                    local raw = (dialog:getInputText() or ""):gsub("%s+", ""):gsub("[pP][xX]$", "")
                    local num = tonumber(raw)
                    if not num or num <= 0 then
                        notify(tr("Enter a positive number (e.g. 1.5)"))
                        return
                    end
                    if num > 20 then num = 20 end
                    local value = (num == math.floor(num))
                        and (string.format("%.1f", num) .. "px")
                        or (string.format("%.2f", num):gsub("0+$", ""):gsub("%.$", "") .. "px")
                    config.line_thickness = value
                    applyStyle(config)
                    notify(T(tr("Thickness set to %1"), value))
                    UIManager:close(dialog)
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
            },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function TextMarksSettings.strokeItems(ctx)
    local tr = ctx.tr
    local getConfig = ctx.getConfig
    local readConfig = ctx.getReadonlyConfig or getConfig
    local applyStyle = ctx.applyStyle
    local ui = ctx.ui
    local isOn = function() return readConfig(ui).underline == "all_lines" end

    local options = {
        { key = "solid", text = tr("Smooth solid") },
        { key = "normal", text = tr("Standard dashes") },
        { key = "dense", text = tr("Dense dots") },
    }
    local items = {}
    for _, option in ipairs(options) do
        table.insert(items, {
            text = option.text,
            keep_menu_open = true,
            radio = true,
            enabled_func = isOn,
            checked_func = function() return readConfig(ui).dash_pattern == option.key end,
            callback = function(touchmenu_instance)
                local config = getConfig(ui)
                config.dash_pattern = option.key
                applyStyle(config)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        })
    end
    return items
end

function TextMarksSettings.thicknessItems(ctx)
    local tr = ctx.tr
    local getConfig = ctx.getConfig
    local readConfig = ctx.getReadonlyConfig or getConfig
    local applyStyle = ctx.applyStyle
    local ui = ctx.ui
    local isOn = function() return readConfig(ui).underline == "all_lines" end

    local items = {}
    for _, preset in ipairs({
        { value = "1.0px", text = tr("1.0px") },
        { value = "1.5px", text = tr("1.5px") },
        { value = "2.0px", text = tr("2.0px") },
        { value = "2.5px", text = tr("2.5px") },
    }) do
        table.insert(items, {
            text = preset.text,
            keep_menu_open = true,
            radio = true,
            enabled_func = isOn,
            checked_func = function() return readConfig(ui).line_thickness == preset.value end,
            callback = function(touchmenu_instance)
                local config = getConfig(ui)
                config.line_thickness = preset.value
                applyStyle(config)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        })
    end
    table.insert(items, {
        text = tr("Custom thickness…"),
        keep_menu_open = true,
        enabled_func = isOn,
        callback = function(touchmenu_instance) TextMarksSettings.thicknessDialog(ctx, touchmenu_instance) end,
    })
    return items
end

function TextMarksSettings.items(ctx)
    local tr = ctx.tr
    local T = ctx.T
    local getConfig = ctx.getConfig
    local readConfig = ctx.getReadonlyConfig or getConfig
    local applyStyle = ctx.applyStyle
    local ui = ctx.ui
    local isOn = function() return readConfig(ui).underline == "all_lines" end

    local function enumItems(key, values, labels, default)
        local items = {}
        for _, value in ipairs(values) do
            table.insert(items, {
                text = tr(labels[value] or value),
                keep_menu_open = true,
                radio = true,
                enabled_func = isOn,
                checked_func = function()
                    return (readConfig(ui)[key] or default) == value
                end,
                callback = function(touchmenu_instance)
                    local config = getConfig(ui)
                    config[key] = value
                    applyStyle(config)
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
            })
        end
        return items
    end

    return {
        {
            text_func = function()
                return T(tr("%1: %2"), tr("Underline every line"),
                    isOn() and tr("Enabled") or tr("Disabled"))
            end,
            keep_menu_open = true,
            checked_func = isOn,
            callback = function(touchmenu_instance)
                local config = getConfig(ui)
                config.underline = (config.underline == "all_lines") and "none" or "all_lines"
                applyStyle(config)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
            separator = true,
        },
        {
            text_func = function()
                local mode = readConfig(ui).underline_mode or "every_line"
                return T(tr("%1: %2"), tr("Line mode"),
                    tr(UNDERLINE_MODE_LABELS[mode] or mode))
            end,
            enabled_func = isOn,
            sub_item_table = enumItems("underline_mode", { "every_line", "single" },
                UNDERLINE_MODE_LABELS, "every_line"),
        },
        {
            text_func = function()
                local extent = readConfig(ui).underline_extent or "text"
                return T(tr("%1: %2"), tr("Line length"),
                    tr(UNDERLINE_EXTENT_LABELS[extent] or extent))
            end,
            enabled_func = function()
                return isOn() and (readConfig(ui).underline_mode or "every_line") ~= "single"
            end,
            sub_item_table = enumItems("underline_extent", { "text", "full" },
                UNDERLINE_EXTENT_LABELS, "text"),
        },
        {
            text_func = function()
                local position = readConfig(ui).underline_position or "auto"
                return T(tr("%1: %2"), tr("Line position"),
                    tr(UNDERLINE_POSITION_LABELS[position] or position))
            end,
            enabled_func = isOn,
            sub_item_table = enumItems("underline_position",
                { "auto", "bottom", "top", "left", "right" },
                UNDERLINE_POSITION_LABELS, "auto"),
        },
        {
            text = tr("Stroke style"),
            enabled_func = isOn,
            sub_item_table_func = function() return TextMarksSettings.strokeItems(ctx) end,
        },
        {
            text = tr("Line thickness"),
            enabled_func = isOn,
            sub_item_table_func = function() return TextMarksSettings.thicknessItems(ctx) end,
        },
        {
            text_func = function()
                local gap = tonumber(readConfig(ui).underline_gap) or 0
                return T(tr("%1: %2"), tr("Distance from text"), tostring(gap) .. "px")
            end,
            keep_menu_open = true,
            enabled_func = isOn,
            callback = function(touchmenu_instance)
                local value = tonumber(readConfig(ui).underline_gap) or 0
                UIManager:show(SpinWidget:new{
                    title_text = tr("Distance from text"),
                    value = value,
                    value_min = 0,
                    value_max = 40,
                    value_step = 1,
                    value_hold_step = 2,
                    unit = "px",
                    default_value = 0,
                    ok_always_enabled = true,
                    callback = function(spin)
                        local config = getConfig(ui)
                        config.underline_gap = spin.value
                        applyStyle(config)
                        if touchmenu_instance then touchmenu_instance:updateItems() end
                    end,
                })
            end,
            separator = true,
        },
        {
            text = tr("Skip headings and centered text"),
            keep_menu_open = true,
            enabled_func = isOn,
            checked_func = function() return readConfig(ui).skip_headings ~= false end,
            callback = function(touchmenu_instance)
                local config = getConfig(ui)
                config.skip_headings = config.skip_headings == false
                applyStyle(config)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        },
        {
            text = tr("Skip blockquotes"),
            keep_menu_open = true,
            enabled_func = isOn,
            checked_func = function() return readConfig(ui).skip_blockquotes ~= false end,
            callback = function(touchmenu_instance)
                local config = getConfig(ui)
                config.skip_blockquotes = config.skip_blockquotes == false
                applyStyle(config)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        },
    }
end

return TextMarksSettings
