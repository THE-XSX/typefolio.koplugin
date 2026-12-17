-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

local item_path = debug.getinfo(1, "S").source:sub(2)
local PLUGIN_ROOT = item_path:match("(.*[/\\]typefolio%.koplugin[/\\])") or item_path:match("(.*[/\\])") or "plugins/typefolio.koplugin/"
local ModuleLoader = dofile(PLUGIN_ROOT .. "core/module_loader.lua")
local HelpSettings = ModuleLoader.load(PLUGIN_ROOT, "settings/help.lua")
local TextMarksSettings = ModuleLoader.load(PLUGIN_ROOT, "settings/text_marks.lua")
local ChapterSettings = ModuleLoader.load(PLUGIN_ROOT, "settings/chapters.lua")
local TextStylingSettings = ModuleLoader.load(PLUGIN_ROOT, "settings/text_styling.lua")
local StatusBarMenu = ModuleLoader.load(PLUGIN_ROOT, "settings/status_bar_menu.lua")
local PresetsSettings = ModuleLoader.load(PLUGIN_ROOT, "settings/presets.lua")
local VerticalLayoutSettings = ModuleLoader.load(PLUGIN_ROOT, "settings/vertical_layout.lua")
local UpdaterMenu = ModuleLoader.load(PLUGIN_ROOT, "settings/updater_menu.lua")

local Settings = {
    Help = HelpSettings,
    TextMarks = TextMarksSettings,
    Chapters = ChapterSettings,
    TextStyling = TextStylingSettings,
    Presets = PresetsSettings,
    VerticalLayout = VerticalLayoutSettings,
    Updater = UpdaterMenu,
}

function Settings.menuItems(ctx)
    local tr = ctx.tr
    local items = {}

    table.insert(items, {
        text = tr("Presets"),
        sub_item_table_func = function() return PresetsSettings.items(ctx) end,
        separator = true,
    })
    table.insert(items, {
        text = tr("Body & chapters"),
        sub_item_table_func = function() return TextStylingSettings.items(ctx) end,
        separator = true,
    })
    table.insert(items, {
        text = tr("Status bar"),
        sub_item_table_func = function() return StatusBarMenu.combinedItems(ctx) end,
        separator = true,
    })
    table.insert(items, {
        text = tr("Help / user guide"),
        sub_item_table_func = function() return HelpSettings.subItems(ctx) end,
        separator = true,
    })
    table.insert(items, {
        text = tr("Plugin updates"),
        sub_item_table_func = function() return UpdaterMenu.items(ctx) end,
        separator = true,
    })
    table.insert(items, {
        text_func = function()
            return ctx.T(tr("%1: %2"), tr("Preview page after each change"),
                ctx.previewOnChangeEnabled() and tr("Enabled") or tr("Disabled"))
        end,
        help_text = tr("After each change the menu steps aside so the page is visible. Tap anywhere to bring it back to the same screen you were on."),
        keep_menu_open = true,
        checked_func = function() return ctx.previewOnChangeEnabled() end,
        callback = function(touchmenu_instance)
            ctx.setPreviewOnChangeEnabled(not ctx.previewOnChangeEnabled())
            if touchmenu_instance then touchmenu_instance:updateItems() end
        end,
    })

    return items
end

return Settings
