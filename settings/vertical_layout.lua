-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

-- settings/vertical_layout.lua
-- Vertical typesetting settings: built-in upright vertical layout,
-- highlight & touch support, and underline side.
local item_path = debug.getinfo(1, "S").source:sub(2)
local PLUGIN_ROOT = item_path:match("(.*[/\\]typefolio%.koplugin[/\\])")
    or item_path:match("(.*[/\\])settings[/\\]")
    or item_path:match("(.*[/\\])")
    or "plugins/typefolio.koplugin/"

local ModuleLoader = dofile(PLUGIN_ROOT .. "core/module_loader.lua")
local Config = ModuleLoader.load(PLUGIN_ROOT, "core/config.lua")

local VerticalLayoutSettings = {}

local SIDE_LABELS = {
    left = "Left of column",
    right = "Right of column",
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

    return {
        {
            text_func = function()
                return T(tr("%1: %2"), tr("Vertical typesetting"),
                    isEnabled(ctx) and tr("Enabled") or tr("Disabled"))
            end,
            keep_menu_open = true,
            checked_func = function() return isEnabled(ctx) end,
            callback = function(touchmenu_instance)
                updateVertical(ctx, "enabled", not isEnabled(ctx))
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
            separator = true,
        },
        {
            text = tr("Highlight & touch support"),
            keep_menu_open = true,
            enabled_func = function() return isEnabled(ctx) end,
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
            enabled_func = function() return isEnabled(ctx) end,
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
