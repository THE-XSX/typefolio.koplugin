-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

-- tools/updater.lua
-- GitHub Release update checker, gh-proxy.com accelerated downloader (with
-- automatic direct-GitHub fallback), and staged zip installer with rollback.

local io = require("io")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")

local Updater = {
    REPO_OWNER = "THE-XSX",
    REPO_NAME = "typefolio.koplugin",
    DEFAULT_PROXY_URL = "https://gh-proxy.com/",
    API_LATEST_URL = "https://api.github.com/repos/THE-XSX/typefolio.koplugin/releases/latest",
    CHECK_INTERVAL_SECONDS = 24 * 60 * 60,
    MAX_REDIRECTS = 6,
    SETTINGS_KEY = "typefolio_updater",
}

local MAX_MEMORY_BODY_BYTES = 2 * 1024 * 1024

local function trim(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function loadJson()
    local ok, mod = pcall(require, "rapidjson")
    if ok and type(mod) == "table" and type(mod.decode) == "function" then
        return mod
    end
    ok, mod = pcall(require, "json")
    if ok and type(mod) == "table" and type(mod.decode) == "function" then
        return mod
    end
    return nil, "json library unavailable"
end

local function ensureDir(dir_path)
    if type(dir_path) ~= "string" or dir_path == "" then
        return false, "invalid directory"
    end
    local norm = dir_path:gsub("\\", "/"):gsub("/+$", "")
    if norm == "" then return true end
    if lfs.attributes(norm, "mode") == "directory" then
        return true
    end
    if util and type(util.makePath) == "function" then
        local ok, err = util.makePath(norm)
        if ok or lfs.attributes(norm, "mode") == "directory" then
            return true
        end
        return false, err or "failed to create directory"
    end
    return false, "makePath unavailable"
end

local function parentDir(path)
    local norm = (path or ""):gsub("\\", "/")
    return norm:match("^(.*)/[^/]+$")
end

local function ensureParentDir(file_path)
    local dir = parentDir(file_path)
    if not dir or dir == "" then return true end
    return ensureDir(dir)
end

local function copyFileBytes(src_path, dest_path)
    local src_fh, src_err = io.open(src_path, "rb")
    if not src_fh then return false, src_err or "cannot open source file" end
    local ok_dir, dir_err = ensureParentDir(dest_path)
    if not ok_dir then
        src_fh:close()
        return false, dir_err
    end
    local dest_fh, dest_err = io.open(dest_path, "wb")
    if not dest_fh then
        src_fh:close()
        return false, dest_err or "cannot open destination file"
    end
    while true do
        local chunk = src_fh:read(65536)
        if not chunk then break end
        local w_ok, w_err = dest_fh:write(chunk)
        if not w_ok then
            src_fh:close()
            dest_fh:close()
            os.remove(dest_path)
            return false, w_err or "write error"
        end
    end
    src_fh:close()
    dest_fh:close()
    return true
end

local function removeTree(path)
    if type(path) ~= "string" or path == "" then return end
    local mode = lfs.attributes(path, "mode")
    if not mode then return end
    if mode ~= "directory" then
        os.remove(path)
        return
    end
    local ok, iter, state = pcall(lfs.dir, path)
    if ok and iter then
        for entry in iter, state do
            if entry ~= "." and entry ~= ".." then
                removeTree(path .. "/" .. entry)
            end
        end
    end
    lfs.rmdir(path)
end

local function findHeaderInsensitive(headers, name)
    if type(headers) ~= "table" then return nil end
    local target = name:lower()
    for k, v in pairs(headers) do
        if type(k) == "string" and k:lower() == target then
            return v
        end
    end
    return nil
end

local function resolveRedirectUrl(base_url, location, socket_url)
    if type(location) ~= "string" or location == "" then return nil end
    location = trim(location)
    if location:match("^https?://") then
        return location
    end
    if socket_url and type(socket_url.absolute) == "function" then
        local ok, resolved = pcall(socket_url.absolute, base_url, location)
        if ok and type(resolved) == "string" and resolved:match("^https?://") then
            return resolved
        end
    end
    local scheme, authority = base_url:match("^(https?)://([^/]+)")
    if scheme and authority then
        if location:sub(1, 2) == "//" then
            return scheme .. ":" .. location
        elseif location:sub(1, 1) == "/" then
            return scheme .. "://" .. authority .. location
        end
    end
    return nil
end

function Updater.normalizeProxyUrl(url)
    if type(url) ~= "string" then return nil, "invalid_proxy_url" end
    local trimmed = trim(url)
    if trimmed == "" or trimmed:find("[%s%c]") then
        return nil, "invalid_proxy_url"
    end
    local scheme, rest = trimmed:match("^(https?)://(.+)$")
    if not scheme or not rest or rest == "" then
        return nil, "invalid_proxy_url"
    end
    local host = rest:match("^([^/]+)")
    if not host or host == "" or not host:find("[%w]") then
        return nil, "invalid_proxy_url"
    end
    local normalized = trimmed:gsub("/+$", "") .. "/"
    return normalized, nil
end

function Updater.normalizeSettings(raw)
    local src = type(raw) == "table" and raw or {}
    local proxy_url = Updater.normalizeProxyUrl(src.proxy_url) or Updater.DEFAULT_PROXY_URL
    local last_check_ts = tonumber(src.last_check_ts) or 0
    if last_check_ts < 0 then last_check_ts = 0 end
    local latest_version = (type(src.latest_version) == "string" and src.latest_version ~= "")
        and src.latest_version or nil
    local ignored_version = (type(src.ignored_version) == "string" and src.ignored_version ~= "")
        and src.ignored_version or nil

    return {
        auto_check = src.auto_check ~= false,
        use_proxy = src.use_proxy ~= false,
        proxy_url = proxy_url,
        last_check_ts = math.floor(last_check_ts),
        latest_version = latest_version,
        ignored_version = ignored_version,
    }
end

function Updater.buildDownloadUrl(raw_url, settings)
    if type(raw_url) ~= "string" or raw_url == "" then return raw_url end
    local cfg = Updater.normalizeSettings(settings)
    if not cfg.use_proxy then
        return raw_url
    end
    local proxy = Updater.normalizeProxyUrl(cfg.proxy_url)
    if not proxy then
        return raw_url
    end
    if raw_url:sub(1, #proxy) == proxy then
        return raw_url
    end
    return proxy .. raw_url
end

function Updater.shouldAutoCheck(settings, now_ts)
    local cfg = Updater.normalizeSettings(settings)
    if not cfg.auto_check then return false end
    local now = tonumber(now_ts) or os.time()
    return (now - (cfg.last_check_ts or 0)) >= Updater.CHECK_INTERVAL_SECONDS
end

function Updater.parseVersion(ver_str)
    if type(ver_str) ~= "string" then return nil end
    local s = trim(ver_str):gsub("^[vV]%.?", "")
    if s == "" then return nil end
    local core, prerelease = s:match("^([^%-]+)%-(.+)$")
    core = core or s
    if core == "" or not core:match("^[%d%.]+$") then
        return nil
    end
    local parts = {}
    for seg in (core .. "."):gmatch("(%d*)%.") do
        if seg == "" then return nil end
        table.insert(parts, tonumber(seg))
    end
    if #parts == 0 then return nil end
    return {
        parts = parts,
        prerelease = prerelease ~= "" and prerelease or nil,
        normalized = s,
    }
end

function Updater.compareVersions(a, b)
    local pa = Updater.parseVersion(a)
    local pb = Updater.parseVersion(b)
    if not pa or not pb then return nil end
    local max_len = math.max(#pa.parts, #pb.parts)
    for i = 1, max_len do
        local va = pa.parts[i] or 0
        local vb = pb.parts[i] or 0
        if va < vb then return -1 end
        if va > vb then return 1 end
    end
    if pa.prerelease == pb.prerelease then
        return 0
    elseif not pa.prerelease and pb.prerelease then
        return 1
    elseif pa.prerelease and not pb.prerelease then
        return -1
    end
    return pa.prerelease < pb.prerelease and -1 or 1
end

function Updater.isNewer(remote_ver, local_ver)
    return Updater.compareVersions(remote_ver, local_ver) == 1
end

function Updater.httpGet(url, opts)
    opts = opts or {}
    if type(url) ~= "string" or not url:match("^https?://") then
        return { ok = false, err = "invalid_url" }
    end

    local ok_http, http = pcall(require, "socket.http")
    local ok_https, https = pcall(require, "ssl.https")
    local ok_su, socketutil = pcall(require, "socketutil")
    local ok_url, socket_url = pcall(require, "socket.url")

    if not ok_http or type(http) ~= "table" then
        return { ok = false, err = "socket_http_unavailable" }
    end

    local block_timeout = tonumber(opts.block_timeout) or 10
    local total_timeout = tonumber(opts.total_timeout) or 25
    local ua = "typefolio.koplugin/" .. tostring(opts.user_agent_version or "0.0.0")
    local current_url = url

    for _ = 0, Updater.MAX_REDIRECTS do
        local is_https = current_url:match("^https://") ~= nil
        local requester = is_https and (ok_https and https and https.request) or http.request
        if type(requester) ~= "function" then
            return { ok = false, err = is_https and "ssl_https_unavailable" or "http_request_unavailable" }
        end

        local dest_path = opts.dest_path
        local fh = nil
        local chunks = nil
        local total_bytes = 0
        local sink_err = nil

        if dest_path then
            local ok_dir, dir_err = ensureParentDir(dest_path)
            if not ok_dir then
                return { ok = false, err = dir_err }
            end
            local open_err
            fh, open_err = io.open(dest_path, "wb")
            if not fh then
                return { ok = false, err = open_err or "cannot_open_dest_file" }
            end
        else
            chunks = {}
        end

        local sink = function(chunk, err)
            if chunk == nil then
                if err then sink_err = tostring(err) end
                return 1
            end
            if chunk == "" then return 1 end
            total_bytes = total_bytes + #chunk
            if fh then
                local w_ok, w_err = fh:write(chunk)
                if not w_ok then
                    sink_err = w_err or "file_write_failed"
                    return nil, sink_err
                end
            else
                if total_bytes > MAX_MEMORY_BODY_BYTES then
                    sink_err = "response_too_large"
                    return nil, sink_err
                end
                table.insert(chunks, chunk)
            end
            return 1
        end

        local req_headers = {
            ["User-Agent"] = ua,
        }
        if opts.accept then
            req_headers["Accept"] = opts.accept
        end

        if ok_su and socketutil and type(socketutil.set_timeout) == "function" then
            pcall(socketutil.set_timeout, socketutil, block_timeout, total_timeout)
        end

        local req_ok, res_or_err, code, res_headers, status_line = pcall(requester, {
            url = current_url,
            method = "GET",
            headers = req_headers,
            sink = sink,
            redirect = false,
        })

        if ok_su and socketutil and type(socketutil.reset_timeout) == "function" then
            pcall(socketutil.reset_timeout, socketutil)
        end

        if fh then
            pcall(fh.close, fh)
            fh = nil
        end

        if not req_ok then
            if dest_path then os.remove(dest_path) end
            return { ok = false, err = tostring(res_or_err or "request_exception") }
        end

        if sink_err then
            if dest_path then os.remove(dest_path) end
            return { ok = false, err = sink_err }
        end

        local numeric_code = tonumber(code)
        if not res_or_err and not numeric_code then
            if dest_path then os.remove(dest_path) end
            return { ok = false, err = tostring(code or status_line or "network_error") }
        end

        if numeric_code == 200 then
            return {
                ok = true,
                code = 200,
                body = chunks and table.concat(chunks) or nil,
                bytes = total_bytes,
                final_url = current_url,
            }
        elseif numeric_code == 301 or numeric_code == 302 or numeric_code == 303
                or numeric_code == 307 or numeric_code == 308 then
            if dest_path then os.remove(dest_path) end
            local location = findHeaderInsensitive(res_headers, "location")
            local next_url = resolveRedirectUrl(current_url, location, ok_url and socket_url or nil)
            if not next_url then
                return { ok = false, code = numeric_code, err = "invalid_redirect_location" }
            end
            current_url = next_url
        else
            if dest_path then os.remove(dest_path) end
            return {
                ok = false,
                code = numeric_code,
                err = "http_" .. tostring(numeric_code or code or "error"),
            }
        end
    end

    if opts.dest_path then os.remove(opts.dest_path) end
    return { ok = false, err = "too_many_redirects" }
end

function Updater.parseRelease(json_text)
    if type(json_text) ~= "string" or json_text == "" then
        return nil, "empty_response"
    end
    local json_mod, err = loadJson()
    if not json_mod then return nil, err end

    local ok, data = pcall(json_mod.decode, json_text)
    if not ok or type(data) ~= "table" then
        return nil, "invalid_release_json"
    end
    if type(data.tag_name) ~= "string" or trim(data.tag_name) == "" then
        return nil, "missing_tag_name"
    end

    local tag_name = trim(data.tag_name)
    local version = tag_name:gsub("^[vV]%.?", "")

    local exact_asset = nil
    local prefixed_asset = nil
    local any_zip_asset = nil

    if type(data.assets) == "table" then
        for _, asset in ipairs(data.assets) do
            if type(asset) == "table"
                    and type(asset.name) == "string"
                    and type(asset.browser_download_url) == "string"
                    and asset.browser_download_url ~= "" then
                local lowered = asset.name:lower()
                if lowered == "typefolio.koplugin.zip" and not exact_asset then
                    exact_asset = asset
                elseif lowered:match("typefolio.*%.zip$") and not prefixed_asset then
                    prefixed_asset = asset
                elseif lowered:match("%.zip$") and not any_zip_asset then
                    any_zip_asset = asset
                end
            end
        end
    end

    local chosen = exact_asset or prefixed_asset or any_zip_asset
    local asset_name = chosen and chosen.name or ("typefolio.koplugin-" .. tag_name .. ".zip")
    local asset_url = chosen and chosen.browser_download_url
        or string.format("https://github.com/%s/%s/archive/refs/tags/%s.zip",
            Updater.REPO_OWNER, Updater.REPO_NAME, tag_name)
    local asset_size = chosen and tonumber(chosen.size) or nil

    return {
        tag_name = tag_name,
        version = version,
        name = type(data.name) == "string" and data.name or tag_name,
        body = type(data.body) == "string" and data.body or "",
        html_url = type(data.html_url) == "string" and data.html_url or "",
        published_at = type(data.published_at) == "string" and data.published_at or "",
        asset_name = asset_name,
        asset_url = asset_url,
        asset_size = asset_size,
    }
end

function Updater.checkForUpdate(current_version, settings, opts)
    opts = opts or {}
    local cfg = Updater.normalizeSettings(settings)
    local block_timeout = opts.silent and 5 or 10
    local total_timeout = opts.silent and 10 or 25

    local candidates = {}
    if cfg.use_proxy then
        table.insert(candidates, {
            url = Updater.buildDownloadUrl(Updater.API_LATEST_URL, cfg),
            via_proxy = true,
        })
    end
    table.insert(candidates, {
        url = Updater.API_LATEST_URL,
        via_proxy = false,
    })

    local last_err = "network_error"
    for _, cand in ipairs(candidates) do
        local res = Updater.httpGet(cand.url, {
            block_timeout = block_timeout,
            total_timeout = total_timeout,
            accept = "application/vnd.github+json",
            user_agent_version = current_version,
        })
        if res.ok and res.body then
            local release, parse_err = Updater.parseRelease(res.body)
            if release then
                return {
                    ok = true,
                    has_update = Updater.isNewer(release.tag_name, current_version),
                    current_version = current_version,
                    release = release,
                    download_url = Updater.buildDownloadUrl(release.asset_url, cfg),
                    direct_download_url = release.asset_url,
                    metadata_via_proxy = cand.via_proxy,
                }
            else
                last_err = parse_err or "invalid_release_json"
            end
        else
            last_err = res.err or "network_error"
        end
    end

    return { ok = false, err = last_err }
end

function Updater.isValidZipFile(path)
    if type(path) ~= "string" or path == "" then return false end
    local attr = lfs.attributes(path)
    if not attr or attr.mode ~= "file" or (attr.size or 0) <= 100 then
        return false
    end
    local fh = io.open(path, "rb")
    if not fh then return false end
    local sig = fh:read(4)
    fh:close()
    return sig == "PK\003\004"
end

function Updater.downloadRelease(release, settings, dest_zip_path, opts)
    opts = opts or {}
    if type(release) ~= "table" or type(release.asset_url) ~= "string" or release.asset_url == "" then
        return { ok = false, err = "missing_asset_url" }
    end
    local ok_dir, dir_err = ensureParentDir(dest_zip_path)
    if not ok_dir then
        return { ok = false, err = dir_err }
    end

    local cfg = Updater.normalizeSettings(settings)
    local candidates = {}
    if cfg.use_proxy then
        table.insert(candidates, {
            url = Updater.buildDownloadUrl(release.asset_url, cfg),
            via_proxy = true,
        })
    end
    table.insert(candidates, {
        url = release.asset_url,
        via_proxy = false,
    })

    local last_err = "download_failed"
    for _, cand in ipairs(candidates) do
        os.remove(dest_zip_path)
        local res = Updater.httpGet(cand.url, {
            dest_path = dest_zip_path,
            block_timeout = tonumber(opts.block_timeout) or 15,
            total_timeout = tonumber(opts.total_timeout) or 120,
            user_agent_version = opts.user_agent_version,
        })
        if res.ok and Updater.isValidZipFile(dest_zip_path) then
            return {
                ok = true,
                path = dest_zip_path,
                bytes = res.bytes,
                used_proxy = cand.via_proxy,
                url = cand.url,
            }
        end
        os.remove(dest_zip_path)
        last_err = res.ok and "invalid_zip_archive" or (res.err or "download_failed")
    end

    return { ok = false, err = last_err }
end

local function isRegularFileEntry(entry)
    if type(entry) ~= "table" or type(entry.path) ~= "string" then return false end
    if entry.mode == "directory" then return false end
    if entry.path:sub(-1) == "/" then return false end
    return true
end

local function sanitizeEntryPath(raw_path)
    if type(raw_path) ~= "string" or raw_path == "" then return nil end
    if raw_path:find("\0", 1, true) then return nil end
    local norm = raw_path:gsub("\\", "/")
    if norm:sub(1, 1) == "/" or norm:match("^%a:") then
        return nil
    end
    local parts = {}
    for seg in norm:gmatch("[^/]+") do
        if seg == ".." then
            return nil
        elseif seg ~= "." and seg ~= "" then
            table.insert(parts, seg)
        end
    end
    if #parts == 0 then return nil end
    return table.concat(parts, "/")
end

local function shouldSkipRelPath(rel_path)
    if rel_path:match("^%.git/") or rel_path == ".git"
            or rel_path:match("^%.github/") or rel_path == ".github"
            or rel_path:match("^outputs/") or rel_path == "outputs"
            or rel_path:match("^tests/") or rel_path == "tests"
            or rel_path:match("^%.DS_Store$") or rel_path:match("/%.DS_Store$")
            or rel_path:match("^%.gitignore$")
            or rel_path == "tools/package.py" then
        return true
    end
    return false
end

local function detectRootPrefix(entries)
    local dirs = {}
    for _, item in ipairs(entries) do
        local p = item.path
        if p == "_meta.lua" or p == "main.lua" then
            dirs[""] = dirs[""] or {}
            dirs[""][p] = true
        else
            local prefix, rest = p:match("^([^/]+/)(.+)$")
            if prefix and (rest == "_meta.lua" or rest == "main.lua") then
                dirs[prefix] = dirs[prefix] or {}
                dirs[prefix][rest] = true
            end
        end
    end

    if dirs["typefolio.koplugin/"]
            and dirs["typefolio.koplugin/"]["_meta.lua"]
            and dirs["typefolio.koplugin/"]["main.lua"] then
        return "typefolio.koplugin/"
    end
    if dirs[""] and dirs[""]["_meta.lua"] and dirs[""]["main.lua"] then
        return ""
    end

    local candidates = {}
    for prefix, found in pairs(dirs) do
        if prefix ~= "" and found["_meta.lua"] and found["main.lua"] then
            table.insert(candidates, prefix)
        end
    end
    table.sort(candidates)
    return candidates[1]
end

local function writeFileSafe(dest_path, data)
    local ok_dir, dir_err = ensureParentDir(dest_path)
    if not ok_dir then return false, dir_err end
    local fh, err = io.open(dest_path, "wb")
    if not fh then return false, err or "cannot_open_file" end
    local w_ok, w_err = fh:write(data or "")
    fh:close()
    if not w_ok then
        os.remove(dest_path)
        return false, w_err or "write_failed"
    end
    return true
end

function Updater.installZip(zip_path, plugin_root, work_dir)
    if type(zip_path) ~= "string" or not Updater.isValidZipFile(zip_path) then
        return { ok = false, err = "invalid_zip_archive" }
    end
    if type(plugin_root) ~= "string" or plugin_root == "" then
        return { ok = false, err = "invalid_plugin_root" }
    end
    if type(work_dir) ~= "string" or work_dir == "" then
        return { ok = false, err = "invalid_work_dir" }
    end

    local ok_arch, Archiver = pcall(require, "ffi/archiver")
    if not ok_arch or type(Archiver) ~= "table" or not Archiver.Reader then
        return { ok = false, err = "archiver_unavailable" }
    end

    local reader = Archiver.Reader:new()
    if not reader:open(zip_path) then
        return { ok = false, err = "failed_to_open_zip" }
    end

    local entries = {}
    local bad_path = false
    local ok_scan, scan_err = pcall(function()
        for entry in reader:iterate() do
            if isRegularFileEntry(entry) then
                local clean = sanitizeEntryPath(entry.path)
                if not clean then
                    bad_path = true
                    break
                end
                table.insert(entries, { index = entry.index, path = clean })
            end
        end
    end)
    if not ok_scan or bad_path then
        pcall(reader.close, reader)
        return { ok = false, err = bad_path and "unsafe_archive_path" or tostring(scan_err) }
    end

    local prefix = detectRootPrefix(entries)
    if prefix == nil then
        pcall(reader.close, reader)
        return { ok = false, err = "missing_plugin_entry_files" }
    end

    local norm_work = work_dir:gsub("\\", "/"):gsub("/+$", "")
    local staging_dir = norm_work .. "/staging"
    local backup_dir = norm_work .. "/backup"
    removeTree(staging_dir)
    removeTree(backup_dir)
    local ok_stage_dir, stage_dir_err = ensureDir(staging_dir)
    if not ok_stage_dir then
        pcall(reader.close, reader)
        return { ok = false, err = stage_dir_err }
    end

    local staged_files = {}
    local ok_extract, extract_err = pcall(function()
        for _, item in ipairs(entries) do
            local rel_path = nil
            if prefix == "" then
                rel_path = item.path
            elseif item.path:sub(1, #prefix) == prefix then
                rel_path = item.path:sub(#prefix + 1)
            end
            if rel_path and rel_path ~= "" and not shouldSkipRelPath(rel_path) then
                local data = reader:extractToMemory(item.index)
                if data == nil then
                    error("failed_to_extract:" .. rel_path)
                end
                local ok_w, w_err = writeFileSafe(staging_dir .. "/" .. rel_path, data)
                if not ok_w then
                    error(w_err or "staging_write_failed")
                end
                table.insert(staged_files, rel_path)
            end
        end
    end)
    pcall(reader.close, reader)

    if not ok_extract or #staged_files == 0 then
        removeTree(staging_dir)
        return { ok = false, err = extract_err or "no_files_extracted" }
    end

    -- Validate staged _meta.lua and main.lua before modifying PLUGIN_ROOT.
    local meta_loader, meta_load_err = loadfile(staging_dir .. "/_meta.lua")
    if not meta_loader then
        removeTree(staging_dir)
        return { ok = false, err = "invalid_meta_lua:" .. tostring(meta_load_err) }
    end
    local ok_meta_run, meta = pcall(meta_loader)
    if not ok_meta_run or type(meta) ~= "table"
            or meta.name ~= "typefolio"
            or type(meta.version) ~= "string"
            or trim(meta.version) == "" then
        removeTree(staging_dir)
        return { ok = false, err = "invalid_plugin_metadata" }
    end

    local main_loader, main_load_err = loadfile(staging_dir .. "/main.lua")
    if not main_loader then
        removeTree(staging_dir)
        return { ok = false, err = "invalid_main_lua:" .. tostring(main_load_err) }
    end

    local norm_root = plugin_root:gsub("\\", "/"):gsub("/+$", "")
    local overwritten_files = {}
    local created_files = {}

    local function rollback()
        for _, rel in ipairs(created_files) do
            os.remove(norm_root .. "/" .. rel)
        end
        for _, rel in ipairs(overwritten_files) do
            local bkp = backup_dir .. "/" .. rel
            local dst = norm_root .. "/" .. rel
            if lfs.attributes(bkp, "mode") == "file" then
                os.remove(dst)
                copyFileBytes(bkp, dst)
            end
        end
    end

    for _, rel in ipairs(staged_files) do
        local src = staging_dir .. "/" .. rel
        local dst = norm_root .. "/" .. rel
        local tmp_dst = dst .. ".tf_upd_tmp"
        local existed = lfs.attributes(dst, "mode") == "file"

        if existed then
            local ok_bkp, bkp_err = copyFileBytes(dst, backup_dir .. "/" .. rel)
            if not ok_bkp then
                rollback()
                removeTree(staging_dir)
                removeTree(backup_dir)
                return { ok = false, err = "backup_failed:" .. tostring(bkp_err) }
            end
            table.insert(overwritten_files, rel)
        else
            table.insert(created_files, rel)
        end

        local ok_copy, copy_err = copyFileBytes(src, tmp_dst)
        if not ok_copy then
            os.remove(tmp_dst)
            rollback()
            removeTree(staging_dir)
            removeTree(backup_dir)
            return { ok = false, err = "install_copy_failed:" .. tostring(copy_err) }
        end

        if existed then
            os.remove(dst)
        end
        local ok_ren, ren_err = os.rename(tmp_dst, dst)
        if not ok_ren then
            local ok_fb, fb_err = copyFileBytes(tmp_dst, dst)
            os.remove(tmp_dst)
            if not ok_fb then
                rollback()
                removeTree(staging_dir)
                removeTree(backup_dir)
                return { ok = false, err = "install_rename_failed:" .. tostring(ren_err or fb_err) }
            end
        end
    end

    removeTree(staging_dir)
    removeTree(backup_dir)
    os.remove(zip_path)

    return {
        ok = true,
        files_updated = #staged_files,
        new_version = trim(meta.version),
    }
end

return Updater
