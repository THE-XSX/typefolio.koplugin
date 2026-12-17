-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

-- settings/updater_menu.lua
-- UI menu and interactive flows for automatic GitHub Release update checking,
-- gh-proxy.com accelerated downloads, and staged in-place installation.

local item_path = debug.getinfo(1, "S").source:sub(2)
local PLUGIN_ROOT = item_path:match("(.*[/\\]typefolio%.koplugin[/\\])")
    or item_path:match("(.*[/\\])settings[/\\]")
    or item_path:match("(.*[/\\])")
    or "plugins/typefolio.koplugin/"

local ModuleLoader = dofile(PLUGIN_ROOT .. "core/module_loader.lua")
local Updater = ModuleLoader.load(PLUGIN_ROOT, "tools/updater.lua")

local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local Screen = Device.screen

local UpdaterMenu = {}

local function trim(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function readSettings(ctx)
    local raw = ctx and ctx.getUpdaterSettings and ctx.getUpdaterSettings()
    return Updater.normalizeSettings(raw)
end

local function saveSettings(ctx, raw)
    local normalized = Updater.normalizeSettings(raw)
    if ctx and ctx.saveUpdaterSettings then
        ctx.saveUpdaterSettings(normalized)
    end
    return normalized
end

local function formatTimestamp(ts, tr)
    local num = tonumber(ts)
    if not num or num <= 0 then
        return tr("Never")
    end
    return os.date("%Y-%m-%d %H:%M", num)
end

local function formatSize(bytes)
    local num = tonumber(bytes)
    if not num or num <= 0 then return nil end
    if num < 1024 * 1024 then
        return string.format("%.1f KB", num / 1024)
    end
    return string.format("%.2f MB", num / (1024 * 1024))
end

function UpdaterMenu.runDownloadAndInstall(ctx, check_result)
    local tr = ctx.tr
    local T = ctx.T
    local showInfo = ctx.showInfo
    local release = check_result and check_result.release
    if not release or not ctx.plugin_root or not ctx.data_dir then
        showInfo(tr("Update installation failed: missing plugin paths."))
        return
    end

    local settings = readSettings(ctx)
    local norm_data = ctx.data_dir:gsub("\\", "/"):gsub("/+$", "")
    local work_dir = norm_data .. "/cache/typefolio_update"
    local zip_path = work_dir .. "/typefolio.koplugin.zip"

    local dl_text = settings.use_proxy
        and tr("Downloading update via gh-proxy.com…")
        or tr("Downloading update from GitHub…")
    local downloading_msg = InfoMessage:new{ text = dl_text }
    UIManager:show(downloading_msg)
    UIManager:forceRePaint()

    local dl = Updater.downloadRelease(release, settings, zip_path, {
        user_agent_version = ctx.plugin_version,
    })
    UIManager:close(downloading_msg)

    if not dl or not dl.ok then
        showInfo(T(tr("Update download failed: %1"), tostring(dl and dl.err or "unknown")))
        return
    end

    local installing_msg = InfoMessage:new{ text = tr("Installing update…") }
    UIManager:show(installing_msg)
    UIManager:forceRePaint()

    local inst = Updater.installZip(zip_path, ctx.plugin_root, work_dir)
    UIManager:close(installing_msg)

    if not inst or not inst.ok then
        showInfo(T(tr("Update installation failed: %1"), tostring(inst and inst.err or "unknown")))
        return
    end

    settings.ignored_version = nil
    settings.latest_version = inst.new_version or release.version
    saveSettings(ctx, settings)

    local final_ver = tostring(inst.new_version or release.version)
    local restart_prompt = T(
        tr("Type Folio has been updated to v%1. Restart KOReader now to apply the update?"),
        final_ver
    )
    if type(UIManager.askForRestart) == "function" then
        UIManager:askForRestart(restart_prompt)
    else
        showInfo(restart_prompt)
    end
end

function UpdaterMenu.showUpdateDialog(ctx, check_result)
    local tr = ctx.tr
    local T = ctx.T
    local notify = ctx.notify
    local release = check_result and check_result.release
    if not release then return end

    local settings = readSettings(ctx)
    local current_version = tostring(check_result.current_version or ctx.plugin_version or "0.0.0")
    local channel_label = settings.use_proxy
        and T(tr("Accelerated (%1)"), settings.proxy_url)
        or tr("Direct GitHub")

    local size_str = formatSize(release.asset_size)
    local asset_desc = size_str
        and string.format("%s (%s)", tostring(release.asset_name or ""), size_str)
        or tostring(release.asset_name or "")

    local notes = trim(release.body)
    if notes == "" then
        notes = tr("No release notes provided.")
    end

    local body_lines = {
        T(tr("Current version: v%1"), current_version),
        T(tr("Latest version: v%1"), tostring(release.version)),
        T(tr("Download channel: %1"), channel_label),
        T(tr("Package: %1"), asset_desc),
        "",
        notes,
    }

    local viewer
    viewer = TextViewer:new{
        title = T(tr("Update available: v%1"), tostring(release.version)),
        text = table.concat(body_lines, "\n"),
        add_default_buttons = false,
        height = math.floor(Screen:getHeight() * 0.78),
        buttons_table = {
            {
                {
                    text = tr("Download & install"),
                    callback = function()
                        UIManager:close(viewer)
                        UpdaterMenu.runDownloadAndInstall(ctx, check_result)
                    end,
                },
                {
                    text = tr("Skip this version"),
                    callback = function()
                        local next_settings = readSettings(ctx)
                        next_settings.ignored_version = release.version
                        saveSettings(ctx, next_settings)
                        UIManager:close(viewer)
                        notify(T(tr("Skipped version v%1"), tostring(release.version)))
                    end,
                },
                {
                    text = tr("Later"),
                    callback = function()
                        UIManager:close(viewer)
                    end,
                },
            },
        },
    }
    UIManager:show(viewer)
end

function UpdaterMenu.runCheck(ctx, opts)
    opts = opts or {}
    local manual = opts.manual == true
    local tr = ctx.tr
    local T = ctx.T
    local showInfo = ctx.showInfo
    local current_version = ctx.plugin_version or "0.0.0"

    local ok_net, NetworkMgr = pcall(require, "ui/network/manager")

    if manual then
        local function performManualCheck()
            local settings = readSettings(ctx)
            local checking_msg = InfoMessage:new{ text = tr("Checking for updates…") }
            UIManager:show(checking_msg)
            UIManager:forceRePaint()

            local res = Updater.checkForUpdate(current_version, settings, { silent = false })
            UIManager:close(checking_msg)

            if not res or not res.ok then
                showInfo(T(tr("Failed to check for updates: %1"), tostring(res and res.err or "unknown")))
                return
            end

            settings.last_check_ts = os.time()
            settings.latest_version = res.release.version
            saveSettings(ctx, settings)

            if opts.touchmenu and type(opts.touchmenu.updateItems) == "function" then
                pcall(opts.touchmenu.updateItems, opts.touchmenu)
            end

            if res.has_update then
                UpdaterMenu.showUpdateDialog(ctx, res)
            else
                showInfo(T(tr("Type Folio is up to date (v%1)."), current_version))
            end
        end

        if ok_net and NetworkMgr and type(NetworkMgr.runWhenOnline) == "function" then
            NetworkMgr:runWhenOnline(performManualCheck)
        else
            performManualCheck()
        end
        return
    end

    -- Silent background check: only when due and already online.
    local settings = readSettings(ctx)
    if not Updater.shouldAutoCheck(settings, os.time()) then
        return
    end
    if not (ok_net and NetworkMgr and type(NetworkMgr.isOnline) == "function" and NetworkMgr:isOnline() == true) then
        return
    end

    local res = Updater.checkForUpdate(current_version, settings, { silent = true })
    if not res or not res.ok or not res.release then
        return
    end

    settings.last_check_ts = os.time()
    settings.latest_version = res.release.version
    saveSettings(ctx, settings)

    if res.has_update and settings.ignored_version ~= res.release.version then
        UpdaterMenu.showUpdateDialog(ctx, res)
    end
end

function UpdaterMenu.items(ctx)
    local tr = ctx.tr
    local T = ctx.T
    local notify = ctx.notify
    local showInfo = ctx.showInfo
    local current_version = tostring(ctx.plugin_version or "0.0.0")

    return {
        {
            text = T(tr("Check for updates now (v%1)"), current_version),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                UpdaterMenu.runCheck(ctx, {
                    manual = true,
                    touchmenu = touchmenu_instance,
                })
            end,
        },
        {
            text = tr("Auto-check for updates on startup"),
            help_text = tr("Quietly checks GitHub Releases once every 24 hours when already connected to Wi-Fi, without prompting to turn on Wi-Fi."),
            keep_menu_open = true,
            checked_func = function()
                return readSettings(ctx).auto_check == true
            end,
            callback = function(touchmenu_instance)
                local settings = readSettings(ctx)
                settings.auto_check = not settings.auto_check
                saveSettings(ctx, settings)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        },
        {
            text = tr("Accelerate downloads via gh-proxy.com"),
            help_text = tr("Routes GitHub Release API and zip downloads through gh-proxy.com first, and automatically falls back to direct GitHub if the proxy fails."),
            keep_menu_open = true,
            checked_func = function()
                return readSettings(ctx).use_proxy == true
            end,
            callback = function(touchmenu_instance)
                local settings = readSettings(ctx)
                settings.use_proxy = not settings.use_proxy
                saveSettings(ctx, settings)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        },
        {
            text_func = function()
                return T(tr("Acceleration proxy URL: %1"), readSettings(ctx).proxy_url)
            end,
            enabled_func = function()
                return readSettings(ctx).use_proxy == true
            end,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local settings = readSettings(ctx)
                local dialog
                dialog = InputDialog:new{
                    title = tr("GitHub acceleration proxy URL"),
                    input = settings.proxy_url,
                    input_hint = Updater.DEFAULT_PROXY_URL,
                    buttons = {{{
                        text = tr("Cancel"),
                        callback = function() UIManager:close(dialog) end,
                    }, {
                        text = tr("Reset default"),
                        callback = function()
                            local next_settings = readSettings(ctx)
                            next_settings.proxy_url = Updater.DEFAULT_PROXY_URL
                            saveSettings(ctx, next_settings)
                            UIManager:close(dialog)
                            notify(T(tr("Proxy URL set to %1"), Updater.DEFAULT_PROXY_URL))
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end,
                    }, {
                        text = tr("Save"),
                        is_enter_default = true,
                        callback = function()
                            local normalized = Updater.normalizeProxyUrl(dialog:getInputText())
                            if not normalized then
                                notify(tr("Please enter a valid http/https proxy URL (e.g. https://gh-proxy.com/)."))
                                return true
                            end
                            local next_settings = readSettings(ctx)
                            next_settings.proxy_url = normalized
                            saveSettings(ctx, next_settings)
                            UIManager:close(dialog)
                            notify(T(tr("Proxy URL set to %1"), normalized))
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end,
                    }}},
                }
                UIManager:show(dialog)
                dialog:onShowKeyboard()
            end,
        },
        {
            text_func = function()
                local skipped = readSettings(ctx).ignored_version
                if skipped then
                    return T(tr("Clear skipped version (%1)"), skipped)
                end
                return tr("Clear skipped version")
            end,
            enabled_func = function()
                return readSettings(ctx).ignored_version ~= nil
            end,
            keep_menu_open = true,
            separator = true,
            callback = function(touchmenu_instance)
                local settings = readSettings(ctx)
                settings.ignored_version = nil
                saveSettings(ctx, settings)
                notify(tr("Skipped version cleared."))
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        },
        {
            text_func = function()
                local settings = readSettings(ctx)
                if settings.latest_version and Updater.isNewer(settings.latest_version, current_version) then
                    return T(tr("Version: v%1 (latest: v%2)"), current_version, settings.latest_version)
                end
                return T(tr("Version: v%1 (checked: %2)"), current_version, formatTimestamp(settings.last_check_ts, tr))
            end,
            keep_menu_open = true,
            callback = function()
                local settings = readSettings(ctx)
                local channel = settings.use_proxy
                    and T(tr("Accelerated (%1)"), settings.proxy_url)
                    or tr("Direct GitHub")
                local lines = {
                    T(tr("Current version: v%1"), current_version),
                    T(tr("Repository: %1"), Updater.REPO_OWNER .. "/" .. Updater.REPO_NAME),
                    T(tr("Download channel: %1"), channel),
                    T(tr("Last checked: %1"), formatTimestamp(settings.last_check_ts, tr)),
                    T(tr("Latest detected: %1"), settings.latest_version and ("v" .. settings.latest_version) or tr("Unknown")),
                }
                if settings.ignored_version then
                    table.insert(lines, T(tr("Skipped version: v%1"), settings.ignored_version))
                end
                showInfo(table.concat(lines, "\n"))
            end,
        },
    }
end

return UpdaterMenu
