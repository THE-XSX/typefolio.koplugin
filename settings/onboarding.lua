-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

-- settings/onboarding.lua
-- Game-style first-run interactive onboarding and setup wizard for Type Folio.
local item_path = debug.getinfo(1, "S").source:sub(2)
local PLUGIN_ROOT = item_path:match("(.*[/\\]typefolio%.koplugin[/\\])")
    or item_path:match("(.*[/\\])settings[/\\]")
    or item_path:match("(.*[/\\])")
    or "plugins/typefolio.koplugin/"

local ModuleLoader = dofile(PLUGIN_ROOT .. "core/module_loader.lua")
local EpubBatch = ModuleLoader.load(PLUGIN_ROOT, "tools/epub_batch.lua")
local PresetsSettings = ModuleLoader.load(PLUGIN_ROOT, "settings/presets.lua")

local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local UIManager = require("ui/uimanager")

local Onboarding = {
    VERSION = 1,
    SETTING_KEY = "typefolio_onboarding_version",
    MAX_GAO_TAPS = 6,
}

local SKILL_CARDS = {
    "ONBOARD_SKILL_1",
    "ONBOARD_SKILL_2",
    "ONBOARD_SKILL_3",
    "ONBOARD_SKILL_4",
    "ONBOARD_SKILL_5",
    "ONBOARD_SKILL_6",
}

local function normalizePath(path)
    if type(path) ~= "string" then return "" end
    local clean = path:gsub("\\", "/")
    if #clean > 1 then
        clean = clean:gsub("/+$", "")
    end
    return clean
end

local function parentDir(path)
    local norm = normalizePath(path)
    local dir = norm:match("^(.*)/[^/]+$")
    if not dir or dir == "" then return "/" end
    return dir
end

local function isEpubPath(path)
    return type(path) == "string" and path:lower():match("%.epub$") ~= nil
end

function Onboarding.shouldRun(read_setting)
    if type(read_setting) ~= "function" then return false end
    local seen = tonumber(read_setting(Onboarding.SETTING_KEY)) or 0
    return seen < Onboarding.VERSION
end

function Onboarding.gaoButtonText(tr, T, gao_count)
    local count = tonumber(gao_count) or 0
    if count <= 0 then
        return tr("ONBOARD_BTN_PRO")
    end
    if count <= 4 then
        return T(tr("ONBOARD_BTN_PRO_MORE"), string.rep(tr("ONBOARD_GAO_CHAR"), count))
    end
    return T(tr("ONBOARD_BTN_PRO_MANY"), tostring(count))
end

local function newSession(ctx, opts)
    opts = opts or {}
    local session = {
        ctx = ctx,
        closed = false,
        reloading = false,
        widget = nil,
        widgets = {},
        runner = nil,
        on_done = opts.on_done,
        mark_done = opts.mark_done,
    }

    function session:track(widget)
        if not widget then return end
        table.insert(self.widgets, widget)
        self.widget = widget
    end

    function session:closeAll()
        for i = #self.widgets, 1, -1 do
            local w = self.widgets[i]
            self.widgets[i] = nil
            if w then
                pcall(function() UIManager:close(w) end)
            end
        end
        self.widget = nil
    end

    function session:closeWidget()
        self:closeAll()
    end

    function session:show(widget)
        if self.closed then return end
        self:closeAll()
        self:track(widget)
        UIManager:show(widget)
    end

    -- Close every widget owned by this session first, then build the next step on
    -- the next event-loop tick so ButtonDialog and ConfirmBox never stack or race.
    function session:transition(fn)
        if self.closed then return end
        self:closeAll()
        UIManager:nextTick(function()
            if not self.closed and type(fn) == "function" then
                fn()
            end
        end)
    end

    function session:markDone()
        if type(self.mark_done) == "function" then
            pcall(self.mark_done, Onboarding.VERSION)
        end
    end

    function session:finish()
        self:markDone()
        self:closeAll()
        self.closed = true
        if type(self.on_done) == "function" then
            pcall(self.on_done, self)
        end
    end

    function session:cancel()
        if self.closed then return end
        self.closed = true
        if self.runner and not self.reloading then
            pcall(function() self.runner.cancel() end)
        end
        self.runner = nil
        self:closeAll()
    end

    return session
end

function Onboarding.start(ctx, opts)
    if not ctx then return nil end
    local tr = ctx.tr
    local T = ctx.T
    local notify = ctx.notify
    local session = newSession(ctx, opts)

    local function singleButtonDialog(text, btn_text, callback)
        return ButtonDialog:new{
            title = text,
            title_align = "center",
            dismissable = false,
            buttons = {
                {
                    {
                        text = btn_text,
                        callback = callback,
                    },
                },
            },
        }
    end

    local function openDirectoryChooser(initial_dir, on_confirm)
        local ok, PathChooser = pcall(require, "ui/widget/pathchooser")
        if not ok or type(PathChooser) ~= "table" then return end
        session:closeAll()
        local chooser = PathChooser:new{
            path = initial_dir or "/",
            show_files = false,
            select_directory = true,
            select_file = false,
            onConfirm = function(dir_path)
                if type(dir_path) == "string" and dir_path ~= "" and type(on_confirm) == "function" then
                    session:transition(function()
                        on_confirm(dir_path)
                    end)
                end
            end,
        }
        session:track(chooser)
        UIManager:show(chooser)
    end

    local showStep1, showStep2, showSkillCard, showStep4, showStep5, showStep6, showSkipReminder

    showStep6 = function()
        if session.closed then return end
        local function applyAndFinish(label, apply_fn)
            session:finish()
            if type(apply_fn) == "function" then
                pcall(apply_fn)
                if notify then
                    notify(T(tr("ONBOARD_DONE_WITH_PRESET"), label))
                end
            elseif notify then
                notify(tr("ONBOARD_DONE_PLAIN"))
            end
        end

        session:show(ButtonDialog:new{
            title = tr("ONBOARD_PRESET_TITLE"),
            title_align = "center",
            dismissable = false,
            buttons = {
                {
                    {
                        text = tr("WeRead Style"),
                        callback = function()
                            applyAndFinish(tr("WeRead Style"), function()
                                PresetsSettings.applyBuiltInHorizontal(ctx, "weread")
                            end)
                        end,
                    },
                },
                {
                    {
                        text = tr("Fanqie Novel Style"),
                        callback = function()
                            applyAndFinish(tr("Fanqie Novel Style"), function()
                                PresetsSettings.applyBuiltInHorizontal(ctx, "fanqie")
                            end)
                        end,
                    },
                },
                {
                    {
                        text = tr("Kobo Native Style"),
                        callback = function()
                            applyAndFinish(tr("Kobo Native Style"), function()
                                PresetsSettings.applyBuiltInHorizontal(ctx, "kobo")
                            end)
                        end,
                    },
                },
                {
                    {
                        text = tr("Vertical · Classic"),
                        callback = function()
                            applyAndFinish(tr("Vertical · Classic"), function()
                                PresetsSettings.applyBuiltInVertical(ctx, "classic")
                            end)
                        end,
                    },
                },
                {
                    {
                        text = tr("ONBOARD_BTN_KEEP_CURRENT"),
                        callback = function()
                            applyAndFinish(nil, nil)
                        end,
                    },
                },
            },
        })
    end

    showSkipReminder = function(custom_text)
        if session.closed then return end
        session:show(singleButtonDialog(
            custom_text or tr("ONBOARD_SKIP_GUIDE_TEXT"),
            tr("ONBOARD_BTN_WILL_READ"),
            function()
                session:transition(showStep6)
            end
        ))
    end

    local function runBatch(chosen_dir, mode, backup_enabled)
        local active_doc = ctx.ui and ctx.ui.document and ctx.ui.document.file or nil
        local active_norm = active_doc and normalizePath(active_doc) or nil

        local scan_opts = {
            recursive = false,
            target_dir = (mode == "export") and chosen_dir or nil,
            backup_dir = EpubBatch.defaultBackupDir(chosen_dir),
        }
        local items, scan_err = EpubBatch.scanFolder(chosen_dir, scan_opts)
        if scan_err or #items == 0 then
            local msg = scan_err
                and T(tr("Cannot scan source folder: %1"), tostring(scan_err))
                or tr("No EPUB files found in the selected source folder.")
            session:show(ConfirmBox:new{
                text = msg,
                ok_text = tr("ONBOARD_BTN_REPICK_FOLDER"),
                cancel_text = tr("ONBOARD_BTN_SKIP"),
                dismissable = false,
                ok_callback = function()
                    session:transition(function()
                        openDirectoryChooser(chosen_dir, function(next_dir)
                            showStep5(next_dir)
                        end)
                    end)
                end,
                cancel_callback = function()
                    session:transition(function()
                        showSkipReminder(tr("ONBOARD_SKIP_BATCH_TEXT"))
                    end)
                end,
            })
            return
        end

        if ctx.saveBatchSettings then
            local saved = EpubBatch.normalizeSettings(
                ctx.getBatchSettings and ctx.getBatchSettings() or {}
            )
            saved.source_dir = chosen_dir
            saved.mode = mode
            saved.target_dir = (mode == "export") and chosen_dir or saved.target_dir
            saved.backup_enabled = backup_enabled
            saved.backup_dir = (mode == "overwrite" and backup_enabled)
                and EpubBatch.defaultBackupDir(chosen_dir) or nil
            saved.keep_original_name = false
            saved.append_tag = false
            saved.recursive = false
            saved.preserve_subdirs = false
            saved.skip_tagged = true
            saved.lang = "all"
            ctx.saveBatchSettings(saved)
        end

        if ctx.ui and ctx.ui.doc_settings then
            pcall(function() ctx.ui.doc_settings:flush() end)
        end

        local function showProgress(idx, total, item)
            if session.closed then return end
            local name = (item and item.name) or ""
            session:show(singleButtonDialog(
                T(tr("Processing %1 / %2:\n%3"), tostring(idx), tostring(total), name),
                tr("Cancel"),
                function()
                    if session.runner then session.runner.cancel() end
                    if notify then notify(tr("Cancelling after current book…")) end
                end
            ))
        end

        local run_opts = {
            mode = mode,
            source_dir = chosen_dir,
            target_dir = (mode == "export") and chosen_dir or nil,
            backup_enabled = backup_enabled,
            backup_dir = EpubBatch.defaultBackupDir(chosen_dir),
            keep_original_name = false,
            append_tag = false,
            preserve_subdirs = false,
            skip_tagged = true,
            sync_sidecar = true,
            lang = "all",
            active_doc_file = nil,
        }

        session.runner = EpubBatch.runAsync(items, run_opts, {
            ui_manager = UIManager,
            on_progress = showProgress,
            on_complete = function(state)
                session.runner = nil
                if ctx.refreshFileManager then
                    pcall(ctx.refreshFileManager)
                end
                if session.closed then return end

                local reopen_path = nil
                if active_norm then
                    for _, res in ipairs(state.results or {}) do
                        if normalizePath(res.source_path) == active_norm
                                and res.status == "done"
                                and type(res.dest_path) == "string"
                                and res.dest_path ~= "" then
                            reopen_path = res.dest_path
                            break
                        end
                    end
                end

                local summary = T(
                    tr("ONBOARD_BATCH_SUMMARY"),
                    tostring(state.done or 0),
                    tostring(state.skipped or 0),
                    tostring(state.failed or 0),
                    tostring(state.total_quotes or 0)
                )

                if state.cancelled then
                    summary = tr("Batch processing cancelled.") .. "\n\n" .. summary
                end

                if reopen_path then
                    session:markDone()
                    session:show(singleButtonDialog(
                        summary .. "\n\n" .. tr("ONBOARD_BATCH_REOPEN_HINT"),
                        tr("ONBOARD_BTN_REOPEN"),
                        function()
                            session.reloading = true
                            session:finish()
                            local ok_reader, ReaderUI = pcall(require, "apps/reader/readerui")
                            if ok_reader and ReaderUI and type(ReaderUI.showReader) == "function" then
                                UIManager:nextTick(function()
                                    ReaderUI:showReader(reopen_path)
                                end)
                            end
                        end
                    ))
                else
                    session:show(singleButtonDialog(
                        summary,
                        tr("ONBOARD_BTN_CONTINUE"),
                        function()
                            session:transition(showStep6)
                        end
                    ))
                end
            end,
        })
    end

    showStep5 = function(preselected_dir)
        if session.closed then return end
        local doc_file = ctx.ui and ctx.ui.document and ctx.ui.document.file or nil
        local default_dir = preselected_dir
            or (doc_file and parentDir(doc_file))
            or (ctx.getDefaultBrowseDir and ctx.getDefaultBrowseDir())
            or "/"

        if preselected_dir then
            local items, scan_err = EpubBatch.scanFolder(preselected_dir, {
                recursive = false,
                backup_dir = EpubBatch.defaultBackupDir(preselected_dir),
            })
            if scan_err or #items == 0 then
                local msg = scan_err
                    and T(tr("Cannot scan source folder: %1"), tostring(scan_err))
                    or tr("No EPUB files found in the selected source folder.")
                session:show(ConfirmBox:new{
                    text = msg,
                    ok_text = tr("ONBOARD_BTN_REPICK_FOLDER"),
                    cancel_text = tr("ONBOARD_BTN_SKIP"),
                    dismissable = false,
                    ok_callback = function()
                        session:transition(function()
                            openDirectoryChooser(preselected_dir, function(next_dir)
                                showStep5(next_dir)
                            end)
                        end)
                    end,
                    cancel_callback = function()
                        session:transition(function()
                            showSkipReminder(tr("ONBOARD_SKIP_BATCH_TEXT"))
                        end)
                    end,
                })
                return
            end

            session:show(ButtonDialog:new{
                title = T(tr("ONBOARD_SOURCE_POLICY_TITLE"), tostring(#items), preselected_dir),
                title_align = "center",
                dismissable = false,
                buttons = {
                    {
                        {
                            text = tr("ONBOARD_BTN_BACKUP_RECOMMENDED"),
                            callback = function()
                                session:transition(function()
                                    runBatch(preselected_dir, "overwrite", true)
                                end)
                            end,
                        },
                    },
                    {
                        {
                            text = tr("ONBOARD_BTN_KEEP_IN_PLACE"),
                            callback = function()
                                session:transition(function()
                                    runBatch(preselected_dir, "export", false)
                                end)
                            end,
                        },
                    },
                    {
                        {
                            text = tr("ONBOARD_BTN_DELETE_SOURCE"),
                            callback = function()
                                session:transition(function()
                                    session:show(ConfirmBox:new{
                                        text = tr("ONBOARD_DELETE_CONFIRM_TEXT"),
                                        ok_text = tr("ONBOARD_BTN_DELETE_CONFIRM"),
                                        cancel_text = tr("Cancel"),
                                        dismissable = false,
                                        ok_callback = function()
                                            session:transition(function()
                                                runBatch(preselected_dir, "overwrite", false)
                                            end)
                                        end,
                                        cancel_callback = function()
                                            session:transition(function()
                                                showStep5(preselected_dir)
                                            end)
                                        end,
                                    })
                                end)
                            end,
                        },
                    },
                    {
                        {
                            text = tr("Cancel"),
                            callback = function()
                                session:transition(function()
                                    showSkipReminder(tr("ONBOARD_SKIP_BATCH_TEXT"))
                                end)
                            end,
                        },
                    },
                },
            })
            return
        end

        session:show(ConfirmBox:new{
            text = tr("ONBOARD_BATCH_INTRO"),
            ok_text = tr("ONBOARD_BTN_PICK_FOLDER"),
            cancel_text = tr("ONBOARD_BTN_SKIP"),
            dismissable = false,
            ok_callback = function()
                session:transition(function()
                    openDirectoryChooser(default_dir, function(chosen_dir)
                        showStep5(chosen_dir)
                    end)
                end)
            end,
            cancel_callback = function()
                session:transition(function()
                    showSkipReminder(tr("ONBOARD_SKIP_BATCH_TEXT"))
                end)
            end,
        })
    end

    showStep4 = function()
        if session.closed then return end
        local doc_file = ctx.ui and ctx.ui.document and ctx.ui.document.file or nil
        if not isEpubPath(doc_file) then
            session:show(singleButtonDialog(
                tr("ONBOARD_NON_EPUB_TEXT"),
                tr("ONBOARD_BTN_GOT_IT"),
                function()
                    session:transition(showStep6)
                end
            ))
            return
        end

        session:show(ConfirmBox:new{
            text = tr("ONBOARD_ASK_DIALOGUE"),
            ok_text = tr("ONBOARD_BTN_WANT_DIALOGUE"),
            cancel_text = tr("ONBOARD_BTN_NO_DIALOGUE"),
            dismissable = false,
            ok_callback = function()
                session:transition(function()
                    showStep5(nil)
                end)
            end,
            cancel_callback = function()
                session:transition(function()
                    showSkipReminder(tr("ONBOARD_SKIP_GUIDE_TEXT"))
                end)
            end,
        })
    end

    showSkillCard = function(index)
        if session.closed then return end
        local total = #SKILL_CARDS
        local card_key = SKILL_CARDS[index]
        if not card_key then
            showStep4()
            return
        end

        local is_first = (index <= 1)
        local is_last = (index >= total)

        session:show(ConfirmBox:new{
            text = tr(card_key),
            ok_text = is_last and tr("ONBOARD_BTN_CONTINUE") or tr("ONBOARD_BTN_NEXT"),
            cancel_text = is_first and tr("ONBOARD_BTN_SKIP_TOUR") or tr("ONBOARD_BTN_PREV"),
            dismissable = false,
            ok_callback = function()
                session:transition(function()
                    if is_last then
                        showStep4()
                    else
                        showSkillCard(index + 1)
                    end
                end)
            end,
            cancel_callback = function()
                session:transition(function()
                    if is_first then
                        showStep4()
                    else
                        showSkillCard(index - 1)
                    end
                end)
            end,
        })
    end

    showStep2 = function()
        if session.closed then return end
        session:show(singleButtonDialog(
            tr("ONBOARD_PREVIEW_TEXT"),
            tr("ONBOARD_BTN_I_SEE"),
            function()
                session:transition(function()
                    showSkillCard(1)
                end)
            end
        ))
    end

    showStep1 = function(gao_count)
        if session.closed then return end
        if gao_count >= Onboarding.MAX_GAO_TAPS then
            session:show(singleButtonDialog(
                tr("ONBOARD_EASTER_EGG_TEXT"),
                tr("ONBOARD_BTN_FAREWELL"),
                function()
                    session:finish()
                end
            ))
            return
        end

        local question = (gao_count == 0)
            and tr("ONBOARD_ASK_PRO")
            or tr("ONBOARD_ASK_PRO_AGAIN")
        local novice_label = (gao_count == 0)
            and tr("ONBOARD_BTN_NOVICE")
            or tr("ONBOARD_BTN_EGG")
        session:show(ConfirmBox:new{
            text = question,
            ok_text = Onboarding.gaoButtonText(tr, T, gao_count),
            cancel_text = novice_label,
            dismissable = false,
            ok_callback = function()
                session:transition(function()
                    showStep1(gao_count + 1)
                end)
            end,
            cancel_callback = function()
                session:transition(showStep2)
            end,
        })
    end

    showStep1(0)
    return session
end

return Onboarding
