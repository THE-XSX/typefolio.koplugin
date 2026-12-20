-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

-- typefolio.koplugin/main.lua
-- 文笺 / Type Folio: underline and typesetting tweaks for CRE books, applied
-- through KOReader's official Style tweaks mechanism (a generated
-- styletweaks/99_typefolio.css enabled per book via doc_settings).
local item_path = debug.getinfo(1, "S").source:sub(2)
local PLUGIN_ROOT = item_path:match("(.*[/\\]typefolio%.koplugin[/\\])") or item_path:match("(.*[/\\])") or "plugins/typefolio.koplugin/"

local ModuleLoader = dofile(PLUGIN_ROOT .. "core/module_loader.lua")
local CSSTemplates = ModuleLoader.load(PLUGIN_ROOT, "css/css_templates.lua")
local BookContext = ModuleLoader.load(PLUGIN_ROOT, "core/book_context.lua")
local EpubDialogueTagger = ModuleLoader.load(PLUGIN_ROOT, "tools/epub_dialogue_tagger.lua")
local EpubBatch = ModuleLoader.load(PLUGIN_ROOT, "tools/epub_batch.lua")
local Painter = ModuleLoader.load(PLUGIN_ROOT, "painters/painter.lua")
local HeaderPainter = ModuleLoader.load(PLUGIN_ROOT, "painters/header_painter.lua")
local FooterPainter = ModuleLoader.load(PLUGIN_ROOT, "painters/footer_painter.lua")
local Config = ModuleLoader.load(PLUGIN_ROOT, "core/config.lua")
local Engine = ModuleLoader.load(PLUGIN_ROOT, "core/engine.lua")
local VerticalEngine = ModuleLoader.load(PLUGIN_ROOT, "core/vertical_engine.lua")
local MenuPreview = ModuleLoader.load(PLUGIN_ROOT, "core/menu_preview.lua")
local KOReaderSettings = ModuleLoader.load(PLUGIN_ROOT, "core/koreader_settings.lua")
local PresetCodec = ModuleLoader.load(PLUGIN_ROOT, "css/preset_codec.lua")
local Settings = ModuleLoader.load(PLUGIN_ROOT, "settings/init.lua")
local TweakMenus = ModuleLoader.load(PLUGIN_ROOT, "settings/tweak_menus.lua")
local BatchCopySettings = ModuleLoader.load(PLUGIN_ROOT, "settings/batch_copy.lua")
local Onboarding = ModuleLoader.load(PLUGIN_ROOT, "settings/onboarding.lua")
local Updater = ModuleLoader.load(PLUGIN_ROOT, "tools/updater.lua")
local UpdaterMenu = ModuleLoader.load(PLUGIN_ROOT, "settings/updater_menu.lua")
local I18n = ModuleLoader.load(PLUGIN_ROOT, "i18n/i18n.lua")
local tr = I18n.new(PLUGIN_ROOT, { language_setting = "typefolio_language" })
local PLUGIN_VERSION = (dofile(PLUGIN_ROOT .. "_meta.lua") or {}).version or "0.0.0"

local CenterContainer = require("ui/widget/container/centercontainer")
local ButtonDialog = require("ui/widget/buttondialog")
local DataStorage = require("datastorage")
local Device = require("device")
local Dispatcher = require("dispatcher")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local Screen = Device.screen
local T = require("ffi/util").template
local io = require("io")

local CONFIG_KEY = "typefolio_config"
local TWEAK_ID = "99_typefolio.css"
local CUSTOM_PRESETS_KEY = "typefolio_custom_presets"
local DEFAULT_NEW_BOOK_PRESET_KEY = "typefolio_default_new_book_preset"
local PRESET_FOLDER_NAME = "typefolio_presets"
local PREVIEW_ON_CHANGE_KEY = "typefolio_preview_on_change"
local BATCH_SETTINGS_KEY = "typefolio_batch_settings"
local UPDATER_SETTINGS_KEY = "typefolio_updater"
local SKIP_DIALOGUE_PROMPT_KEY = "typefolio_skip_dialogue_prompt"

local DIALOGUE_SYNC_KEYS = {
    "bookmark",
    "percent_finished",
    "last_percent",
    "page",
    "last_page",
    "summary",
    "stats",
    "bookmarks",
    "highlights",
    "font_face",
    "font_size",
}

local function getStyleTweaksFolder()
    return DataStorage:getDataDir() .. "/styletweaks/"
end

local function previewOnChangeEnabled()
    return G_reader_settings:readSetting(PREVIEW_ON_CHANGE_KEY) ~= false
end

local function setPreviewOnChangeEnabled(enabled)
    G_reader_settings:saveSetting(PREVIEW_ON_CHANGE_KEY, enabled and true or false)
end

local function getUpdaterSettings()
    return G_reader_settings:readSetting(UPDATER_SETTINGS_KEY)
end

local function saveUpdaterSettings(val)
    G_reader_settings:saveSetting(UPDATER_SETTINGS_KEY, val)
    G_reader_settings:flush()
end

local function saveCssToStyleTweaks(css)
    local folder = getStyleTweaksFolder()
    util.makePath(folder)
    local file = io.open(folder .. TWEAK_ID, "w")
    if file then
        file:write(css)
        file:close()
    end
end

local function getConfig(ui)
    local config = ui and ui.doc_settings and ui.doc_settings:readSetting(CONFIG_KEY)
    return Config.normalize(config)
end

local function getCustomPresets()
    local t = G_reader_settings:readSetting(CUSTOM_PRESETS_KEY)
    return type(t) == "table" and t or {}
end

local function getDefaultNewBookPreset()
    local name = G_reader_settings:readSetting(DEFAULT_NEW_BOOK_PRESET_KEY)
    if type(name) ~= "string" or name == "" then return nil end
    local presets = getCustomPresets()
    if presets[name] == nil then return nil end
    return name
end

local function setDefaultNewBookPreset(name)
    if type(name) == "string" and name ~= "" then
        G_reader_settings:saveSetting(DEFAULT_NEW_BOOK_PRESET_KEY, name)
    else
        G_reader_settings:delSetting(DEFAULT_NEW_BOOK_PRESET_KEY)
    end
end

local function saveCustomPreset(name, config, ui)
    local presets = getCustomPresets()
    local full_config = Config.clone(config)
    if ui and ui.doc_settings
            and (type(full_config.koreader_settings) ~= "table"
                or next(full_config.koreader_settings) == nil) then
        full_config.koreader_settings = KOReaderSettings.capture(ui)
    end
    presets[name] = full_config
    G_reader_settings:saveSetting(CUSTOM_PRESETS_KEY, presets)
end

local function deleteCustomPreset(name)
    local presets = getCustomPresets()
    presets[name] = nil
    G_reader_settings:saveSetting(CUSTOM_PRESETS_KEY, presets)
    if G_reader_settings:readSetting(DEFAULT_NEW_BOOK_PRESET_KEY) == name then
        G_reader_settings:delSetting(DEFAULT_NEW_BOOK_PRESET_KEY)
    end
end

local function renameCustomPreset(old_name, new_name)
    local presets = getCustomPresets()
    if not presets[old_name] or new_name == "" or presets[new_name] then return false end
    presets[new_name] = presets[old_name]
    presets[old_name] = nil
    G_reader_settings:saveSetting(CUSTOM_PRESETS_KEY, presets)
    if G_reader_settings:readSetting(DEFAULT_NEW_BOOK_PRESET_KEY) == old_name then
        G_reader_settings:saveSetting(DEFAULT_NEW_BOOK_PRESET_KEY, new_name)
    end
    return true
end

local TWEAK_ORDER = {
    "body_color",
    "paragraph_spacing",
    "first_line_indent",
    "text_align",
    "header_border",
    "chapter_pagebreak",
    "blockquote_box",
    "drop_caps",
    "dialogue_style",
}

local function buildTweakCss(config)
    if not config then return "" end
    local tweaks = config.tweaks or {}
    local parts = {}
    local emitted = {}
    local function appendTweak(key)
        local template = CSSTemplates.layout_tweaks[key]
        if tweaks[key] and template then
            local css = template(config.tweak_params[key])
            if css and css ~= "" then table.insert(parts, css) end
        end
    end
    for _, key in ipairs(TWEAK_ORDER) do
        emitted[key] = true
        appendTweak(key)
    end
    local extra_keys = {}
    for key, enabled in pairs(tweaks) do
        if enabled and not emitted[key] then
            table.insert(extra_keys, key)
        end
    end
    table.sort(extra_keys)
    for _, key in ipairs(extra_keys) do
        appendTweak(key)
    end
    return table.concat(parts, "\n\n")
end

local function setTweakEnabled(ui, enabled, persist)
    if not ui then return end

    if ui.styletweak then
        ui.styletweak.doc_tweaks[TWEAK_ID] = enabled
    end

    if ui.doc_settings then
        local existing = ui.doc_settings:readSetting("style_tweaks")
        local cur_val = type(existing) == "table" and existing[TWEAK_ID] or nil
        if persist ~= false or (cur_val ~= nil and cur_val ~= enabled) then
            local tweaks = type(existing) == "table" and existing or {}
            tweaks[TWEAK_ID] = enabled
            ui.doc_settings:saveSetting("style_tweaks", tweaks)
        end
    end
end

local function applyStyle(self, config, opts)
    if not (self.ui and self.ui.doc_settings) then return end
    if not self.engine then self:_initEngine() end
    local persist = not (opts and (opts.skip_persist or opts.persist == false))
    if config and type(config.koreader_settings) == "table" and next(config.koreader_settings) ~= nil then
        if persist then
            KOReaderSettings.restore(self.ui, config.koreader_settings)
        end
        config = Config.clone(config)
        config.koreader_settings = {}
    end
    local result = self.engine:apply(config, { persist = persist })
    self._cached_config = result.config
    local header_on = result.config and result.config.custom_header
        and result.config.custom_header.enabled == true
    local footer_on = result.config and result.config.custom_footer
        and result.config.custom_footer.enabled == true
    if self._last_header_enabled == nil or self._last_header_enabled ~= header_on then
        KOReaderSettings.syncNativeHeaderBar(self.ui, header_on)
        self._last_header_enabled = header_on
    end
    if self._last_footer_enabled == nil or self._last_footer_enabled ~= footer_on then
        KOReaderSettings.syncNativeFooterBar(self.ui, footer_on)
        self._last_footer_enabled = footer_on
    end
    return result
end

local function getPresetFolder()
    return DataStorage:getDataDir() .. "/" .. PRESET_FOLDER_NAME
end

local function safePresetFilename(name)
    local filename = name:gsub("[%c<>:\"/\\|%?%*]", "_"):gsub("%s+", "_")
    filename = filename:gsub("^%.*", ""):gsub("_+", "_")
    if filename == "" then filename = "typefolio_preset" end
    return filename .. ".typefolio.json"
end

local function writePresetFile(name, config, ui)
    local folder = getPresetFolder()
    local ok, err = util.makePath(folder)
    if not ok then return nil, err end
    local full_config = Config.clone(config)
    if ui and ui.doc_settings and (type(full_config.koreader_settings) ~= "table" or next(full_config.koreader_settings) == nil) then
        full_config.koreader_settings = KOReaderSettings.capture(ui)
    end
    local encoded_ok, text = pcall(PresetCodec.encode, name, full_config, PLUGIN_VERSION)
    if not encoded_ok then return nil, text end
    local path = folder .. "/" .. safePresetFilename(name)
    local file, open_err = io.open(path, "w")
    if not file then return nil, open_err end
    file:write(text)
    file:close()
    return path
end

local function readPresetFile(path)
    local file, err = io.open(path, "r")
    if not file then return nil, err end
    local text = file:read("*a")
    file:close()
    return PresetCodec.decode(text)
end

local function deletePresetFile(filename)
    if type(filename) ~= "string" or filename:find("[/\\]") then return false, "invalid filename" end
    if not filename:match("%.typefolio%.json$") then return false, "not a preset file" end
    local ok, err = os.remove(getPresetFolder() .. "/" .. filename)
    if not ok then return false, err end
    return true
end

local function listPresetFiles()
    local folder = getPresetFolder()
    util.makePath(folder)
    local files = {}
    local ok, iterator, state = pcall(lfs.dir, folder)
    if not ok or not iterator then return files end
    for filename in iterator, state do
        if filename:match("%.typefolio%.json$") then table.insert(files, filename) end
    end
    table.sort(files)
    return files
end

local function uniquePresetName(name, presets)
    if not presets[name] then return name end
    local index = 2
    while presets[string.format("%s (%d)", name, index)] do index = index + 1 end
    return string.format("%s (%d)", name, index)
end

local EFFECT_LABELS = {
    body_color = "Body font color",
    dialogue_style = "Dialogue highlight",
    blockquote_box = "Blockquote decoration",
    header_border = "Chapter heading decoration",
    chapter_pagebreak = "Chapter page break",
    paragraph_spacing = "Paragraph spacing",
    first_line_indent = "First-line indent",
    text_align = "Text alignment",
    drop_caps = "Newspaper drop caps",
}

local function enabledEffects(config)
    local effects = {}
    for key, enabled in pairs(config.tweaks or {}) do
        if enabled then table.insert(effects, tr(EFFECT_LABELS[key] or key)) end
    end
    if config.vertical_layout and config.vertical_layout.enabled then
        table.insert(effects, tr("Vertical typesetting"))
    end
    table.sort(effects)
    return #effects > 0 and table.concat(effects, ", ") or tr("None")
end

local function notify(text)
    UIManager:show(Notification:new{ text = text })
end

local function showInfo(text)
    UIManager:show(InfoMessage:new{ text = text })
end

local TypeFolio = WidgetContainer:extend{
    name = "typefolio",
    is_doc_only = false,
}

function TypeFolio:_isFileManager()
    return self.ui ~= nil and self.ui.file_chooser ~= nil and self.ui.document == nil
end

function TypeFolio:_getReadonlyConfig(ui)
    local target_ui = ui or self.ui
    if target_ui == self.ui and self._cached_config ~= nil then
        return self._cached_config
    end
    local cfg = getConfig(target_ui)
    if target_ui == self.ui then
        self._cached_config = cfg
    end
    return cfg
end

function TypeFolio:_initEngine()
    if self.engine then return end
    self.engine = Engine.new({
        config = Config,
        painter_available = function() return self.painter ~= nil end,
        build_tweak_css = buildTweakCss,
        persist = function(config)
            self.ui.doc_settings:saveSetting(CONFIG_KEY, config)
        end,
        apply_css = function(css, enabled, changed, persist)
            local was_enabled = self.ui.styletweak and self.ui.styletweak.doc_tweaks
                and self.ui.styletweak.doc_tweaks[TWEAK_ID] == true
            setTweakEnabled(self.ui, enabled, persist)
            if changed then
                saveCssToStyleTweaks(css)
                if self.ui.styletweak and (enabled or was_enabled) then
                    self.ui.styletweak:updateCssText(true)
                end
            end
        end,
        apply_vertical = function(config, vopts)
            local vert_on = config.vertical_layout and config.vertical_layout.enabled == true
            if self.book_context then
                self.book_context:setVerticalState(vert_on)
            end
            if self.vertical_engine then
                self.vertical_engine:apply(config, vopts)
            end
        end,
        apply_painter = function(enabled, config)
            if self.painter then
                self.painter.enabled = enabled
                self.painter:setConfig(config)
            end
            if self.header_painter then self.header_painter:setConfig(config) end
            if self.footer_painter then self.footer_painter:setConfig(config) end
            if self.book_context then self.book_context:invalidate("config_apply") end
        end,
        refresh = function()
            UIManager:setDirty(self.ui.view and self.ui.view.dialog, "partial")
        end,
    })
end

function TypeFolio:startOnboarding()
    if self._onboarding_session and not self._onboarding_session.closed then
        self._onboarding_session:cancel()
    end
    local ctx = self:_buildContext()
    self._onboarding_session = Onboarding.start(ctx, {
        mark_done = function(ver)
            G_reader_settings:saveSetting(Onboarding.SETTING_KEY, ver)
            G_reader_settings:flush()
        end,
        on_done = function(session)
            if self._onboarding_session == session then
                self._onboarding_session = nil
            end
        end,
    })
    return self._onboarding_session
end

function TypeFolio:_maybeScheduleOnboarding()
    if self._onboarding_scheduled then return end
    if self._onboarding_session and not self._onboarding_session.closed then return end
    if not Onboarding.shouldRun(function(key) return G_reader_settings:readSetting(key) end) then
        return
    end
    local target_ui = self.ui
    self._onboarding_scheduled = true
    UIManager:scheduleIn(0.3, function()
        self._onboarding_scheduled = nil
        if self.ui ~= target_ui or not (self.ui and self.ui.document) or self.ui.paging then
            return
        end
        if self._switching_to_copy then return end
        if not Onboarding.shouldRun(function(key) return G_reader_settings:readSetting(key) end) then
            return
        end
        self:startOnboarding()
    end)
end

function TypeFolio:_closeUntaggedPrompt()
    local w = self._untagged_prompt_widget
    self._untagged_prompt_widget = nil
    if w then
        pcall(function() UIManager:close(w) end)
    end
end

function TypeFolio:_processCurrentBookPolicy(policy)
    local doc_file = self.ui and self.ui.document and self.ui.document.file
    if type(doc_file) ~= "string" or not doc_file:lower():match("%.epub$") then
        showInfo(tr("Dialogue copies are only supported for standard EPUB books."))
        return
    end
    local src_dir = doc_file:gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
    if self.ui and self.ui.doc_settings then
        pcall(function() self.ui.doc_settings:flush() end)
    end

    local mode, backup_enabled
    if policy == "keep" then
        mode = "export"
        backup_enabled = false
    elseif policy == "delete" then
        mode = "overwrite"
        backup_enabled = false
    else
        mode = "overwrite"
        backup_enabled = true
    end

    local raw_saved = G_reader_settings:readSetting(BATCH_SETTINGS_KEY)
    local saved = EpubBatch.normalizeSettings(type(raw_saved) == "table" and raw_saved or {})
    saved.mode = mode
    saved.backup_enabled = backup_enabled
    saved.keep_original_name = false
    saved.append_tag = false
    saved.target_dir = (mode == "export") and src_dir or saved.target_dir
    saved.backup_dir = (mode == "overwrite" and backup_enabled)
        and EpubBatch.defaultBackupDir(src_dir) or nil
    saved.skip_tagged = true
    G_reader_settings:saveSetting(BATCH_SETTINGS_KEY, saved)
    G_reader_settings:flush()

    local working_msg = InfoMessage:new{ text = tr("Processing book…") }
    UIManager:show(working_msg)
    UIManager:forceRePaint()

    local opts
    if mode == "export" then
        opts = {
            mode = "export",
            target_dir = src_dir,
            append_tag = false,
            skip_tagged = false,
            sync_sidecar = true,
            lang = saved.lang or "all",
        }
    else
        opts = {
            mode = "overwrite",
            source_dir = src_dir,
            backup_enabled = backup_enabled,
            backup_dir = backup_enabled and EpubBatch.defaultBackupDir(src_dir) or nil,
            keep_original_name = false,
            append_tag = false,
            skip_tagged = false,
            sync_sidecar = true,
            lang = saved.lang or "all",
        }
    end

    local res = EpubBatch.processOne(doc_file, opts)
    UIManager:close(working_msg)

    if res.status ~= "done" then
        showInfo(T(tr("Failed to overwrite book: %1"), tostring(res.reason or "unknown")))
        return
    end

    local quotes = tonumber(res.stats and res.stats.quotes_tagged) or 0
    notify(T(tr("Tagged %1 dialogue runs. Reloading book…"), tostring(quotes)))
    local ok_reader, ReaderUI = pcall(require, "apps/reader/readerui")
    if ok_reader and ReaderUI and type(ReaderUI.showReader) == "function" then
        local dest_path = res.dest_path
        UIManager:nextTick(function()
            ReaderUI:showReader(dest_path)
        end)
    end
end

function TypeFolio:_showUntaggedDialoguePrompt(opts)
    opts = opts or {}
    local doc_file = self.ui and self.ui.document and self.ui.document.file
    if type(doc_file) ~= "string" or not doc_file:lower():match("%.epub$") then
        return
    end
    self:_closeUntaggedPrompt()

    local ConfirmBox = require("ui/widget/confirmbox")
    local buttons = {
        {
            {
                text = tr("FIX_DLG_BTN_HIDE"),
                callback = function()
                    self:_closeUntaggedPrompt()
                    UIManager:nextTick(function()
                        self:_processCurrentBookPolicy("hide")
                    end)
                end,
            },
        },
        {
            {
                text = tr("FIX_DLG_BTN_KEEP"),
                callback = function()
                    self:_closeUntaggedPrompt()
                    UIManager:nextTick(function()
                        self:_processCurrentBookPolicy("keep")
                    end)
                end,
            },
        },
        {
            {
                text = tr("FIX_DLG_BTN_DELETE"),
                callback = function()
                    self:_closeUntaggedPrompt()
                    UIManager:nextTick(function()
                        local confirm
                        confirm = ConfirmBox:new{
                            text = tr("FIX_DLG_DELETE_CONFIRM"),
                            ok_text = tr("FIX_DLG_BTN_DELETE_CONFIRM"),
                            cancel_text = tr("Cancel"),
                            ok_callback = function()
                                self:_closeUntaggedPrompt()
                                UIManager:nextTick(function()
                                    self:_processCurrentBookPolicy("delete")
                                end)
                            end,
                            cancel_callback = function()
                                self:_closeUntaggedPrompt()
                                UIManager:nextTick(function()
                                    self:_showUntaggedDialoguePrompt(opts)
                                end)
                            end,
                        }
                        self._untagged_prompt_widget = confirm
                        UIManager:show(confirm)
                    end)
                end,
            },
        },
        {
            {
                text = tr("UNTAGGED_BTN_BATCH_FOLDER"),
                callback = function()
                    self:_closeUntaggedPrompt()
                    UIManager:nextTick(function()
                        self:onShowBatchMenu()
                    end)
                end,
            },
        },
    }

    if opts.show_never then
        table.insert(buttons, {
            {
                text = tr("UNTAGGED_BTN_NEVER_BOOK"),
                callback = function()
                    self:_closeUntaggedPrompt()
                    if self.ui and self.ui.doc_settings then
                        self.ui.doc_settings:saveSetting(SKIP_DIALOGUE_PROMPT_KEY, true)
                        self.ui.doc_settings:flush()
                    end
                end,
            },
        })
    end

    table.insert(buttons, {
        {
            text = tr("Later"),
            callback = function()
                self:_closeUntaggedPrompt()
            end,
        },
    })

    local dialog = ButtonDialog:new{
        title = tr("FIX_DLG_TITLE"),
        title_align = "center",
        buttons = buttons,
    }
    self._untagged_prompt_widget = dialog
    UIManager:show(dialog)
end

function TypeFolio:_checkDialogueSupportAfterEnable()
    local doc_file = self.ui and self.ui.document and self.ui.document.file
    if type(doc_file) ~= "string" or not doc_file:lower():match("%.epub$") then
        return
    end
    if EpubDialogueTagger.isTaggedCopy(doc_file) then return end
    if self:_hasDocTagMarker(doc_file) then return end
    if self.book_context and self.book_context:hasDialogueClassMarkup() then return end
    local inspect = EpubDialogueTagger.inspectEpub(doc_file, {
        extract_metadata = false,
        scan_html_fallback = true,
    })
    if not inspect or inspect.error or inspect.has_marker or inspect.has_tf_dlg then
        return
    end
    self:_showUntaggedDialoguePrompt({ show_never = false })
end

function TypeFolio:_maybeScheduleUntaggedPrompt()
    if self._untagged_prompt_scheduled or self._untagged_prompt_widget then return end
    if self._switching_to_copy then return end
    if Onboarding.shouldRun(function(key) return G_reader_settings:readSetting(key) end) then
        return
    end
    local doc_file = self.ui and self.ui.document and self.ui.document.file
    if type(doc_file) ~= "string" or not doc_file:lower():match("%.epub$") then return end
    if EpubDialogueTagger.isTaggedCopy(doc_file) then return end
    if self.ui and self.ui.doc_settings
            and self.ui.doc_settings:readSetting(SKIP_DIALOGUE_PROMPT_KEY) == true then
        return
    end
    local cfg = self:_getReadonlyConfig(self.ui)
    if not (cfg and cfg.tweaks and cfg.tweaks.dialogue_style == true) then return end
    if self:_hasDocTagMarker(doc_file) then return end
    if self.book_context and self.book_context:hasDialogueClassMarkup() then return end

    local target_ui = self.ui
    local target_file = doc_file
    self._untagged_prompt_scheduled = true
    UIManager:scheduleIn(0.35, function()
        self._untagged_prompt_scheduled = nil
        if self.ui ~= target_ui or not (self.ui and self.ui.document) or self.ui.paging then
            return
        end
        if self.ui.document.file ~= target_file or self._switching_to_copy then return end
        if self._onboarding_session and not self._onboarding_session.closed then return end
        if Onboarding.shouldRun(function(key) return G_reader_settings:readSetting(key) end) then
            return
        end
        if self.ui.doc_settings and self.ui.doc_settings:readSetting(SKIP_DIALOGUE_PROMPT_KEY) == true then
            return
        end
        local inspect = EpubDialogueTagger.inspectEpub(target_file, {
            extract_metadata = false,
            scan_html_fallback = true,
        })
        if not inspect or inspect.error or inspect.has_marker or inspect.has_tf_dlg then
            return
        end
        self:_showUntaggedDialoguePrompt({ show_never = true })
    end)
end

function TypeFolio:_scheduleAutoUpdateCheck()
    if rawget(_G, "_typefolio_auto_update_checked") then return end
    _G._typefolio_auto_update_checked = true
    if not Updater.shouldAutoCheck(getUpdaterSettings(), os.time()) then
        return
    end
    UIManager:scheduleIn(3, function()
        pcall(function()
            UpdaterMenu.runCheck(self:_buildContext(), { manual = false })
        end)
    end)
end

function TypeFolio:init()
    if self:_isFileManager() then
        self.ui.menu:registerToMainMenu(self)
        self:_scheduleAutoUpdateCheck()
        return
    end
    self:_initEngine()
    self:_initMenuPreview()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
    self:_scheduleAutoUpdateCheck()
end

function TypeFolio:_initMenuPreview()
    if self.menu_preview then return end
    self.menu_preview = MenuPreview.new{
        ui_manager = UIManager,
        is_enabled = previewOnChangeEnabled,
        schedule = function(action) UIManager:nextTick(action) end,
        make_trap = function(dismiss_callback)
            local ok, TrapWidget = pcall(require, "ui/widget/trapwidget")
            if not ok or type(TrapWidget) ~= "table" then return nil end
            return TrapWidget:new{ dismiss_callback = dismiss_callback }
        end,
    }
end

function TypeFolio:onDispatcherRegisterActions()
    Dispatcher:registerAction("typefolio_show", {
        category = "none",
        event = "ShowTypeFolioMenu",
        title = tr("Type Folio"),
        rolling = true,
    })
end

function TypeFolio:onShowTypeFolioMenu()
    if not (self.ui and self.ui.doc_settings) then return true end

    local TouchMenu = require("ui/widget/touchmenu")

    local tab = self:menuItems()
    tab.icon = "appbar.typeset"
    tab.title = tr("Type Folio")
    tab.remember = false

    local container = CenterContainer:new{
        covers_header = true,
        ignore = "height",
        dimen = Screen:getSize(),
    }
    container[1] = TouchMenu:new{
        width = Screen:getWidth(),
        show_parent = container,
        tab_item_table = { tab },
    }
    UIManager:show(container)
    return true
end

function TypeFolio:onShowBatchMenu()
    local TouchMenu = require("ui/widget/touchmenu")
    local ctx = self:_buildContext()
    local items = BatchCopySettings.items(ctx)
    table.insert(items, {
        text_func = function()
            local info = self:_getDialogueCacheSummary()
            if info and info.count > 0 then
                return T(tr("Clear dialogue copy cache (%1, %2 MB)"),
                    tostring(info.count), string.format("%.1f", info.total_bytes / (1024 * 1024)))
            end
            return tr("Clear dialogue copy cache")
        end,
        keep_menu_open = true,
        enabled_func = function()
            local info = self:_getDialogueCacheSummary()
            return info ~= nil and info.count > 0
        end,
        callback = function(touchmenu_instance)
            local info = self:_getDialogueCacheSummary()
            if not info or info.count == 0 then return end
            local ConfirmBox = require("ui/widget/confirmbox")
            UIManager:show(ConfirmBox:new{
                text = T(tr("Delete %1 cached dialogue copy/copies (%2 MB)? Original books will not be affected."),
                    tostring(info.count), string.format("%.1f", info.total_bytes / (1024 * 1024))),
                ok_text = tr("Delete"),
                ok_callback = function()
                    self:_clearDialogueCache()
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
                cancel_text = tr("Cancel"),
            })
        end,
    })

    items.icon = "appbar.typeset"
    items.title = tr("Type Folio: Batch dialogue EPUBs")
    items.remember = false

    local container = CenterContainer:new{
        covers_header = true,
        ignore = "height",
        dimen = Screen:getSize(),
    }
    container[1] = TouchMenu:new{
        width = Screen:getWidth(),
        show_parent = container,
        tab_item_table = { items },
    }
    UIManager:show(container)
    return true
end

function TypeFolio:_hasDocTagMarker(doc_file)
    local active_file = self.ui and self.ui.document and self.ui.document.file
    local target = doc_file or active_file
    if type(target) ~= "string" or target == "" then return false end
    if target == active_file and self._doc_has_tag_marker ~= nil then
        return self._doc_has_tag_marker
    end
    local has_marker = false
    if target:lower():match("%.epub$") then
        has_marker = EpubDialogueTagger.hasTagMarker(target) == true
    end
    if target == active_file then
        self._doc_has_tag_marker = has_marker
    end
    return has_marker
end

function TypeFolio:onReaderReady()
    if not (self.ui and self.ui.document) or self.ui.paging then return end
    self._cached_config = nil
    self._doc_has_tag_marker = nil
    self._cached_copy_lookup = nil
    self._last_header_enabled = nil
    self._last_footer_enabled = nil

    local doc_file = self.ui and self.ui.document and self.ui.document.file
    if type(doc_file) == "string"
            and doc_file:lower():match("%.epub$")
            and not EpubDialogueTagger.isTaggedCopy(doc_file) then
        local cached_path = self:_getCachedDialogueCopyPath(doc_file, { persist = true })
        if cached_path and lfs.attributes(cached_path) and not self:_hasDocTagMarker(doc_file) then
            local auto_open = self.ui.doc_settings and self.ui.doc_settings:readSetting("typefolio_auto_open_copy")
            if auto_open ~= false and not self._switching_to_copy then
                self._switching_to_copy = true
                self:_syncProgressToCopy(cached_path)
                local ok_reader, ReaderUI = pcall(require, "apps/reader/readerui")
                if ok_reader and ReaderUI and type(ReaderUI.showReader) == "function" then
                    UIManager:nextTick(function()
                        self._switching_to_copy = nil
                        ReaderUI:showReader(cached_path)
                    end)
                    notify(tr("Detected dialogue copy; opening…"))
                    return
                end
            end
        end
    end
    self._switching_to_copy = nil

    local g_settings = rawget(_G, "G_reader_settings")
    if g_settings and g_settings:readSetting("typefolio_disable_native_status_bar") == true then
        KOReaderSettings.setSystemStatusBarDisabled(self.ui, true)
    end

    self.book_context = BookContext.new{
        ui = self.ui,
        screen_size = function() return Screen:getWidth(), Screen:getHeight() end,
        has_tag_marker = function() return self:_hasDocTagMarker() end,
    }
    self.vertical_engine = VerticalEngine.new{
        ui = self.ui,
        Screen = Screen,
    }
    self.painter = Painter:new{
        context = self.book_context,
        ui = self.ui,
    }
    self.header_painter = HeaderPainter:new{
        context = self.book_context,
        tr = tr,
    }
    self.footer_painter = FooterPainter:new{
        context = self.book_context,
        tr = tr,
    }
    self.view:registerViewModule("typefolio_painter", self.painter)
    self.view:registerViewModule("typefolio_header_painter", self.header_painter)
    self.view:registerViewModule("typefolio_footer_painter", self.footer_painter)

    local saved_book_config = self.ui.doc_settings:readSetting(CONFIG_KEY)
    if saved_book_config == nil then
        local default_preset_name = getDefaultNewBookPreset()
        local default_preset = default_preset_name and getCustomPresets()[default_preset_name]
        if type(default_preset) == "table" then
            local preset_copy = Config.clone(default_preset)
            local deferred_ko = type(preset_copy.koreader_settings) == "table"
                and next(preset_copy.koreader_settings) ~= nil
                and preset_copy.koreader_settings or nil
            preset_copy.koreader_settings = {}
            applyStyle(self, preset_copy, { persist = true })
            if deferred_ko then
                local target_ui = self.ui
                UIManager:nextTick(function()
                    if self.ui == target_ui and target_ui and target_ui.doc_settings then
                        KOReaderSettings.restore(target_ui, deferred_ko)
                    end
                end)
            end
            self:_maybeScheduleOnboarding()
            self:_maybeScheduleUntaggedPrompt()
            return
        end
    end
    applyStyle(self, getConfig(self.ui), { skip_persist = true })
    self:_maybeScheduleOnboarding()
    self:_maybeScheduleUntaggedPrompt()
end

function TypeFolio:_invalidatePainter(reason)
    reason = reason or "unknown"
    if self.vertical_engine then self.vertical_engine:invalidate() end
    if self.book_context then self.book_context:invalidate(reason) end
    if self.header_painter then self.header_painter:invalidate(reason) end
    if self.footer_painter then self.footer_painter:invalidate(reason) end
end

function TypeFolio:onPageUpdate() self:_invalidatePainter("page_update") end
function TypeFolio:onPosUpdate() self:_invalidatePainter("pos_update") end
function TypeFolio:onDocumentRerendered() self:_invalidatePainter("document_rerendered") end
function TypeFolio:onDocumentPartiallyRerendered() self:_invalidatePainter("document_partially_rerendered") end
function TypeFolio:onChangeViewMode() self:_invalidatePainter("change_view_mode") end
function TypeFolio:onSetPageMargins() self:_invalidatePainter("set_page_margins") end
function TypeFolio:onSetStatusLine() self:_invalidatePainter("set_status_line") end
function TypeFolio:onSetDimensions() self:_invalidatePainter("set_dimensions") end

local function syncDialogueProgress(src_settings, dest_settings, src_doc)
    if not (src_settings and dest_settings) then return end
    for _, key in ipairs(DIALOGUE_SYNC_KEYS) do
        local val = src_settings:readSetting(key)
        if val ~= nil then
            dest_settings:saveSetting(key, val)
        end
    end
    local cfg = src_settings:readSetting(CONFIG_KEY)
    if type(cfg) == "table" then
        dest_settings:saveSetting(CONFIG_KEY, cfg)
    end
    local xp = src_doc and type(src_doc.getXPointer) == "function"
        and src_doc:getXPointer()
        or src_settings:readSetting("last_xpointer")
    if type(xp) == "string" and xp ~= "" then
        local safe_xp = BookContext.blockPath(xp) or xp:gsub("/text%(%)[^/]*$", "")
        dest_settings:saveSetting("last_xpointer", safe_xp)
    end
end

function TypeFolio:onCloseDocument()
    if not (self.ui and self.ui.document) then return end
    self._onboarding_scheduled = nil
    self._untagged_prompt_scheduled = nil
    self:_closeUntaggedPrompt()
    if self._onboarding_session then
        self._onboarding_session:cancel()
        self._onboarding_session = nil
    end
    if self.menu_preview then self.menu_preview:cancel() end
    if self.vertical_engine then
        self.vertical_engine:detach()
        self.vertical_engine = nil
    end
    self._cached_config = nil
    self._doc_has_tag_marker = nil
    self._cached_copy_lookup = nil
    self._last_header_enabled = nil
    self._last_footer_enabled = nil
    self._switching_to_copy = nil
    self:_syncDialogueCopyOnClose()
end

function TypeFolio:_getCachedDialogueCopyPath(src_path, opts)
    opts = opts or {}
    local persist = opts.persist == true
    local active_file = self.ui and self.ui.document and self.ui.document.file
    src_path = src_path or active_file
    if type(src_path) ~= "string" or src_path == "" then return nil end
    if EpubDialogueTagger.isTaggedCopy(src_path) then return src_path end

    local function cacheResult(res)
        if src_path == active_file then
            self._cached_copy_lookup = { path = src_path, result = res or false }
        end
        return res
    end

    local function rememberPath(path)
        if persist and self.ui and self.ui.doc_settings then
            self.ui.doc_settings:saveSetting("typefolio_cached_copy", path)
            self.ui.doc_settings:flush()
        end
        return cacheResult(path)
    end

    if src_path == active_file and self._cached_copy_lookup
            and self._cached_copy_lookup.path == src_path then
        local cached = self._cached_copy_lookup.result
        if cached == false then return nil end
        if type(cached) == "string" then
            local attr = lfs.attributes(cached)
            if attr and (attr.size or 0) > 0 then
                return cached
            end
        end
    end

    -- 1. Check if the original document settings remember the cached copy path
    if self.ui and self.ui.doc_settings then
        local recorded = self.ui.doc_settings:readSetting("typefolio_cached_copy")
        if type(recorded) == "string" and recorded ~= "" then
            local attr = lfs.attributes(recorded)
            if attr and (attr.size or 0) > 0 then
                return cacheResult(recorded)
            end
        end
    end

    local data_dir = DataStorage:getDataDir()
    local attr = lfs.attributes(src_path)

    -- 2. Check deterministic path matching source_path, size, mtime
    local cand = EpubDialogueTagger.buildCachePath(src_path, data_dir, {
        lang = "all",
        size = attr and attr.size or 0,
        mtime = attr and attr.modification or 0,
    })
    if cand then
        local cand_attr = lfs.attributes(cand)
        if cand_attr and (cand_attr.size or 0) > 0 then
            return rememberPath(cand)
        end
    end

    -- 3. Check fallback path (e.g. without size/mtime)
    local cand0 = EpubDialogueTagger.buildCachePath(src_path, data_dir, {
        lang = "all",
        size = 0,
        mtime = 0,
    })
    if cand0 and cand0 ~= cand then
        local cand0_attr = lfs.attributes(cand0)
        if cand0_attr and (cand0_attr.size or 0) > 0 then
            return rememberPath(cand0)
        end
    end

    -- 4. Check cache directory files matching strict "<stem>_<8hex>.tf_dlg.epub" or recorded typefolio_source_file
    local files = EpubDialogueTagger.listCachedCopies(data_dir, lfs)
    if #files > 0 then
        local filename = src_path:match("([^/\\]+)$") or ""
        local stem = filename:gsub("%.[eE][pP][uU][bB]$", "")
            :gsub("%.tf_dlg$", "")
            :gsub("[%c<>:\"/\\|%?%*]", "_")
            :gsub("%s+", "_")
        if stem ~= "" and #stem > 60 then stem = stem:sub(1, 60) end
        local strict_pat = nil
        if stem ~= "" then
            local esc_stem = stem:gsub("([%%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1")
            strict_pat = "^" .. esc_stem:lower() .. "_%x%x%x%x%x%x%x%x%.tf_dlg%.epub$"
        end

        local ok_doc, DocSettings = pcall(require, "docsettings")
        for _, file_info in ipairs(files) do
            local matched = false
            if strict_pat and file_info.name:lower():match(strict_pat) then
                matched = true
            elseif ok_doc and DocSettings then
                local has_sdr = true
                if type(DocSettings.getSidecarDir) == "function" then
                    local ok_sdr, sdr_dir = pcall(DocSettings.getSidecarDir, DocSettings, file_info.path)
                    has_sdr = ok_sdr and type(sdr_dir) == "string" and sdr_dir ~= ""
                        and lfs.attributes(sdr_dir, "mode") == "directory"
                end
                if has_sdr then
                    local ds = DocSettings:open(file_info.path)
                    if ds and ds:readSetting("typefolio_source_file") == src_path then
                        matched = true
                    end
                end
            end
            if matched then
                local f_attr = lfs.attributes(file_info.path)
                if f_attr and (f_attr.size or 0) > 0 then
                    return rememberPath(file_info.path)
                end
            end
        end
    end

    return cacheResult(nil)
end

function TypeFolio:_syncProgressToCopy(cached_path)
    if not (self.ui and self.ui.doc_settings) then return end
    local ok_doc, DocSettings = pcall(require, "docsettings")
    if not (ok_doc and DocSettings) then return end
    pcall(function()
        local dest_settings = DocSettings:open(cached_path)
        if dest_settings then
            syncDialogueProgress(self.ui.doc_settings, dest_settings, self.ui.document)
            local doc_file = self.ui.document and self.ui.document.file
            if type(doc_file) == "string" and doc_file ~= "" then
                dest_settings:saveSetting("typefolio_source_file", doc_file)
            end
            dest_settings:flush()
        end
    end)
end

function TypeFolio:_syncDialogueCopyOnClose()
    local doc_file = self.ui and self.ui.document and self.ui.document.file
    if type(doc_file) ~= "string" or doc_file == "" or not (self.ui and self.ui.doc_settings) then
        return
    end
    local ok_doc, DocSettings = pcall(require, "docsettings")
    if not (ok_doc and DocSettings) then return end

    if EpubDialogueTagger.isTaggedCopy(doc_file) then
        local orig_path = self.ui.doc_settings:readSetting("typefolio_source_file")
        if type(orig_path) == "string" and orig_path ~= "" and lfs.attributes(orig_path) then
            pcall(function()
                local orig_settings = DocSettings:open(orig_path)
                if orig_settings then
                    syncDialogueProgress(self.ui.doc_settings, orig_settings, self.ui.document)
                    orig_settings:saveSetting("typefolio_cached_copy", doc_file)
                    orig_settings:flush()
                end
            end)
        end
    else
        local cached_path = self:_getCachedDialogueCopyPath(doc_file, { persist = false })
        if cached_path and lfs.attributes(cached_path) then
            pcall(function()
                local dest_settings = DocSettings:open(cached_path)
                if dest_settings then
                    syncDialogueProgress(self.ui.doc_settings, dest_settings, self.ui.document)
                    dest_settings:flush()
                end
            end)
        end
    end
end

function TypeFolio:_returnToOriginalBook(touchmenu_instance)
    local doc_file = self.ui and self.ui.document and self.ui.document.file
    if not EpubDialogueTagger.isTaggedCopy(doc_file) then return end
    local original = self.ui and self.ui.doc_settings and self.ui.doc_settings:readSetting("typefolio_source_file")
    if type(original) ~= "string" or original == "" or not lfs.attributes(original) then
        showInfo(tr("Original book file not found."))
        return
    end

    self:_syncDialogueCopyOnClose()

    local ok_doc, DocSettings = pcall(require, "docsettings")
    if ok_doc and DocSettings then
        pcall(function()
            local orig_settings = DocSettings:open(original)
            if orig_settings then
                orig_settings:saveSetting("typefolio_auto_open_copy", false)
                orig_settings:flush()
            end
        end)
    end

    if touchmenu_instance and touchmenu_instance.close_callback then
        pcall(touchmenu_instance.close_callback)
    end
    local ok_reader, ReaderUI = pcall(require, "apps/reader/readerui")
    if ok_reader and ReaderUI and type(ReaderUI.showReader) == "function" then
        UIManager:nextTick(function()
            ReaderUI:showReader(original)
        end)
    end
end

function TypeFolio:_canGenerateDialogueCopy()
    local doc_file = self.ui and self.ui.document and self.ui.document.file
    if type(doc_file) ~= "string" or doc_file == "" then return false end
    if EpubDialogueTagger.isTaggedCopy(doc_file) then
        local original = self.ui and self.ui.doc_settings and self.ui.doc_settings:readSetting("typefolio_source_file")
        return type(original) == "string" and original ~= "" and lfs.attributes(original) ~= nil
    end
    return doc_file:lower():match("%.epub$") ~= nil
end

function TypeFolio:_generateDialogueTaggedCopy(touchmenu_instance, opts)
    opts = opts or {}
    local force = opts.force == true
    if not self:_canGenerateDialogueCopy() then
        showInfo(tr("Dialogue copies are only supported for standard EPUB books."))
        return
    end
    local src_path = self.ui.document.file
    if EpubDialogueTagger.isTaggedCopy(src_path) and self.ui and self.ui.doc_settings then
        local original = self.ui.doc_settings:readSetting("typefolio_source_file")
        if type(original) == "string" and original ~= "" and lfs.attributes(original) then
            src_path = original
        end
    end
    local data_dir = DataStorage:getDataDir()
    local cache_dir = EpubDialogueTagger.cacheDir(data_dir)
    util.makePath(cache_dir)
    local config = getConfig(self.ui)
    local lang = "all"
    local attr = lfs.attributes(src_path)
    local dest_path = EpubDialogueTagger.buildCachePath(src_path, data_dir, {
        lang = lang,
        size = attr and attr.size or 0,
        mtime = attr and attr.modification or 0,
    })
    if not dest_path then
        showInfo(tr("Failed to compute cache path for this book."))
        return
    end

    local function syncAndOpen(out_path)
        EpubDialogueTagger.registerEdition(src_path, out_path, lfs)
        pcall(function()
            local DocSettings = require("docsettings")
            local dest_settings = DocSettings:open(out_path)
            if dest_settings then
                local next_cfg = Config.clone(config)
                next_cfg.tweaks.dialogue_style = true
                next_cfg.koreader_settings = {}
                dest_settings:saveSetting(CONFIG_KEY, next_cfg)
                local tweaks = dest_settings:readSetting("style_tweaks") or {}
                tweaks[TWEAK_ID] = true
                dest_settings:saveSetting("style_tweaks", tweaks)
                dest_settings:saveSetting("typefolio_source_file", src_path)
                if self.ui and self.ui.doc_settings then
                    local captured = KOReaderSettings.capture(self.ui)
                    for k, v in pairs(captured) do
                        if k ~= "css_is_fb2" and k ~= "footer" and k ~= "header"
                                and k ~= "footer_visible" and k ~= "header_visible" then
                            dest_settings:saveSetting(k, v)
                        end
                    end
                    for _, key in ipairs(DIALOGUE_SYNC_KEYS) do
                        local val = self.ui.doc_settings:readSetting(key)
                        if val ~= nil then
                            dest_settings:saveSetting(key, val)
                        end
                    end
                    local xp = self.ui.document and type(self.ui.document.getXPointer) == "function"
                        and self.ui.document:getXPointer()
                        or self.ui.doc_settings:readSetting("last_xpointer")
                    if type(xp) == "string" and xp ~= "" then
                        -- Strip text-node / inline offsets down to the enclosing block element so
                        -- inserted <span class="tf-dlg"> nodes do not invalidate the xpointer.
                        local safe_xp = BookContext.blockPath(xp) or xp:gsub("/text%(%)[^/]*$", "")
                        dest_settings:saveSetting("last_xpointer", safe_xp)
                    end
                end
                dest_settings:flush()
            end
            if self.ui and self.ui.doc_settings then
                self.ui.doc_settings:saveSetting("typefolio_cached_copy", out_path)
                self.ui.doc_settings:saveSetting("typefolio_auto_open_copy", true)
                self.ui.doc_settings:flush()
            end
        end)

        if touchmenu_instance and touchmenu_instance.close_callback then
            pcall(touchmenu_instance.close_callback)
        end
        local ok_reader, ReaderUI = pcall(require, "apps/reader/readerui")
        if ok_reader and ReaderUI and type(ReaderUI.showReader) == "function" then
            UIManager:nextTick(function()
                ReaderUI:showReader(out_path)
            end)
        else
            showInfo(T(tr("Dialogue copy saved to: %1"), out_path))
        end
    end

    local dest_attr = lfs.attributes(dest_path)
    if not force and dest_attr and (dest_attr.size or 0) > 0 then
        notify(tr("Dialogue copy already exists. Opening copy…"))
        syncAndOpen(dest_path)
        return
    end

    local working_msg = InfoMessage:new{
        text = tr("Generating dialogue EPUB copy…"),
    }
    UIManager:show(working_msg)
    UIManager:forceRePaint()

    local out_path, stats_or_err = EpubDialogueTagger.processEpub(src_path, dest_path, { lang = lang })
    UIManager:close(working_msg)

    if not out_path then
        showInfo(T(tr("Failed to generate dialogue copy: %1"), tostring(stats_or_err or "unknown")))
        return
    end
    local stats = type(stats_or_err) == "table" and stats_or_err or {}

    notify(T(tr("Tagged %1 dialogue runs across %2 chapters. Opening copy…"),
        tostring(stats.quotes_tagged or 0), tostring(stats.files_modified or 0)))

    self._cached_copy_lookup = nil
    syncAndOpen(out_path)
end

function TypeFolio:_getDialogueCacheSummary()
    local _, total_bytes, count = EpubDialogueTagger.listCachedCopies(DataStorage:getDataDir())
    return {
        count = count or 0,
        total_bytes = total_bytes or 0,
    }
end

function TypeFolio:_clearDialogueCache()
    local active_file = self.ui and self.ui.document and self.ui.document.file
    local removed, freed, skipped_active = EpubDialogueTagger.clearCache(
        DataStorage:getDataDir(), nil, active_file)
    self._cached_copy_lookup = nil
    if self.ui and self.ui.doc_settings then
        self.ui.doc_settings:delSetting("typefolio_cached_copy")
        self.ui.doc_settings:delSetting("typefolio_auto_open_copy")
        self.ui.doc_settings:flush()
    end
    if skipped_active and skipped_active > 0 then
        notify(T(tr("Cleared %1 cached copy/copies (%2 MB); kept currently open copy"),
            tostring(removed or 0), string.format("%.1f", (freed or 0) / (1024 * 1024))))
    else
        notify(T(tr("Cleared %1 cached copy/copies (%2 MB)"),
            tostring(removed or 0), string.format("%.1f", (freed or 0) / (1024 * 1024))))
    end
end

function TypeFolio:_buildContext()
    local ctx
    ctx = {
        ui = self.ui,
        tr = tr,
        T = T,
        Screen = Screen,
        Device = Device,
        Config = Config,
        plugin_version = PLUGIN_VERSION,
        plugin_root = PLUGIN_ROOT,
        data_dir = DataStorage:getDataDir(),
        getUpdaterSettings = getUpdaterSettings,
        saveUpdaterSettings = saveUpdaterSettings,
        getConfig = function(ui) return getConfig(ui) end,
        getReadonlyConfig = function(ui) return self:_getReadonlyConfig(ui) end,
        applyStyle = function(config, opts)
            local result = applyStyle(self, config, opts)
            if self.menu_preview and not (opts and opts.preview == false) then
                self.menu_preview:requestAfterChange()
            end
            return result
        end,
        previewOnChangeEnabled = previewOnChangeEnabled,
        setPreviewOnChangeEnabled = setPreviewOnChangeEnabled,
        notify = notify,
        showInfo = showInfo,
        getCustomPresets = getCustomPresets,
        saveCustomPreset = function(name, config, ui) return saveCustomPreset(name, config, ui or self.ui) end,
        deleteCustomPreset = deleteCustomPreset,
        renameCustomPreset = renameCustomPreset,
        getDefaultNewBookPreset = getDefaultNewBookPreset,
        setDefaultNewBookPreset = setDefaultNewBookPreset,
        listPresetFiles = listPresetFiles,
        getPresetFolder = getPresetFolder,
        writePresetFile = function(name, config, ui) return writePresetFile(name, config, ui or self.ui) end,
        readPresetFile = readPresetFile,
        deletePresetFile = deletePresetFile,
        uniquePresetName = uniquePresetName,
        tweakItems = function(options) return TweakMenus.tweakItems(ctx, options) end,
        firstLineIndentItem = function() return TweakMenus.firstLineIndentItem(ctx) end,
        textAlignItem = function() return TweakMenus.textAlignItem(ctx) end,
        hasDialogueClassMarkup = function()
            return self.book_context and self.book_context:hasDialogueClassMarkup() or false
        end,
        hasDialogueTagMarker = function()
            return self:_hasDocTagMarker()
        end,
        getBatchSettings = function()
            return G_reader_settings:readSetting(BATCH_SETTINGS_KEY)
        end,
        saveBatchSettings = function(val)
            G_reader_settings:saveSetting(BATCH_SETTINGS_KEY, val)
            G_reader_settings:flush()
        end,
        getDefaultBrowseDir = function()
            if self.ui and self.ui.file_chooser and type(self.ui.file_chooser.path) == "string"
                    and self.ui.file_chooser.path ~= "" then
                return self.ui.file_chooser.path
            end
            local doc_file = self.ui and self.ui.document and self.ui.document.file
            if type(doc_file) == "string" and doc_file ~= "" then
                local dir = doc_file:gsub("\\", "/"):match("^(.*)/[^/]+$")
                if dir and dir ~= "" then return dir end
            end
            return G_reader_settings:readSetting("lastdir") or "/"
        end,
        refreshFileManager = function()
            if self.ui and self.ui.file_chooser and type(self.ui.file_chooser.refreshPath) == "function" then
                self.ui.file_chooser:refreshPath()
            end
        end,
        canGenerateDialogueCopy = function() return self:_canGenerateDialogueCopy() end,
        hasExistingDialogueCopy = function()
            return self:_getCachedDialogueCopyPath(nil, { persist = false }) ~= nil
        end,
        generateDialogueTaggedCopy = function(touchmenu_instance, opts)
            return self:_generateDialogueTaggedCopy(touchmenu_instance, opts)
        end,
        openDialogueTaggedCopy = function(touchmenu_instance)
            return self:_generateDialogueTaggedCopy(touchmenu_instance, { force = false })
        end,
        regenerateDialogueTaggedCopy = function(touchmenu_instance)
            return self:_generateDialogueTaggedCopy(touchmenu_instance, { force = true })
        end,
        returnToOriginalBook = function(touchmenu_instance)
            return self:_returnToOriginalBook(touchmenu_instance)
        end,
        isAutoOpenDialogueCopyEnabled = function()
            if self.ui and self.ui.doc_settings then
                local val = self.ui.doc_settings:readSetting("typefolio_auto_open_copy")
                if val ~= nil then return val == true end
            end
            return self:_getCachedDialogueCopyPath() ~= nil
        end,
        setAutoOpenDialogueCopyEnabled = function(enabled)
            if self.ui and self.ui.doc_settings then
                self.ui.doc_settings:saveSetting("typefolio_auto_open_copy", enabled == true)
                self.ui.doc_settings:flush()
            end
        end,
        getDialogueCacheSummary = function() return self:_getDialogueCacheSummary() end,
        clearDialogueCache = function() return self:_clearDialogueCache() end,
        enabledEffects = function(config) return enabledEffects(config) end,
        startOnboarding = function() return self:startOnboarding() end,
        processCurrentBookWithPrefs = function() return self:_showUntaggedDialoguePrompt({ show_never = false }) end,
        checkDialogueSupportAfterEnable = function() return self:_checkDialogueSupportAfterEnable() end,
    }
    return ctx
end

function TypeFolio:menuItems()
    return Settings.menuItems(self:_buildContext())
end

function TypeFolio:addToMainMenu(menu_items)
    if self:_isFileManager() then
        menu_items.typefolio_batch = {
            sorting_hint = "tools",
            text = tr("Type Folio: Batch dialogue EPUBs"),
            callback = function()
                self:onShowBatchMenu()
            end,
        }
        menu_items.typefolio_update = {
            sorting_hint = "tools",
            text = tr("Type Folio: Plugin updates"),
            sub_item_table_func = function()
                return UpdaterMenu.items(self:_buildContext())
            end,
        }
        return
    end
    menu_items.typefolio = {
        sorting_hint = "typeset",
        text = tr("Type Folio"),
        sub_item_table_func = function() return self:menuItems() end,
    }
end

return TypeFolio
