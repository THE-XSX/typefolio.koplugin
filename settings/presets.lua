-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

-- settings/presets.lua
-- Presets settings: Built-in presets, custom presets CRUD, import/export preset files
local item_path = debug.getinfo(1, "S").source:sub(2)
local PLUGIN_ROOT = item_path:match("(.*[/\\]typefolio%.koplugin[/\\])") or item_path:match("(.*[/\\])settings[/\\]") or item_path:match("(.*[/\\])") or "plugins/typefolio.koplugin/"
local ModuleLoader = dofile(PLUGIN_ROOT .. "core/module_loader.lua")
local CSSTemplates = ModuleLoader.load(PLUGIN_ROOT, "css/css_templates.lua")
local Config = ModuleLoader.load(PLUGIN_ROOT, "core/config.lua")
local InputDialog = require("ui/widget/inputdialog")
local UIManager = require("ui/uimanager")
local ConfirmBox = require("ui/widget/confirmbox")

local PresetsSettings = {}

local VERTICAL_PRESET_LABELS = {
    classic = "Vertical · Classic",
}

-- Vertical built-in presets are complete snapshots: typography, margins,
-- colors, underline, vertical layout and side status bars all come from the
-- preset itself rather than inheriting a horizontal style's leftovers.
local function applyVerticalPreset(config, spec)
    local defaults = Config.defaults()
    config.underline = spec.underline or defaults.underline
    config.line_thickness = spec.line_thickness or defaults.line_thickness
    config.dash_pattern = spec.dash_pattern or defaults.dash_pattern
    config.underline_mode = spec.underline_mode or defaults.underline_mode
    config.underline_extent = spec.underline_extent or defaults.underline_extent
    config.underline_gap = spec.underline_gap or defaults.underline_gap
    config.underline_position = spec.underline_position or defaults.underline_position
    config.skip_headings = spec.skip_headings ~= nil and spec.skip_headings or defaults.skip_headings
    config.skip_blockquotes = spec.skip_blockquotes ~= nil and spec.skip_blockquotes or defaults.skip_blockquotes
    config.tweaks = {}
    for tweak, enabled in pairs(spec.tweaks or {}) do
        config.tweaks[tweak] = enabled
    end
    config.tweak_params = {}
    for tweak, params in pairs(spec.tweak_params or {}) do
        config.tweak_params[tweak] = Config.clone(params)
    end
    for _, bar in ipairs({ "custom_header", "custom_footer" }) do
        local base = Config.clone(defaults[bar] or {})
        local spec_bar = spec[bar]
        if type(spec_bar) == "table" then
            for key, value in pairs(spec_bar) do
                base[key] = Config.clone(value)
            end
        end
        config[bar] = base
    end
    config.koreader_settings = {}
    if type(spec.koreader_settings) == "table" then
        for key, value in pairs(spec.koreader_settings) do
            config.koreader_settings[key] = Config.clone(value)
        end
    end
    config.vertical_layout = Config.clone(defaults.vertical_layout or {})
    if type(spec.vertical_layout) == "table" then
        for key, value in pairs(spec.vertical_layout) do
            config.vertical_layout[key] = Config.clone(value)
        end
    end
    config.vertical_layout.enabled = true
end

local function presetSummary(ctx, bundle, current)
    local tr = ctx.tr
    local enabledEffects = ctx.enabledEffects
    local config = bundle.config
    return string.format("%s\n\n%s\n%s: %s → %s\n%s: %s/%s → %s/%s\n%s:\n%s\n→ %s",
        bundle.name,
        tr("Current → Imported"),
        tr("Underline"), current.underline, config.underline,
        tr("Stroke"), current.dash_pattern, current.line_thickness,
            config.dash_pattern, config.line_thickness,
        tr("Effects"), enabledEffects(current), enabledEffects(config))
end

function PresetsSettings.customPresetEntryItems(ctx, name)
    local tr = ctx.tr
    local T = ctx.T
    local getCustomPresets = ctx.getCustomPresets
    local saveCustomPreset = ctx.saveCustomPreset
    local deleteCustomPreset = ctx.deleteCustomPreset
    local renameCustomPreset = ctx.renameCustomPreset
    local writePresetFile = ctx.writePresetFile
    local Config = ctx.Config
    local applyStyle = ctx.applyStyle
    local notify = ctx.notify

    return {
        {
            text = tr("Apply this preset"),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local preset = getCustomPresets()[name]
                if preset then
                    applyStyle(Config.clone(preset))
                    notify(T(tr("Applied preset: %1"), name))
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end
            end,
        },
        {
            text_func = function()
                local is_default = ctx.getDefaultNewBookPreset
                    and ctx.getDefaultNewBookPreset() == name
                return is_default and tr("Unset as default for new books")
                    or tr("Set as default for new books")
            end,
            keep_menu_open = true,
            checked_func = function()
                return ctx.getDefaultNewBookPreset and ctx.getDefaultNewBookPreset() == name
            end,
            callback = function(touchmenu_instance)
                if not ctx.setDefaultNewBookPreset then return end
                local is_default = ctx.getDefaultNewBookPreset
                    and ctx.getDefaultNewBookPreset() == name
                if is_default then
                    ctx.setDefaultNewBookPreset(nil)
                    notify(tr("Cleared default preset for new books"))
                else
                    ctx.setDefaultNewBookPreset(name)
                    notify(T(tr("Default preset for new books: %1"), name))
                end
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        },
        {
            text = tr("Export this preset"),
            keep_menu_open = true,
            callback = function()
                local preset = getCustomPresets()[name]
                local ui = ctx.ui
                local path, err = preset and writePresetFile(name, preset, ui)
                if path then
                    notify(T(tr("Preset exported to %1"), path))
                else
                    notify(T(tr("Preset export failed: %1"), tostring(err or "unknown")))
                end
            end,
        },
        {
            text = tr("Rename…"),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local dialog
                dialog = InputDialog:new{
                    title = tr("Rename preset"),
                    input = name,
                    buttons = {{{
                        text = tr("Cancel"),
                        callback = function() UIManager:close(dialog) end,
                    }, {
                        text = tr("Save"),
                        is_enter_default = true,
                        callback = function()
                            local new_name = dialog:getInputText()
                            if not new_name or new_name == "" or new_name == name then
                                UIManager:close(dialog)
                                return
                            end
                            if renameCustomPreset(name, new_name) then
                                UIManager:close(dialog)
                                notify(T(tr("Renamed to: %1"), new_name))
                                if touchmenu_instance then
                                    if touchmenu_instance.onSubMenuClose then
                                        touchmenu_instance:onSubMenuClose()
                                    end
                                    touchmenu_instance:updateItems()
                                end
                            else
                                notify(tr("Name already in use"))
                            end
                        end,
                    }}},
                }
                UIManager:show(dialog)
                dialog:onShowKeyboard()
            end,
        },
        {
            text = T(tr("Delete \"%1\""), name),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                deleteCustomPreset(name)
                notify(T(tr("Deleted preset: %1"), name))
                if touchmenu_instance then
                    if touchmenu_instance.onSubMenuClose then
                        touchmenu_instance:onSubMenuClose()
                    end
                    touchmenu_instance:updateItems()
                end
            end,
        },
    }
end

function PresetsSettings.customPresetItems(ctx)
    local tr = ctx.tr
    local T = ctx.T
    local getCustomPresets = ctx.getCustomPresets
    local saveCustomPreset = ctx.saveCustomPreset
    local getConfig = ctx.getConfig
    local notify = ctx.notify
    local ui = ctx.ui

    local presets = getCustomPresets()
    local names = {}
    for name in pairs(presets) do table.insert(names, name) end
    table.sort(names)
    local items = {}
    table.insert(items, {
        text = tr("＋ Save current as new preset"),
        keep_menu_open = true,
        callback = function(touchmenu_instance)
            local dialog
            dialog = InputDialog:new{
                title = tr("Preset name"),
                input = T(tr("My preset %1"), tostring(#names + 1)),
                input_hint = tr("e.g. Night serif body"),
                buttons = {{{
                    text = tr("Cancel"),
                    callback = function() UIManager:close(dialog) end,
                }, {
                    text = tr("Save"),
                    is_enter_default = true,
                    callback = function()
                        local name = dialog:getInputText()
                        if not name or name == "" then return end
                        local latest_presets = getCustomPresets()
                        if latest_presets[name] then
                            notify(tr("Name already in use"))
                            return
                        end
                        saveCustomPreset(name, getConfig(ui), ui)
                        UIManager:close(dialog)
                        notify(T(tr("Saved preset: %1"), name))
                        if touchmenu_instance then
                            if type(touchmenu_instance.item_table) == "table" then
                                local tbl = touchmenu_instance.item_table
                                for idx = #tbl, 1, -1 do
                                    tbl[idx] = nil
                                end
                                local fresh = PresetsSettings.customPresetItems(ctx)
                                for idx, row in ipairs(fresh) do
                                    tbl[idx] = row
                                end
                            end
                            touchmenu_instance:updateItems()
                        end
                    end,
                }}},
            }
            UIManager:show(dialog)
            dialog:onShowKeyboard()
        end,
    })
    if #names == 0 then
        table.insert(items, { text = tr("No custom presets yet"), enabled = false })
        return items
    end
    for _, name in ipairs(names) do
        local preset_name = name
        table.insert(items, {
            text_func = function()
                if ctx.getDefaultNewBookPreset and ctx.getDefaultNewBookPreset() == preset_name then
                    return "★ " .. preset_name
                end
                return preset_name
            end,
            keep_menu_open = true,
            sub_item_table_func = function() return PresetsSettings.customPresetEntryItems(ctx, preset_name) end,
        })
    end
    return items
end

function PresetsSettings.presetFileEntryItems(ctx, filename)
    local tr = ctx.tr
    local T = ctx.T
    local getPresetFolder = ctx.getPresetFolder
    local readPresetFile = ctx.readPresetFile
    local deletePresetFile = ctx.deletePresetFile
    local uniquePresetName = ctx.uniquePresetName
    local getCustomPresets = ctx.getCustomPresets
    local saveCustomPreset = ctx.saveCustomPreset
    local getConfig = ctx.getConfig
    local notify = ctx.notify
    local ui = ctx.ui

    local function closeAndRefresh(touchmenu_instance)
        if not touchmenu_instance then return end
        if touchmenu_instance.onSubMenuClose then
            touchmenu_instance:onSubMenuClose()
        end
        touchmenu_instance:updateItems()
    end

    return {
        {
            text = tr("Import this file"),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local bundle, err = readPresetFile(getPresetFolder() .. "/" .. filename)
                if not bundle then
                    notify(T(tr("Preset import failed: %1"), tostring(err or "unknown")))
                    return
                end
                UIManager:show(ConfirmBox:new{
                    text = presetSummary(ctx, bundle, getConfig(ui)),
                    ok_text = tr("Import"),
                    ok_callback = function()
                        local name = uniquePresetName(bundle.name, getCustomPresets())
                        saveCustomPreset(name, bundle.config)
                        notify(T(tr("Imported preset: %1"), name))
                        if touchmenu_instance then touchmenu_instance:updateItems() end
                    end,
                    cancel_text = tr("Cancel"),
                })
            end,
        },
        {
            text = tr("Delete this file"),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                UIManager:show(ConfirmBox:new{
                    text = T(tr("Delete preset file \"%1\"?"), filename),
                    ok_text = tr("Delete"),
                    ok_callback = function()
                        local ok, err = deletePresetFile(filename)
                        if ok then
                            notify(T(tr("Deleted preset file: %1"), filename))
                            closeAndRefresh(touchmenu_instance)
                        else
                            notify(T(tr("Preset file delete failed: %1"), tostring(err or "unknown")))
                        end
                    end,
                    cancel_text = tr("Cancel"),
                })
            end,
        },
    }
end

function PresetsSettings.presetFileItems(ctx)
    local tr = ctx.tr
    local T = ctx.T
    local listPresetFiles = ctx.listPresetFiles
    local getPresetFolder = ctx.getPresetFolder
    local writePresetFile = ctx.writePresetFile
    local getConfig = ctx.getConfig
    local notify = ctx.notify
    local ui = ctx.ui

    local files = listPresetFiles()
    local items = {
        {
            text = tr("Export current settings…"),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local dialog
                dialog = InputDialog:new{
                    title = tr("Preset name"),
                    input = tr("Exported preset"),
                    buttons = {{{
                        text = tr("Cancel"),
                        callback = function() UIManager:close(dialog) end,
                    }, {
                        text = tr("Export"),
                        is_enter_default = true,
                        callback = function()
                            local name = dialog:getInputText()
                            if not name or not name:match("%S") then return end
                            local path, err = writePresetFile(name, getConfig(ui), ui)
                            if path then
                                UIManager:close(dialog)
                                notify(T(tr("Preset exported to %1"), path))
                                if touchmenu_instance then touchmenu_instance:updateItems() end
                            else
                                notify(T(tr("Preset export failed: %1"), tostring(err or "unknown")))
                            end
                        end,
                    }}},
                }
                UIManager:show(dialog)
                dialog:onShowKeyboard()
            end,
        },
        {
            text = T(tr("Preset folder: %1"), getPresetFolder()),
            enabled = false,
            separator = true,
        },
    }

    if #files == 0 then
        table.insert(items, { text = tr("No preset files found"), enabled = false })
        return items
    end

    for _, filename in ipairs(files) do
        table.insert(items, {
            text = filename,
            keep_menu_open = true,
            sub_item_table_func = function() return PresetsSettings.presetFileEntryItems(ctx, filename) end,
        })
    end
    return items
end

function PresetsSettings.items(ctx)
    local tr = ctx.tr
    local T = ctx.T
    local getConfig = ctx.getConfig
    local applyStyle = ctx.applyStyle
    local notify = ctx.notify
    local ui = ctx.ui

    local keys = {}
    for key in pairs(CSSTemplates.presets) do table.insert(keys, key) end
    table.sort(keys, function(a, b)
        local pa, pb = CSSTemplates.presets[a], CSSTemplates.presets[b]
        local oa, ob = (pa and pa.order) or 999, (pb and pb.order) or 999
        if oa ~= ob then return oa < ob end
        return a < b
    end)
    local items = {}
    -- Vertical direction presets live with the global presets as complete
    -- first-class styles: each carries its own typography, margins, colors,
    -- vertical layout and side status bars instead of inheriting a horizontal preset.
    for _, name in ipairs(Config.VERTICAL_PRESET_ORDER) do
        local spec = Config.VERTICAL_PRESETS[name]
        local label = VERTICAL_PRESET_LABELS[name] or name
        if spec then
            table.insert(items, {
                text = T(tr("Preset: %1"), tr(label)),
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local config = getConfig(ui)
                    applyVerticalPreset(config, spec)
                    applyStyle(config)
                    notify(T(tr("Applied preset: %1"), tr(label)))
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
            })
        end
    end
    if #items > 0 then
        items[#items].separator = true
    end
    for _, key in ipairs(keys) do
        local preset = CSSTemplates.presets[key]
        table.insert(items, {
            text = T(tr("Preset: %1"), tr(preset.name)),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                -- Start from the reader's current config and let the preset overwrite only
                -- what it actually defines, preserving unrelated toggles (dialogue/emphasis
                -- painters, skip_headings, skip_blockquotes, awareness, etc.).
                local config = getConfig(ui)
                config.underline = preset.underline
                config.dash_pattern = preset.dash_pattern or "normal"
                config.tweaks = {}
                for tweak, enabled in pairs(preset.tweaks or {}) do
                    config.tweaks[tweak] = enabled
                end
                if type(preset.tweak_params) == "table" then
                    config.tweak_params = config.tweak_params or {}
                    for tweak, params in pairs(preset.tweak_params) do
                        if type(params) == "table" then
                            local copy = {}
                            for pk, pv in pairs(params) do copy[pk] = pv end
                            config.tweak_params[tweak] = copy
                        end
                    end
                end
                local defaults = Config.defaults()
                for _, bar in ipairs({ "custom_header", "custom_footer" }) do
                    local base = Config.clone(defaults[bar] or {})
                    local spec = preset[bar]
                    if type(spec) == "table" then
                        for sk, sv in pairs(spec) do
                            base[sk] = sv
                        end
                    end
                    config[bar] = base
                end
                config.koreader_settings = {}
                if type(preset.koreader_settings) == "table" then
                    for kk, kv in pairs(preset.koreader_settings) do
                        if type(kv) == "table" then
                            local list = {}
                            for idx, item_val in ipairs(kv) do list[idx] = item_val end
                            config.koreader_settings[kk] = list
                        else
                            config.koreader_settings[kk] = kv
                        end
                    end
                end
                -- The built-in platform presets are horizontal styles; applying
                -- one should visibly return the book to horizontal reading.
                config.vertical_layout = config.vertical_layout or {}
                config.vertical_layout.enabled = false
                applyStyle(config)
                notify(T(tr("Applied preset: %1"), tr(preset.name)))
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        })
    end
    if #items > 0 then
        items[#items].separator = true
    end
    table.insert(items, {
        text = tr("Custom presets"),
        sub_item_table_func = function() return PresetsSettings.customPresetItems(ctx) end,
    })
    table.insert(items, {
        text = tr("Import / export presets"),
        sub_item_table_func = function() return PresetsSettings.presetFileItems(ctx) end,
        separator = true,
    })
    table.insert(items, {
        text = tr("Restore default typesetting"),
        keep_menu_open = true,
        callback = function(touchmenu_instance)
            -- Same hazard as the preset rows above, and it was still live here: a bare
            -- literal handed to applyStyle is not a patch. Config.normalize fills every
            -- absent section from the defaults, so this row also switched off both status
            -- bars, the folio scene and all three painters -- while the notification
            -- promised only that the typesetting tweaks were reset. Start from the current
            -- config (getConfig returns a normalized copy) and reset the typesetting keys
            -- only.
            local config = getConfig(ui)
            config.underline = "none"
            config.line_thickness = "1.5px"
            config.dash_pattern = "normal"
            config.underline_mode = "every_line"
            config.underline_extent = "text"
            config.underline_gap = 0
            config.underline_position = "auto"
            config.tweaks = {}
            config.tweak_params = {}
            config.vertical_layout = Config.defaults().vertical_layout
            config.koreader_settings = {}
            applyStyle(config)
            notify(tr("All typesetting tweaks reset"))
            if touchmenu_instance then touchmenu_instance:updateItems() end
        end,
    })
    return items
end

return PresetsSettings
