-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

-- settings/tweak_menus.lua
-- Submenus for CSS/painter typesetting tweaks (chapter headers, blockquotes,
-- dialogue styling & font switching, drop caps, emphasis dots).
local item_path = debug.getinfo(1, "S").source:sub(2)
local PLUGIN_ROOT = item_path:match("(.*[/\\]typefolio%.koplugin[/\\])")
    or item_path:match("(.*[/\\])settings[/\\]")
    or item_path:match("(.*[/\\])")
    or "plugins/typefolio.koplugin/"

local ModuleLoader = dofile(PLUGIN_ROOT .. "core/module_loader.lua")
local CSSTemplates = ModuleLoader.load(PLUGIN_ROOT, "css/css_templates.lua")
local Config = ModuleLoader.load(PLUGIN_ROOT, "core/config.lua")
local EpubDialogueTagger = ModuleLoader.load(PLUGIN_ROOT, "tools/epub_dialogue_tagger.lua")
local BatchCopySettings = ModuleLoader.load(PLUGIN_ROOT, "settings/batch_copy.lua")
local FontPickerDialog = ModuleLoader.load(PLUGIN_ROOT, "settings/font_picker_dialog.lua")

local ConfirmBox = require("ui/widget/confirmbox")
local InputDialog = require("ui/widget/inputdialog")
local SpinWidget = require("ui/widget/spinwidget")
local UIManager = require("ui/uimanager")

local TweakMenus = {}

local LINE_STYLE_LABELS = {
    solid = "Solid", dashed = "Dashed", dotted = "Dotted",
}
local BORDER_LABELS = {
    both = "Top and bottom", bottom = "Bottom only", top = "Top only", left = "Left vertical bar", none = "No border",
}
local TINT_LABELS = {
    none = "No background", light = "Light tint", medium = "Medium tint",
}
local TINT_LEVEL_LABELS = {
    light = "Light gray", medium = "Medium gray", strong = "Dark gray",
}
local INDENT_LABELS = {
    keep = "Follow book",
    none = "No indent",
    ["1em"] = "One character",
    ["2em"] = "Two characters",
}
local ALIGN_LABELS = {
    keep = "Follow book",
    left = "Left",
    justify = "Justify",
}
local TITLE_SIZE_LABELS = {
    keep = "Follow book",
    ["1.0"] = "1.0em",
    ["1.1"] = "1.1em",
    ["1.2"] = "1.2em",
    ["1.3"] = "1.3em",
    ["1.4"] = "1.4em",
}
local TITLE_SPACING_LABELS = {
    keep = "Follow book",
    compact = "Compact",
    normal = "Normal",
    airy = "Airy",
}
local FONT_COLOR_LABELS = Config.FONT_COLOR_LABELS
local TINT_COLOR_LABELS = Config.TINT_COLOR_LABELS

local GRAYSCALE_COLOR_IDS = { "black", "dark", "medium", "light" }
local READING_COLOR_IDS = {
    "ink_blue", "indigo", "slate", "forest", "teal",
    "sepia", "ochre", "burgundy", "crimson", "plum",
}
local READING_TINT_COLOR_IDS = {}
for _, id in ipairs(Config.TINT_COLOR_IDS) do
    if id ~= "gray" then
        table.insert(READING_TINT_COLOR_IDS, id)
    end
end

local function formatFontColorLabel(tr, value)
    if type(value) ~= "string" or value == "" or value == "default" then
        return tr("Default")
    end
    local preset_label = FONT_COLOR_LABELS[value]
    if preset_label then
        return tr(preset_label)
    end
    return Config.normalizeHexColor(value) or tr("Default")
end

local function formatTintColorLabel(tr, value)
    local norm = Config.normalizeTintColor(value)
    if norm == "gray" then
        return tr("Default gray")
    end
    local preset_label = TINT_COLOR_LABELS[norm]
    if preset_label then
        return tr(preset_label)
    end
    return Config.normalizeHexColor(norm) or tr("Default gray")
end

local function formatTintSummary(tr, on, level, tint_color, tint_height)
    if not on then return tr("Disabled") end
    local norm_color = Config.normalizeTintColor(tint_color)
    local norm_height = Config.normalizeTintHeight(tint_height)
    local parts = {}
    if norm_color ~= "gray" then
        table.insert(parts, formatTintColorLabel(tr, norm_color))
        local depth_labels = { light = "Light", medium = "Medium", strong = "Dark" }
        table.insert(parts, tr(depth_labels[level] or "Light"))
    else
        table.insert(parts, tr(TINT_LEVEL_LABELS[level] or "Light gray"))
    end
    if norm_height ~= Config.TINT_HEIGHT_DEFAULT then
        table.insert(parts, string.format("%d%%", norm_height))
    end
    return table.concat(parts, " · ")
end

local function readConfig(ctx)
    if ctx.getReadonlyConfig then
        return ctx.getReadonlyConfig(ctx.ui)
    end
    return ctx.getConfig(ctx.ui)
end

local function getParam(ctx, tweak_key, name)
    local params = readConfig(ctx).tweak_params[tweak_key]
    local value = params and params[name]
    if value == nil then
        local defaults = CSSTemplates.tweak_defaults[tweak_key]
        return defaults and defaults[name]
    end
    return value
end

local function setParam(ctx, tweak_key, name, value)
    local config = ctx.getConfig(ctx.ui)
    config.tweak_params[tweak_key] = config.tweak_params[tweak_key] or {}
    config.tweak_params[tweak_key][name] = value
    ctx.applyStyle(config)
end

function TweakMenus.dialogueActive(ctx)
    local config = readConfig(ctx)
    return config.tweaks.dialogue_style == true
end

function TweakMenus.toggleDialogue(ctx)
    local config = ctx.getConfig(ctx.ui)
    config.tweaks.dialogue_style = not config.tweaks.dialogue_style
    ctx.applyStyle(config)
end

local function paramRadio(ctx, tweak_key, name, values, label_of)
    local items = {}
    for _, value in ipairs(values or {}) do
        table.insert(items, {
            text = label_of(value),
            radio = true,
            keep_menu_open = true,
            enabled_func = function() return readConfig(ctx).tweaks[tweak_key] == true end,
            checked_func = function() return getParam(ctx, tweak_key, name) == value end,
            callback = function(touchmenu_instance)
                setParam(ctx, tweak_key, name, value)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        })
    end
    return items
end

local function paramSpin(ctx, tweak_key, name, spec)
    local tr = ctx.tr
    local T = ctx.T
    return {
        text_func = function()
            local value = getParam(ctx, tweak_key, name)
            local shown = spec.precision and string.format(spec.precision, value) or tostring(value)
            return T(tr(spec.label), shown .. (spec.unit or ""))
        end,
        keep_menu_open = true,
        enabled_func = function()
            if readConfig(ctx).tweaks[tweak_key] ~= true then return false end
            return not spec.extra_enabled or spec.extra_enabled()
        end,
        callback = function(touchmenu_instance)
            UIManager:show(SpinWidget:new{
                title_text = tr(spec.title),
                value = getParam(ctx, tweak_key, name),
                value_min = spec.min,
                value_max = spec.max,
                value_step = spec.step or 1,
                value_hold_step = spec.hold_step or (spec.step or 1) * 2,
                precision = spec.precision,
                unit = spec.unit,
                default_value = CSSTemplates.tweak_defaults[tweak_key][name],
                ok_always_enabled = true,
                callback = function(spin)
                    setParam(ctx, tweak_key, name, spin.value)
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
            })
        end,
    }
end

local function paramToggle(ctx, tweak_key, name, label)
    local tr = ctx.tr
    return {
        text = tr(label),
        keep_menu_open = true,
        enabled_func = function() return readConfig(ctx).tweaks[tweak_key] == true end,
        checked_func = function() return getParam(ctx, tweak_key, name) == true end,
        callback = function(touchmenu_instance)
            setParam(ctx, tweak_key, name, not getParam(ctx, tweak_key, name))
            if touchmenu_instance then touchmenu_instance:updateItems() end
        end,
    }
end

local function tweakEnableItem(ctx, tweak_key, title)
    local tr = ctx.tr
    local T = ctx.T
    return {
        text_func = function()
            local on = readConfig(ctx).tweaks[tweak_key] == true
            return T(tr("%1: %2"), tr(title),
                on and tr("Enabled") or tr("Disabled"))
        end,
        keep_menu_open = true,
        checked_func = function() return readConfig(ctx).tweaks[tweak_key] == true end,
        callback = function(touchmenu_instance)
            local config = ctx.getConfig(ctx.ui)
            config.tweaks[tweak_key] = not config.tweaks[tweak_key]
            ctx.applyStyle(config)
            if touchmenu_instance then touchmenu_instance:updateItems() end
        end,
        separator = true,
    }
end

local function requireFontList()
    local ok_fl, FontList = pcall(require, "fontlist")
    if ok_fl and FontList then return FontList end
    ok_fl, FontList = pcall(require, "ui/fontlist")
    if ok_fl and FontList then return FontList end
    return nil
end

local function ensureFontInfoLoaded(FontList)
    if not FontList or type(FontList.getFontList) ~= "function" then return end
    if type(FontList.fontinfo) == "table" and next(FontList.fontinfo) ~= nil then
        return
    end
    pcall(function() return FontList:getFontList() end)
end

local function preferredFontLangs(tr)
    local lang
    local grs = rawget(_G, "G_reader_settings")
    if grs and type(grs.readSetting) == "function" then
        local plugin_lang = grs:readSetting("typefolio_language")
        if type(plugin_lang) == "string" and plugin_lang ~= "" and plugin_lang ~= "auto" then
            lang = plugin_lang
        else
            local global_lang = grs:readSetting("language")
            if type(global_lang) == "string" and global_lang ~= "" then
                lang = global_lang
            end
        end
    end
    if not lang and type(tr) == "function" and tr("Default") == "默认" then
        lang = "zh_CN"
    end
    if not lang then return {} end
    local norm = lang:lower():gsub("_", "-")
    local out = { norm }
    local base = norm:match("^(%w+)")
    if base == "zh" then
        local is_trad = norm == "zh-tw" or norm == "zh-hk" or norm == "zh-mo" or norm == "zh-hant"
        local extras = is_trad
            and { "zh-tw", "zh-hant", "zh-hk", "zh-mo", "zh", "zh-cn", "zh-hans" }
            or  { "zh-cn", "zh-hans", "zh", "zh-sg", "zh-tw", "zh-hant", "zh-hk" }
        for _, code in ipairs(extras) do
            if code ~= norm then table.insert(out, code) end
        end
    elseif base and base ~= norm then
        table.insert(out, base)
    end
    return out
end

local function pickLocalizedNameFromEntry(entry, langs)
    if type(entry) ~= "table" or type(entry.names) ~= "table" then return nil end
    for _, code in ipairs(langs) do
        local alt = entry.names[code]
        if type(alt) == "table" then
            -- OpenType Name IDs: 4 = FULL_NAME, 16 = TYPOGRAPHIC_FAMILY, 1 = FONT_FAMILY
            local name = alt[4] or alt[16] or alt[1]
            if type(name) == "string" then
                local trimmed = name:gsub("^%s+", ""):gsub("%s+$", "")
                if trimmed ~= "" then return trimmed end
            end
        end
    end
    return nil
end

local function cleanDisplayFontName(name)
    if type(name) ~= "string" then return nil end
    local trimmed = name:gsub("[%c]", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if trimmed == "" then return nil end
    return trimmed
end

local function resolveFontDisplayName(face, ctx, cre, FontList, langs)
    if type(face) ~= "string" or face == "" then return "" end
    if ctx and type(ctx.formatFontName) == "function" then
        local custom = cleanDisplayFontName(ctx.formatFontName(face))
        if custom then return custom end
    end
    if not cre then
        local ok_cre, mod = pcall(require, "libs/libkoreader-cre")
        if ok_cre then cre = mod end
    end
    if not FontList then
        FontList = requireFontList()
    end
    if FontList then
        ensureFontInfoLoaded(FontList)
    end
    langs = langs or preferredFontLangs(ctx and ctx.tr)

    local file, idx
    if cre and type(cre.getFontFaceFilenameAndFaceIndex) == "function" then
        local ok_f, f, i = pcall(cre.getFontFaceFilenameAndFaceIndex, face)
        if not ok_f or type(f) ~= "string" or f == "" then
            ok_f, f, i = pcall(cre.getFontFaceFilenameAndFaceIndex, face, false, false)
        end
        if ok_f and type(f) == "string" and f ~= "" then
            file, idx = f, tonumber(i) or 0
        end
    end

    -- 1. Match against preferred UI language (including plugin's own language override).
    if FontList and type(FontList.fontinfo) == "table" and file then
        local coll = FontList.fontinfo[file]
        local entry = type(coll) == "table" and coll[idx + 1] or nil
        local picked = cleanDisplayFontName(pickLocalizedNameFromEntry(entry, langs))
        if picked then return picked end
    end

    -- 2. Try KOReader's official localized font name helper.
    if FontList and type(FontList.getLocalizedFontName) == "function" and file then
        local ok_l, localized = pcall(function()
            return FontList:getLocalizedFontName(file, idx or 0)
        end)
        local cleaned = ok_l and cleanDisplayFontName(localized) or nil
        if cleaned then return cleaned end
    end

    -- 3. Fallback: look up FontList.fontnames[face] if path did not match fontinfo.
    if FontList and type(FontList.fontnames) == "table" then
        local nlist = FontList.fontnames[face]
        if type(nlist) == "table" then
            for _, entry in ipairs(nlist) do
                local picked = cleanDisplayFontName(pickLocalizedNameFromEntry(entry, langs))
                if picked then return picked end
            end
        end
    end

    return face
end

TweakMenus.resolveFontDisplayName = resolveFontDisplayName

local function listAvailableFontFaces(ctx)
    if type(ctx.listFontFaces) == "function" then
        return ctx.listFontFaces()
    end
    local faces, seen = {}, {}
    local function collect(list)
        if type(list) ~= "table" then return end
        for _, face in ipairs(list) do
            local sanitized = Config.sanitizeFontFamily(face)
            if sanitized ~= "" and not seen[sanitized] then
                seen[sanitized] = true
                table.insert(faces, sanitized)
            end
        end
    end
    local ok_cre, cre = pcall(require, "libs/libkoreader-cre")
    if ok_cre and cre and type(cre.getFontFaces) == "function" then
        local ok_faces, cre_faces = pcall(cre.getFontFaces)
        if ok_faces then collect(cre_faces) end
    end
    if #faces == 0 then
        local FontList = requireFontList()
        if FontList and type(FontList.getFontList) == "function" then
            local ok_list, fl_faces = pcall(function() return FontList:getFontList() end)
            if ok_list then collect(fl_faces) end
        end
    end
    table.sort(faces)
    return faces
end

TweakMenus.listAvailableFontFaces = listAvailableFontFaces

local function openCustomColorDialog(ctx, tweak_key, opts, touchmenu_instance)
    local tr = ctx.tr
    local T = ctx.T
    local current = getParam(ctx, tweak_key, "font_color") or "default"
    local initial = Config.resolveFontColorHex(current) or ""

    local dialog
    dialog = InputDialog:new{
        title = tr("Enter hex color (e.g. #2B4C7E)"),
        input = initial,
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
                    local hex = Config.normalizeHexColor(dialog:getInputText())
                    if not hex then
                        ctx.notify(tr("Enter a valid hex color (e.g. #2B4C7E)"))
                        return
                    end
                    local config = ctx.getConfig(ctx.ui)
                    config.tweak_params[tweak_key] = config.tweak_params[tweak_key] or {}
                    config.tweak_params[tweak_key].font_color = hex
                    if opts and opts.auto_enable then
                        config.tweaks[tweak_key] = true
                    end
                    ctx.applyStyle(config)
                    ctx.notify(T(tr("Font color set to %1"), hex))
                    UIManager:close(dialog)
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
            },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function TweakMenus.fontColorItems(ctx, tweak_key, opts)
    local tr = ctx.tr
    local T = ctx.T
    local auto_enable = opts and opts.auto_enable == true
    local allow_when_disabled = opts and opts.allow_when_disabled == true

    local currentColor = function()
        return getParam(ctx, tweak_key, "font_color") or "default"
    end
    local isCustomHex = function()
        local val = currentColor()
        return val ~= "default" and FONT_COLOR_LABELS[val] == nil and Config.normalizeHexColor(val) ~= nil
    end
    local enabledFn = function()
        return allow_when_disabled or readConfig(ctx).tweaks[tweak_key] == true
    end
    local selectColor = function(value, touchmenu_instance)
        local config = ctx.getConfig(ctx.ui)
        config.tweak_params[tweak_key] = config.tweak_params[tweak_key] or {}
        config.tweak_params[tweak_key].font_color = value
        if auto_enable and value ~= "default" then
            config.tweaks[tweak_key] = true
        end
        ctx.applyStyle(config)
        if touchmenu_instance then touchmenu_instance:updateItems() end
    end

    local items = {
        {
            text = tr("Default"),
            radio = true,
            keep_menu_open = true,
            enabled_func = enabledFn,
            checked_func = function() return currentColor() == "default" end,
            callback = function(touchmenu_instance)
                selectColor("default", touchmenu_instance)
            end,
            separator = true,
        },
        {
            text_func = function()
                if isCustomHex() then
                    return T(tr("Custom hex color (%1)…"), currentColor())
                end
                return tr("Custom hex color…")
            end,
            radio = true,
            keep_menu_open = true,
            enabled_func = enabledFn,
            checked_func = isCustomHex,
            callback = function(touchmenu_instance)
                openCustomColorDialog(ctx, tweak_key, opts, touchmenu_instance)
            end,
            separator = true,
        },
    }

    for _, id in ipairs(GRAYSCALE_COLOR_IDS) do
        local hex = Config.FONT_COLOR_HEX[id]
        table.insert(items, {
            text = string.format("%s (%s)", tr(FONT_COLOR_LABELS[id] or id), hex),
            radio = true,
            keep_menu_open = true,
            enabled_func = enabledFn,
            checked_func = function() return currentColor() == id end,
            callback = function(touchmenu_instance)
                selectColor(id, touchmenu_instance)
            end,
        })
    end
    items[#items].separator = true

    for _, id in ipairs(READING_COLOR_IDS) do
        local hex = Config.FONT_COLOR_HEX[id]
        table.insert(items, {
            text = string.format("%s (%s)", tr(FONT_COLOR_LABELS[id] or id), hex),
            radio = true,
            keep_menu_open = true,
            enabled_func = enabledFn,
            checked_func = function() return currentColor() == id end,
            callback = function(touchmenu_instance)
                selectColor(id, touchmenu_instance)
            end,
        })
    end

    return items
end

local function buildDialogueFontModel(ctx)
    local tr = ctx.tr
    local T = ctx.T
    local currentFont = function()
        return Config.sanitizeFontFamily(getParam(ctx, "dialogue_style", "font_family"))
    end
    local selectFont = function(face, touchmenu_instance)
        local config = ctx.getConfig(ctx.ui)
        config.tweak_params.dialogue_style = config.tweak_params.dialogue_style or {}
        config.tweak_params.dialogue_style.font_family = face
        if face ~= "" then
            config.tweaks.dialogue_style = true
        end
        ctx.applyStyle(config)
        if touchmenu_instance then touchmenu_instance:updateItems() end

        if face ~= "" and ctx.hasDialogueClassMarkup and not ctx.hasDialogueClassMarkup()
                and ctx.canGenerateDialogueCopy and ctx.canGenerateDialogueCopy() then
            if ctx.processCurrentBookWithPrefs then
                ctx.processCurrentBookWithPrefs()
            else
                UIManager:show(ConfirmBox:new{
                    text = tr("Changing dialogue font requires generating a dialogue copy for this book. Generate a copy now without modifying the original book?"),
                    ok_text = tr("Generate & open"),
                    ok_callback = function()
                        if ctx.generateDialogueTaggedCopy then
                            ctx.generateDialogueTaggedCopy(touchmenu_instance)
                        end
                    end,
                    cancel_text = tr("Later"),
                })
            end
        end
    end

    local faces = listAvailableFontFaces(ctx)
    local ok_cre, cre = pcall(require, "libs/libkoreader-cre")
    cre = ok_cre and cre or nil
    local FontList = requireFontList()
    if FontList then ensureFontInfoLoaded(FontList) end
    local langs = preferredFontLangs(tr)

    local display_of = {}
    local display_counts = {}
    for _, face in ipairs(faces) do
        local label = resolveFontDisplayName(face, ctx, cre, FontList, langs)
        display_of[face] = label
        display_counts[label] = (display_counts[label] or 0) + 1
    end

    local entries = {}
    for _, face in ipairs(faces) do
        local label = display_of[face]
        if display_counts[label] > 1 and label ~= face then
            label = string.format("%s (%s)", label, face)
        end
        table.insert(entries, { face = face, label = label })
    end
    table.sort(entries, function(a, b)
        if a.label == b.label then return a.face < b.face end
        return a.label < b.label
    end)

    local active = currentFont()
    local active_listed = (active == "")
    for _, entry in ipairs(entries) do
        if entry.face == active then
            active_listed = true
            break
        end
    end

    local saved_entry = nil
    if not active_listed and active ~= "" then
        local active_label = resolveFontDisplayName(active, ctx, cre, FontList, langs)
        saved_entry = {
            face = active,
            label = T(tr("%1 (saved)"), active_label),
        }
    end

    return {
        currentFont = currentFont,
        selectFont = selectFont,
        entries = entries,
        active = active,
        saved_entry = saved_entry,
    }
end

function TweakMenus.openDialogueFontPicker(ctx, touchmenu_instance)
    local tr = ctx.tr
    local model = buildDialogueFontModel(ctx)

    local picker_items = {
        {
            face = "",
            label = tr("Follow body font"),
            use_own_font = false,
            is_selected = (model.active == ""),
            separator = true,
        },
    }
    if model.saved_entry then
        table.insert(picker_items, {
            face = model.saved_entry.face,
            label = model.saved_entry.label,
            use_own_font = false,
            is_selected = true,
        })
    end
    for _, entry in ipairs(model.entries) do
        table.insert(picker_items, {
            face = entry.face,
            label = entry.label,
            use_own_font = true,
            is_selected = (model.active == entry.face),
        })
    end
    if #model.entries == 0 then
        table.insert(picker_items, {
            face = "",
            label = tr("No additional fonts detected"),
            use_own_font = false,
            enabled = false,
        })
    end

    local dialog = FontPickerDialog:new{
        title = tr("Dialogue font"),
        items = picker_items,
        on_select = function(selected)
            model.selectFont(selected.face, touchmenu_instance)
        end,
    }
    UIManager:show(dialog)
end

function TweakMenus.dialogueFontItems(ctx)
    local tr = ctx.tr
    local model = buildDialogueFontModel(ctx)

    local items = {
        {
            text = tr("Follow body font"),
            radio = true,
            keep_menu_open = true,
            checked_func = function() return model.currentFont() == "" end,
            callback = function(touchmenu_instance)
                model.selectFont("", touchmenu_instance)
            end,
            separator = true,
        },
    }
    for _, entry in ipairs(model.entries) do
        local face = entry.face
        table.insert(items, {
            text = entry.label,
            radio = true,
            keep_menu_open = true,
            checked_func = function() return model.currentFont() == face end,
            callback = function(touchmenu_instance)
                model.selectFont(face, touchmenu_instance)
            end,
        })
    end
    if model.saved_entry then
        local saved_face = model.saved_entry.face
        table.insert(items, 2, {
            text = model.saved_entry.label,
            radio = true,
            keep_menu_open = true,
            checked_func = function() return model.currentFont() == saved_face end,
            callback = function(touchmenu_instance)
                model.selectFont(saved_face, touchmenu_instance)
            end,
        })
    end
    if #model.entries == 0 then
        table.insert(items, {
            text = tr("No additional fonts detected"),
            enabled = false,
        })
    end
    return items
end

local function openCustomTintColorDialog(ctx, touchmenu_instance)
    local tr = ctx.tr
    local T = ctx.T
    local current = Config.normalizeTintColor(getParam(ctx, "dialogue_style", "tint_color"))
    local initial = Config.resolveTintColorHex(current) or ""

    local dialog
    dialog = InputDialog:new{
        title = tr("Enter hex color (e.g. #2B4C7E)"),
        input = initial,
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
                    local hex = Config.normalizeHexColor(dialog:getInputText())
                    if not hex then
                        ctx.notify(tr("Enter a valid hex color (e.g. #2B4C7E)"))
                        return
                    end
                    local config = ctx.getConfig(ctx.ui)
                    config.tweak_params.dialogue_style = config.tweak_params.dialogue_style or {}
                    config.tweak_params.dialogue_style.tint_color = hex
                    config.tweak_params.dialogue_style.tint = true
                    ctx.applyStyle(config)
                    ctx.notify(T(tr("Background tint color set to %1"), hex))
                    UIManager:close(dialog)
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
            },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function TweakMenus.dialogueTintColorItems(ctx)
    local tr = ctx.tr
    local T = ctx.T
    local isTintOn = function()
        return getParam(ctx, "dialogue_style", "tint") == true
    end
    local currentColor = function()
        return Config.normalizeTintColor(getParam(ctx, "dialogue_style", "tint_color"))
    end
    local isCustomHex = function()
        local val = currentColor()
        return val ~= "gray" and TINT_COLOR_LABELS[val] == nil and Config.normalizeHexColor(val) ~= nil
    end
    local selectColor = function(value, touchmenu_instance)
        setParam(ctx, "dialogue_style", "tint_color", value)
        if touchmenu_instance then touchmenu_instance:updateItems() end
    end

    local items = {
        {
            text = tr("Default gray"),
            radio = true,
            keep_menu_open = true,
            enabled_func = isTintOn,
            checked_func = function() return currentColor() == "gray" end,
            callback = function(touchmenu_instance)
                selectColor("gray", touchmenu_instance)
            end,
            separator = true,
        },
        {
            text_func = function()
                if isCustomHex() then
                    return T(tr("Custom hex color (%1)…"), currentColor())
                end
                return tr("Custom hex color…")
            end,
            radio = true,
            keep_menu_open = true,
            enabled_func = isTintOn,
            checked_func = isCustomHex,
            callback = function(touchmenu_instance)
                openCustomTintColorDialog(ctx, touchmenu_instance)
            end,
            separator = true,
        },
    }

    for _, id in ipairs(READING_TINT_COLOR_IDS) do
        local hex = Config.TINT_COLOR_HEX[id]
        table.insert(items, {
            text = string.format("%s (%s)", tr(TINT_COLOR_LABELS[id] or id), hex),
            radio = true,
            keep_menu_open = true,
            enabled_func = isTintOn,
            checked_func = function() return currentColor() == id end,
            callback = function(touchmenu_instance)
                selectColor(id, touchmenu_instance)
            end,
        })
    end

    return items
end

function TweakMenus.dialogueTintItems(ctx)
    local tr = ctx.tr
    local T = ctx.T
    local O = CSSTemplates.tweak_options
    local isTintOn = function()
        return getParam(ctx, "dialogue_style", "tint") == true
    end
    local currentLevel = function()
        return getParam(ctx, "dialogue_style", "tint_level") or "light"
    end
    local currentColor = function()
        return Config.normalizeTintColor(getParam(ctx, "dialogue_style", "tint_color"))
    end
    local currentHeight = function()
        return Config.normalizeTintHeight(getParam(ctx, "dialogue_style", "tint_height"))
    end

    local items = {
        {
            text_func = function()
                local on = isTintOn()
                return T(tr("%1: %2"), tr("Enable background tint"),
                    on and tr("Enabled") or tr("Disabled"))
            end,
            keep_menu_open = true,
            checked_func = isTintOn,
            callback = function(touchmenu_instance)
                setParam(ctx, "dialogue_style", "tint", not isTintOn())
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
            separator = true,
        },
    }

    for _, level in ipairs(O.tint_level) do
        table.insert(items, {
            text = tr(TINT_LEVEL_LABELS[level] or level),
            radio = true,
            keep_menu_open = true,
            enabled_func = isTintOn,
            checked_func = function() return currentLevel() == level end,
            callback = function(touchmenu_instance)
                setParam(ctx, "dialogue_style", "tint_level", level)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        })
    end
    items[#items].separator = true

    table.insert(items, {
        text_func = function()
            return T(tr("Background tint color: %1"), formatTintColorLabel(tr, currentColor()))
        end,
        enabled_func = isTintOn,
        sub_item_table_func = function() return TweakMenus.dialogueTintColorItems(ctx) end,
    })

    table.insert(items, {
        text_func = function()
            return T(tr("Background tint height: %1"), string.format("%d%%", currentHeight()))
        end,
        keep_menu_open = true,
        enabled_func = isTintOn,
        callback = function(touchmenu_instance)
            UIManager:show(SpinWidget:new{
                title_text = tr("Background tint height"),
                value = currentHeight(),
                value_min = Config.TINT_HEIGHT_MIN,
                value_max = Config.TINT_HEIGHT_MAX,
                value_step = 5,
                value_hold_step = 10,
                unit = "%",
                default_value = Config.TINT_HEIGHT_DEFAULT,
                ok_always_enabled = true,
                callback = function(spin)
                    setParam(ctx, "dialogue_style", "tint_height",
                        Config.normalizeTintHeight(spin.value))
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
            })
        end,
    })

    return items
end

function TweakMenus.firstLineIndentItem(ctx)
    local tr = ctx.tr
    local T = ctx.T
    local O = CSSTemplates.tweak_options
    local current = function()
        return getParam(ctx, "first_line_indent", "indent") or "keep"
    end

    local items = {}
    for _, value in ipairs(O.indent) do
        table.insert(items, {
            text = tr(INDENT_LABELS[value] or value),
            radio = true,
            keep_menu_open = true,
            checked_func = function() return current() == value end,
            callback = function(touchmenu_instance)
                local config = ctx.getConfig(ctx.ui)
                config.tweak_params.first_line_indent = config.tweak_params.first_line_indent or {}
                config.tweak_params.first_line_indent.indent = value
                -- "Follow book" is the no-op state: keep the flag off so the CSS
                -- template is skipped entirely instead of emitting an empty rule.
                config.tweaks.first_line_indent = (value ~= "keep")
                ctx.applyStyle(config)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        })
    end

    return {
        text_func = function()
            return T(tr("First-line indent: %1"), tr(INDENT_LABELS[current()] or current()))
        end,
        sub_item_table = items,
    }
end

function TweakMenus.textAlignItem(ctx)
    local tr = ctx.tr
    local T = ctx.T
    local O = CSSTemplates.tweak_options
    local current = function()
        return getParam(ctx, "text_align", "align") or "keep"
    end

    local items = {}
    for _, value in ipairs(O.align) do
        table.insert(items, {
            text = tr(ALIGN_LABELS[value] or value),
            radio = true,
            keep_menu_open = true,
            checked_func = function() return current() == value end,
            callback = function(touchmenu_instance)
                local config = ctx.getConfig(ctx.ui)
                config.tweak_params.text_align = config.tweak_params.text_align or {}
                config.tweak_params.text_align.align = value
                config.tweaks.text_align = (value ~= "keep")
                ctx.applyStyle(config)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        })
    end

    return {
        text_func = function()
            return T(tr("Text alignment: %1"), tr(ALIGN_LABELS[current()] or current()))
        end,
        sub_item_table = items,
    }
end

function TweakMenus.tweakSubItems(ctx, key)
    local tr = ctx.tr
    local T = ctx.T
    local O = CSSTemplates.tweak_options
    local lineStyle = function()
        return paramRadio(ctx, key, "line_style", O.line_style,
            function(v) return tr(LINE_STYLE_LABELS[v]) end)
    end

    if key == "header_border" then
        return {
            tweakEnableItem(ctx, key, "Chapter title"),
            { text = tr("Border position"),
              enabled_func = function() return readConfig(ctx).tweaks[key] == true end,
              sub_item_table = paramRadio(ctx, key, "border", O.border,
                  function(v) return tr(BORDER_LABELS[v]) end) },
            { text = tr("Line style"),
              enabled_func = function()
                  return readConfig(ctx).tweaks[key] == true
                      and getParam(ctx, key, "border") ~= "none"
              end,
              sub_item_table = lineStyle() },
            paramSpin(ctx, key, "thickness",
                { label = "Line thickness: %1", title = "Header line thickness",
                  min = 1, max = 5, unit = "px",
                  extra_enabled = function() return getParam(ctx, key, "border") ~= "none" end }),
            paramToggle(ctx, key, "centered", "Center headers"),
            paramToggle(ctx, key, "include_centered", "Also style centered paragraphs"),
            paramToggle(ctx, key, "bold", "Bold"),
            { text = tr("Chapter title size"),
              enabled_func = function() return readConfig(ctx).tweaks[key] == true end,
              sub_item_table = paramRadio(ctx, key, "title_size", O.title_size,
                  function(v) return tr(TITLE_SIZE_LABELS[v]) end) },
            { text = tr("Chapter title spacing"),
              enabled_func = function() return readConfig(ctx).tweaks[key] == true end,
              sub_item_table = paramRadio(ctx, key, "title_spacing", O.title_spacing,
                  function(v) return tr(TITLE_SPACING_LABELS[v]) end) },
        }
    elseif key == "blockquote_box" then
        return {
            tweakEnableItem(ctx, key, "Blockquote"),
            paramSpin(ctx, key, "bar",
                { label = "Left bar thickness: %1", title = "Left bar thickness",
                  min = 0, max = 10, unit = "px" }),
            { text = tr("Background tint"),
              enabled_func = function() return readConfig(ctx).tweaks[key] == true end,
              sub_item_table = paramRadio(ctx, key, "tint", O.tint,
                  function(v) return tr(TINT_LABELS[v]) end) },
            paramToggle(ctx, key, "italic", "Italic text"),
        }
    elseif key == "body_color" then
        return {
            tweakEnableItem(ctx, key, "Body font color"),
            {
                text_func = function()
                    local val = getParam(ctx, "body_color", "font_color") or "default"
                    return T(tr("Font color: %1"), formatFontColorLabel(tr, val))
                end,
                sub_item_table_func = function()
                    return TweakMenus.fontColorItems(ctx, "body_color", {
                        auto_enable = true,
                        allow_when_disabled = true,
                    })
                end,
            },
            paramToggle(ctx, key, "include_headings", "Also color chapter headings"),
        }
    elseif key == "dialogue_style" then
        local items = {}
        local doc_file = ctx.ui and ctx.ui.document and ctx.ui.document.file

        table.insert(items, tweakEnableItem(ctx, key, "Dialogue styling"))
        table.insert(items, {
            text_func = function()
                local font = Config.sanitizeFontFamily(getParam(ctx, "dialogue_style", "font_family"))
                local label = font ~= "" and resolveFontDisplayName(font, ctx) or tr("Follow body font")
                return T(tr("Dialogue font: %1"), label)
            end,
            keep_menu_open = true,
            enabled_func = function() return readConfig(ctx).tweaks[key] == true end,
            callback = function(touchmenu_instance)
                TweakMenus.openDialogueFontPicker(ctx, touchmenu_instance)
            end,
        })
        table.insert(items, {
            text_func = function()
                local val = getParam(ctx, "dialogue_style", "font_color") or "default"
                return T(tr("Font color: %1"), formatFontColorLabel(tr, val))
            end,
            enabled_func = function() return readConfig(ctx).tweaks[key] == true end,
            sub_item_table_func = function() return TweakMenus.fontColorItems(ctx, "dialogue_style") end,
        })
        table.insert(items, {
            text_func = function()
                local on = getParam(ctx, "dialogue_style", "tint") == true
                local level = getParam(ctx, "dialogue_style", "tint_level") or "light"
                local tint_color = getParam(ctx, "dialogue_style", "tint_color")
                local tint_height = getParam(ctx, "dialogue_style", "tint_height")
                return T(tr("Font background tint: %1"),
                    formatTintSummary(tr, on, level, tint_color, tint_height))
            end,
            keep_menu_open = true,
            enabled_func = function() return readConfig(ctx).tweaks[key] == true end,
            checked_func = function() return getParam(ctx, "dialogue_style", "tint") == true end,
            checkmark_callback = function(touchmenu_instance)
                setParam(ctx, "dialogue_style", "tint", not getParam(ctx, "dialogue_style", "tint"))
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
            sub_item_table_func = function() return TweakMenus.dialogueTintItems(ctx) end,
        })
        table.insert(items, paramToggle(ctx, key, "bold", "Font bold"))
        table.insert(items, paramToggle(ctx, key, "italic", "Font italic"))
        items[#items].separator = true

        if EpubDialogueTagger.isTaggedCopy(doc_file) then
            table.insert(items, {
                text = tr("Dialogue copy active"),
                enabled_func = function() return false end,
            })
            table.insert(items, {
                text = tr("Return to original book…"),
                keep_menu_open = false,
                callback = function(touchmenu_instance)
                    UIManager:show(ConfirmBox:new{
                        text = tr("Return to original book? Auto-opening the dialogue copy will be paused."),
                        ok_text = tr("Return to original"),
                        ok_callback = function()
                            if ctx.returnToOriginalBook then
                                ctx.returnToOriginalBook(touchmenu_instance)
                            end
                        end,
                        cancel_text = tr("Cancel"),
                    })
                end,
            })
            table.insert(items, {
                text = tr("Regenerate dialogue copy…"),
                keep_menu_open = true,
                enabled_func = function()
                    return ctx.canGenerateDialogueCopy and ctx.canGenerateDialogueCopy() or false
                end,
                callback = function(touchmenu_instance)
                    if ctx.regenerateDialogueTaggedCopy then
                        ctx.regenerateDialogueTaggedCopy(touchmenu_instance)
                    end
                end,
            })
        elseif ctx.hasDialogueTagMarker and ctx.hasDialogueTagMarker() then
            table.insert(items, {
                text = tr("Dialogue copy active"),
                enabled_func = function() return false end,
            })
            table.insert(items, {
                text = tr("Export copy to folder…"),
                keep_menu_open = true,
                enabled_func = function()
                    return type(doc_file) == "string" and doc_file:lower():match("%.epub$") ~= nil
                end,
                callback = function()
                    BatchCopySettings.exportCurrentBook(ctx)
                end,
            })
        elseif ctx.hasExistingDialogueCopy and ctx.hasExistingDialogueCopy() then
            table.insert(items, {
                text = tr("Auto-open dialogue copy"),
                keep_menu_open = true,
                checked_func = function()
                    return ctx.isAutoOpenDialogueCopyEnabled and ctx.isAutoOpenDialogueCopyEnabled()
                end,
                callback = function(touchmenu_instance)
                    if ctx.setAutoOpenDialogueCopyEnabled then
                        ctx.setAutoOpenDialogueCopyEnabled(not ctx.isAutoOpenDialogueCopyEnabled())
                    end
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
            })
            table.insert(items, {
                text = tr("Open dialogue copy"),
                keep_menu_open = false,
                callback = function(touchmenu_instance)
                    if ctx.openDialogueTaggedCopy then
                        ctx.openDialogueTaggedCopy(touchmenu_instance)
                    end
                end,
            })
            table.insert(items, {
                text = tr("Regenerate dialogue copy…"),
                keep_menu_open = true,
                enabled_func = function()
                    return ctx.canGenerateDialogueCopy and ctx.canGenerateDialogueCopy() or false
                end,
                callback = function(touchmenu_instance)
                    if ctx.regenerateDialogueTaggedCopy then
                        ctx.regenerateDialogueTaggedCopy(touchmenu_instance)
                    end
                end,
            })
        else
            table.insert(items, {
                text = tr("Generate dialogue copy…"),
                enabled_func = function()
                    return ctx.canGenerateDialogueCopy and ctx.canGenerateDialogueCopy() or false
                end,
                callback = function(touchmenu_instance)
                    if ctx.generateDialogueTaggedCopy then
                        ctx.generateDialogueTaggedCopy(touchmenu_instance)
                    end
                end,
            })
            table.insert(items, {
                text = tr("Export copy to folder…"),
                keep_menu_open = true,
                enabled_func = function()
                    return type(doc_file) == "string" and doc_file:lower():match("%.epub$") ~= nil
                end,
                callback = function()
                    BatchCopySettings.exportCurrentBook(ctx)
                end,
            })
            table.insert(items, {
                text = tr("Overwrite this book (with backup)…"),
                keep_menu_open = true,
                enabled_func = function()
                    return type(doc_file) == "string" and doc_file:lower():match("%.epub$") ~= nil
                end,
                callback = function()
                    BatchCopySettings.overwriteCurrentBook(ctx)
                end,
            })
        end

        table.insert(items, {
            text = tr("Batch process folder…"),
            sub_item_table_func = function() return BatchCopySettings.items(ctx) end,
        })

        local cached_summary = nil
        local function getCacheSummary(force)
            if force or cached_summary == nil then
                cached_summary = ctx.getDialogueCacheSummary and ctx.getDialogueCacheSummary()
                    or { count = 0, total_bytes = 0 }
            end
            return cached_summary
        end
        table.insert(items, {
            text_func = function()
                local info = getCacheSummary(false)
                if info and info.count > 0 then
                    return T(tr("Clear dialogue copy cache (%1, %2 MB)…"),
                        tostring(info.count), string.format("%.1f", info.total_bytes / (1024 * 1024)))
                end
                return tr("Clear dialogue copy cache…")
            end,
            keep_menu_open = true,
            enabled_func = function()
                local info = getCacheSummary(false)
                return info ~= nil and info.count > 0
            end,
            callback = function(touchmenu_instance)
                local info = getCacheSummary(true)
                if not info or info.count == 0 then return end
                UIManager:show(ConfirmBox:new{
                    text = T(tr("Delete %1 cached dialogue copy/copies (%2 MB)? Original books will not be affected."),
                        tostring(info.count), string.format("%.1f", info.total_bytes / (1024 * 1024))),
                    ok_text = tr("Delete"),
                    ok_callback = function()
                        if ctx.clearDialogueCache then
                            ctx.clearDialogueCache()
                        end
                        cached_summary = nil
                        if touchmenu_instance then touchmenu_instance:updateItems() end
                    end,
                    cancel_text = tr("Cancel"),
                })
            end,
        })
        return items
    elseif key == "chapter_pagebreak" then
        return {
            tweakEnableItem(ctx, key, "Chapter page break"),
            paramToggle(ctx, key, "include_centered", "Also break on centered paragraphs"),
        }
    elseif key == "paragraph_spacing" then
        return {
            tweakEnableItem(ctx, key, "Paragraph spacing"),
            paramSpin(ctx, key, "gap",
                { label = "Paragraph gap: %1", title = "Paragraph spacing",
                  min = 0, max = 1.5, step = 0.05, hold_step = 0.1,
                  precision = "%.2f", unit = "em" }),
        }
    elseif key == "drop_caps" then
        return {
            tweakEnableItem(ctx, key, "Drop caps"),
            paramSpin(ctx, key, "scale",
                { label = "Size: %1", title = "Drop cap size",
                  min = 1.5, max = 3.5, step = 0.1, hold_step = 0.5,
                  precision = "%.1f", unit = "em" }),
            paramToggle(ctx, key, "bold", "Bold"),
        }
    end
    return nil
end

local HAS_SUBMENU = {
    header_border = true,
    blockquote_box = true,
    body_color = true,
    dialogue_style = true,
    chapter_pagebreak = true,
    paragraph_spacing = true,
    drop_caps = true,
}

function TweakMenus.tweakItems(ctx, options)
    local tr = ctx.tr
    local items = {}
    for _, option in ipairs(options or {}) do
        local key = option.key
        local has_sub = HAS_SUBMENU[key] == true
        local is_dialogue = key == "dialogue_style"
        local checked = is_dialogue
            and function() return TweakMenus.dialogueActive(ctx) end
            or function() return readConfig(ctx).tweaks[key] == true end
        local toggle = function(touchmenu_instance)
            if is_dialogue then
                TweakMenus.toggleDialogue(ctx)
            else
                local config = ctx.getConfig(ctx.ui)
                config.tweaks[key] = not config.tweaks[key]
                ctx.applyStyle(config)
            end
            if touchmenu_instance then touchmenu_instance:updateItems() end
        end
        table.insert(items, {
            text = tr(option.text),
            keep_menu_open = true,
            checked_func = checked,
            checkmark_callback = has_sub and toggle or nil,
            callback = not has_sub and toggle or nil,
            sub_item_table_func = has_sub and function()
                return TweakMenus.tweakSubItems(ctx, key)
            end or nil,
        })
    end
    return items
end

return TweakMenus
