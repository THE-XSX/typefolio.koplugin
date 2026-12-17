-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

-- settings/text_styling.lua
-- Body & chapters settings: reading direction, body typography, ruled lines,
-- dialogue/quotes, and chapter styling (title, page break, drop caps).
local item_path = debug.getinfo(1, "S").source:sub(2)
local PLUGIN_ROOT = item_path:match("(.*[/\\]typefolio%.koplugin[/\\])")
    or item_path:match("(.*[/\\])settings[/\\]")
    or item_path:match("(.*[/\\])")
    or "plugins/typefolio.koplugin/"
local ModuleLoader = dofile(PLUGIN_ROOT .. "core/module_loader.lua")
local TextMarksSettings = ModuleLoader.load(PLUGIN_ROOT, "settings/text_marks.lua")
local ChapterSettings = ModuleLoader.load(PLUGIN_ROOT, "settings/chapters.lua")
local VerticalLayoutSettings = ModuleLoader.load(PLUGIN_ROOT, "settings/vertical_layout.lua")

local TextStylingSettings = {}

local function readConfig(ctx)
    if ctx.getReadonlyConfig then
        return ctx.getReadonlyConfig(ctx.ui)
    end
    return ctx.getConfig(ctx.ui)
end

function TextStylingSettings.items(ctx)
    local tr = ctx.tr

    local vertical_item = VerticalLayoutSettings.entryItem(ctx)
    local body_color_item = ctx.tweakItems({
        { key = "body_color", text = "Body font color" },
    })[1]
    local paragraph_item = ctx.tweakItems({
        { key = "paragraph_spacing", text = "Paragraph spacing" },
    })[1]
    local first_line_item = ctx.firstLineIndentItem()
    local align_item = ctx.textAlignItem()
    local dialogue_item = ctx.tweakItems({
        { key = "dialogue_style", text = "Dialogue" },
    })[1]
    local blockquote_item = ctx.tweakItems({
        { key = "blockquote_box", text = "Blockquote" },
    })[1]

    local ruled_item = {
        text = tr("Ruled lines & underlines"),
        keep_menu_open = true,
        checked_func = function() return readConfig(ctx).underline == "all_lines" end,
        checkmark_callback = function(touchmenu_instance)
            local config = ctx.getConfig(ctx.ui)
            config.underline = (config.underline == "all_lines") and "none" or "all_lines"
            ctx.applyStyle(config)
            if touchmenu_instance then touchmenu_instance:updateItems() end
        end,
        sub_item_table_func = function() return TextMarksSettings.items(ctx) end,
    }
    local chapters_item = {
        text = tr("Chapters"),
        sub_item_table_func = function() return ChapterSettings.items(ctx) end,
    }

    -- Reading direction is a mode, not part of the body typography group.
    vertical_item.separator = true
    -- Ruled lines close the body-typography group; Blockquote closes the
    -- dialogue/quotes group. Chapters ends the menu (drop caps live inside it).
    ruled_item.separator = true
    blockquote_item.separator = true

    return {
        vertical_item,
        body_color_item,
        paragraph_item,
        first_line_item,
        align_item,
        ruled_item,
        dialogue_item,
        blockquote_item,
        chapters_item,
    }
end

return TextStylingSettings
