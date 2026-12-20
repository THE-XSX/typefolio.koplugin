-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

local item_path = debug.getinfo(1, "S").source:sub(2)
local PLUGIN_ROOT = item_path:match("(.*[/\\]typefolio%.koplugin[/\\])")
    or item_path:match("^(.*)core[/\\]") or item_path:match("(.*[/\\])")
    or "plugins/typefolio.koplugin/"
local ModuleLoader = dofile(PLUGIN_ROOT .. "core/module_loader.lua")
local TextNodes = ModuleLoader.load(PLUGIN_ROOT, "core/text_nodes.lua")
local EpubDialogueTagger = ModuleLoader.load(PLUGIN_ROOT, "tools/epub_dialogue_tagger.lua")

local BookContext = {}
BookContext.__index = BookContext

local function safeCall(fn)
    local ok, a, b, c = pcall(fn)
    if ok then return a, b, c end
    return nil
end

local function validBox(box)
    return type(box) == "table" and type(box.x) == "number" and type(box.y) == "number"
        and type(box.w) == "number" and type(box.h) == "number"
        and box.w > 0 and box.h > 0
end

local function clipBox(box, width, height)
    if not validBox(box) then return nil end
    local x0 = math.max(0, box.x)
    local y0 = math.max(0, box.y)
    local x1 = math.min(width, box.x + box.w)
    local y1 = math.min(height, box.y + box.h)
    if x1 <= x0 or y1 <= y0 then return nil end
    return {
        x = x0,
        y = y0,
        w = x1 - x0,
        h = y1 - y0,
        is_heading = box.is_heading,
        is_blockquote = box.is_blockquote,
    }
end

local function modalHeight(boxes)
    local counts, best, best_count = {}, nil, 0
    for _, box in ipairs(boxes) do
        local height = math.floor(box.h)
        counts[height] = (counts[height] or 0) + 1
        if counts[height] > best_count then
            best, best_count = height, counts[height]
        end
    end
    return best
end

local function modalWidth(boxes)
    local counts, best, best_count = {}, nil, 0
    for _, box in ipairs(boxes) do
        local width = math.floor(box.w)
        counts[width] = (counts[width] or 0) + 1
        if counts[width] > best_count then
            best, best_count = width, counts[width]
        end
    end
    return best
end

local function isVerticalBoxes(boxes)
    if type(boxes) ~= "table" or #boxes == 0 then return false end
    local v, h = 0, 0
    for _, box in ipairs(boxes) do
        if box.h > box.w then
            v = v + 1
        elseif box.w > box.h then
            h = h + 1
        end
    end
    return v > h
end

-- crengine xpointers end in a character offset ("…/p[5]/text()[3].16"). Strip it to get the
-- element the pointer sits in, so every line of one paragraph shares a single cache entry
-- instead of each line paying for its own DOM read.
local function elementPath(xpointer)
    return xpointer:match("^(.*)%.%d+$") or xpointer
end

-- The block element a pointer sits in, the pointer's path relative to it, and the block's
-- tag. Lives in core/text_nodes.lua next to the segment parser that consumes it; this is the
-- right key for anything counted per paragraph, where `elementPath` stops at the text node.
local blockPath = TextNodes.blockPath

local function isOrderedRange(document, xp0, xp1)
    if not (xp0 and xp1) then return false end
    local comparison = safeCall(function()
        return document:compareXPointers(xp0, xp1)
    end)
    return comparison == 1
end

local function visibleRange(document)
    local xp0 = safeCall(function() return document:getXPointer() end)
    if not xp0 then return nil end
    local count = safeCall(function() return document:getVisiblePageNumberCount() end)
        or safeCall(function() return document:getVisiblePageCount() end) or 1
    local current = safeCall(function() return document:getCurrentPage() end)
    local last = safeCall(function() return document:getPageCount() end)
    if not (current and last) then return xp0, nil end
    -- getPageXPointer points at the start of a page, so the first page after
    -- the visible range is current + visible_pages.
    local next_page = current + math.max(count, 1)
    if next_page > last then return xp0, nil end
    return xp0, safeCall(function() return document:getPageXPointer(next_page) end)
end

function BookContext.new(opts)
    return setmetatable({
        ui = assert(opts.ui),
        screen_size = assert(opts.screen_size),
        has_tag_marker = opts.has_tag_marker,
        vertical_enabled = false,
        cache = {},
    }, BookContext)
end

function BookContext:setVerticalState(enabled)
    local next_enabled = enabled == true
    if self.vertical_enabled ~= next_enabled then
        self.vertical_enabled = next_enabled
        self:invalidate("vertical_state")
    end
end

function BookContext:invalidate(_reason)
    self.cache = {}
end

function BookContext:_page()
    if self.cache.page then
        return self.cache.page
    end
    local document = self.ui.document
    local width, height = self.screen_size()
    local page = safeCall(function() return document:getCurrentPage() end) or 1
    local visible_pages = safeCall(function() return document:getVisiblePageNumberCount() end)
        or safeCall(function() return document:getVisiblePageCount() end) or 1
    local page_count = safeCall(function() return document:getPageCount() end) or 1
    self.cache.page = {
        number = page,
        page_count = math.max(page_count, 1),
        visible_pages = math.max(visible_pages, 1),
        viewport = { x = 0, y = 0, w = width, h = height },
    }
    return self.cache.page
end

function BookContext:_chapter()
    if self.cache.chapter then
        return self.cache.chapter
    end
    local page = self:_page().number
    local toc = self.ui.toc
    local chapter = { title = "" }
    if toc then
        chapter.title = safeCall(function() return toc:getTocTitleByPage(page) end) or ""
        -- The readers' header/footer presets can hide the bar on a chapter's first
        -- page. ReaderToc knows the page each TOC entry starts on; the current page
        -- is a chapter start when its entry's page equals this page.
        local index = safeCall(function() return toc:getTocIndexByPage(page) end)
        local item = index and toc.toc and toc.toc[index]
        if item and item.page == page then
            chapter.is_start = true
        end
    end
    self.cache.chapter = chapter
    return chapter
end

function BookContext:_rawLines()
    if self.cache.raw_lines then
        return self.cache.raw_lines
    end
    local document = self.ui.document
    local page = self:_page()
    local raw
    local xp0, xp1 = self:_visibleRange()
    if xp0 and xp1 and isOrderedRange(document, xp0, xp1) then
        raw = safeCall(function()
            return document:getScreenBoxesFromPositions(xp0, xp1, true)
        end)
    end
    if type(raw) ~= "table" or #raw == 0 then
        local text = safeCall(function()
            return document:getTextFromPositions(
                { x = 0, y = 0 }, { x = page.viewport.w, y = page.viewport.h }, true)
        end)
        raw = text and text.sboxes or {}
    end

    local lines = {}
    for _, box in ipairs(type(raw) == "table" and raw or {}) do
        local clipped = clipBox(box, page.viewport.w, page.viewport.h)
        if clipped then table.insert(lines, clipped) end
    end
    if self.vertical_enabled or isVerticalBoxes(lines) then
        -- Vertical reading order: columns right-to-left, characters top-to-bottom.
        table.sort(lines, function(a, b)
            return a.x == b.x and a.y < b.y or a.x > b.x
        end)
    else
        table.sort(lines, function(a, b)
            return a.y == b.y and a.x < b.x or a.y < b.y
        end)
    end
    self.cache.raw_lines = lines
    return lines
end

-- Visible text for one screen line box. More reliable for dialogue detection
-- than HTML from a nearest-word xpointer: short quoted lines and Calibre's
-- nested <span class="dialogue"> wrappers both round-trip cleanly here.
function BookContext:textForBox(box)
    local document = self.ui.document
    if not validBox(box) then return nil end
    local raw_document = document._document
    -- In built-in vertical mode, raw_document uses unlaid-out horizontal
    -- coordinates, so route through document:getTextFromPositions (hooked by VerticalEngine).
    local has_raw_text = (not self.vertical_enabled)
        and raw_document
        and type(raw_document.getTextFromPositions) == "function"
    if not has_raw_text and type(document.getTextFromPositions) ~= "function" then
        return nil
    end
    local line_text_cache = self.cache.line_text
    if not line_text_cache then
        line_text_cache = {}
        self.cache.line_text = line_text_cache
    end
    local cached = line_text_cache[box]
    if cached ~= nil then
        if cached == false then return nil end
        return cached.text, cached.pos0
    end
    local x0, y0, x1, y1
    if box.h > box.w then
        x0 = box.x + math.max(1, math.floor(box.w * 0.25))
        x1 = box.x + math.max(2, math.floor(box.w * 0.75))
        y0 = box.y + 1
        y1 = box.y + math.max(2, box.h - 1)
    else
        x0 = box.x + 1
        y0 = box.y + math.max(1, math.floor(box.h * 0.25))
        x1 = box.x + math.max(2, box.w - 1)
        y1 = box.y + math.max(2, math.floor(box.h * 0.75))
    end
    local result
    if has_raw_text then
        result = safeCall(function()
            return raw_document:getTextFromPositions(x0, y0, x1, y1, false, false)
        end)
    end
    if type(result) ~= "table" and type(document.getTextFromPositions) == "function" then
        result = safeCall(function()
            return document:getTextFromPositions(
                { x = x0, y = y0 }, { x = x1, y = y1 }, true)
        end)
    end
    if type(result) ~= "table" or type(result.text) ~= "string" then
        line_text_cache[box] = false
        return nil
    end
    local text = result.text
        :gsub("\194\173", "") -- soft hyphen
        :gsub("\239\187\191", "") -- BOM
        :gsub("\194\160", " ") -- non-breaking space
        :gsub("%s+", " ")
        :gsub("^%s+", "")
        :gsub("%s+$", "")
    if text == "" then
        line_text_cache[box] = false
        return nil
    end
    cached = { text = text, pos0 = result.pos0 }
    line_text_cache[box] = cached
    return cached.text, cached.pos0
end

-- The visible range costs ~5 native calls to work out (current page, page count, visible
-- page count, two xpointers), so resolve it once per page and let every caller share it.
-- Cached as a table because a page legitimately resolves to (xp0, nil) near the book's end.
function BookContext:_visibleRange()
    local cached = self.cache.visible_range
    if cached then
        return cached[1], cached[2]
    end
    local xp0, xp1 = safeCall(function() return visibleRange(self.ui.document) end)
    self.cache.visible_range = { xp0, xp1 }
    return xp0, xp1
end

-- Block-level markup that makes an element a quote. Used per line to decide whether
-- "skip blockquotes" applies to it.
local QUOTE_BLOCK_MARKERS = {
    "<blockquote",
    "class=\"[^\"]*quote[^\"]*\"",
    "class=\"[^\"]*epigraph[^\"]*\"",
    "class=\"[^\"]*citation[^\"]*\"",
}

-- Markers that mean "somewhere on this page there is a quote". Deliberately broad: a false
-- positive only costs the per-line probes that used to run unconditionally, while a false
-- negative would underline a quote.
--
-- The block markers plus <cite>, which is an inline element -- a body paragraph citing a
-- work is not itself a quote block, so it belongs here but not in the per-line set. The
-- two lists used to be written out separately and had drifted apart in the other
-- direction: the page check accepted epigraph and citation, the per-line check did not,
-- so such a block armed the expensive probe for the whole page and was then not skipped.
local QUOTE_MARKERS = { "<cite" }
for _, marker in ipairs(QUOTE_BLOCK_MARKERS) do
    table.insert(QUOTE_MARKERS, marker)
end

local function isQuoteBlockHTML(html_lower)
    for _, marker in ipairs(QUOTE_BLOCK_MARKERS) do
        if html_lower:find(marker) then return true end
    end
    return false
end

-- Does the visible page contain any quote markup at all?
--
-- One range read per page turn replaces one xpointer probe per full-width line. Full-width
-- blockquotes have no geometric tell, so the only alternative was probing every body line
-- on every page — 20 engine calls on a 20-line page, where an ordinary page needs none.
-- Reading the page's HTML once answers the question for the whole page instead.
--
-- Returns true/false, or nil when the engine cannot answer, which means "fall back to
-- probing per line" so older KOReader builds keep the old accuracy.
function BookContext:_pageHasQuoteMarkup()
    local cached = self.cache.page_quote_markup
    if cached ~= nil then
        if cached == "unknown" then return nil end
        return cached
    end

    local document = self.ui.document
    local result = "unknown"
    if type(document.getHTMLFromXPointers) == "function" then
        local xp0, xp1 = self:_visibleRange()
        if xp0 and xp1 then
            -- 0x1001 is the flag set ReaderLink uses for plain structural HTML without CSS.
            local html = safeCall(function()
                return document:getHTMLFromXPointers(xp0, xp1, 0x1001)
            end)
            if type(html) == "string" then
                local html_lower = html:lower()
                result = false
                for _, marker in ipairs(QUOTE_MARKERS) do
                    if html_lower:find(marker) then
                        result = true
                        break
                    end
                end
            end
        end
    end

    self.cache.page_quote_markup = result
    if result == "unknown" then return nil end
    return result
end

-- Dialogue class markers supported by CSSTemplates.layout_tweaks.dialogue_style.
function BookContext.hasDialogueClassInHTML(html)
    if type(html) ~= "string" or html == "" then return false end
    local lowered = html:lower()
    if lowered:find('class%s*=%s*["\'][^"\']*tf%-dlg') then return true end
    if lowered:find('class%s*=%s*["\'][^"\']*dialogue') then return true end
    if lowered:find('class%s*=%s*["\'][^"\']*dialog') then return true end
    if lowered:find('class%s*=%s*["\'][^"\']*speech') then return true end
    if lowered:find('class%s*=%s*["\'][^"\']*quote%-text') then return true end
    -- Exact token "dlg" inside class="..." (avoid matching unrelated words)
    for class_val in lowered:gmatch('class%s*=%s*["\']([^"\']+)["\']') do
        for token in class_val:gmatch("%S+") do
            if token == "dlg" then return true end
        end
    end
    return false
end

-- Shared per-frame block HTML cache so _bodyLines() does not issue duplicate
-- getHTMLFromXPointer native calls for the same paragraph.
function BookContext:_getBlockHTML(xpointer)
    local cache = self.cache
    if not cache then
        cache = {}
        self.cache = cache
    end
    local store = cache.block_html
    if not store then
        store = {}
        cache.block_html = store
    end
    local key = blockPath(xpointer) or elementPath(xpointer)
    local cached = store[key]
    if cached ~= nil then
        return cached or nil
    end
    local document = self.ui and self.ui.document
    if not (document and type(document.getHTMLFromXPointer) == "function") then
        store[key] = false
        return nil
    end
    local html = safeCall(function()
        return document:getHTMLFromXPointer(xpointer, 0x1001, true)
    end)
    if type(html) == "string" and html ~= "" then
        store[key] = html
        return html
    end
    store[key] = false
    return nil
end

-- Detects whether the currently open book carries dialogue class markup (.tf-dlg,
-- .dialogue, .dialog, .speech, .quote-text, .dlg). Cached on the BookContext instance
-- (book-level, survives page turns) so dual-path coordination costs zero FFI per turn.
function BookContext:hasDialogueClassMarkup(force_refresh)
    if not force_refresh and self.book_has_dialogue_class ~= nil then
        return self.book_has_dialogue_class
    end
    local document = self.ui and self.ui.document
    if not document then
        return false
    end
    -- Fast path: cached copies ending with ".tf_dlg.epub" or EPUBs carrying
    -- META-INF/typefolio.tag (including renamed/exported books) are guaranteed to be tagged.
    local file_path = document.file or (self.ui and self.ui.document and self.ui.document.file)
    if type(file_path) == "string" and file_path ~= "" then
        if file_path:lower():match("%.tf_dlg%.epub$") then
            self.book_has_dialogue_class = true
            return true
        end
        local has_marker = false
        if file_path:lower():match("%.epub$") then
            if type(self.has_tag_marker) == "function" then
                has_marker = self.has_tag_marker(file_path) == true
            else
                has_marker = EpubDialogueTagger.hasTagMarker(file_path) == true
            end
        end
        if has_marker then
            self.book_has_dialogue_class = true
            return true
        end
    end
    local found = false
    -- Check visible page HTML first if supported.
    if type(document.getHTMLFromXPointers) == "function" then
        local xp0, xp1 = self:_visibleRange()
        if xp0 and xp1 then
            local html = safeCall(function()
                return document:getHTMLFromXPointers(xp0, xp1, 0x1001)
            end)
            if BookContext.hasDialogueClassInHTML(html) then
                found = true
            end
        end
    end
    -- Also sample up to 3 TOC points (useful when reader is on cover/title page).
    if not found and type(document.getHTMLFromXPointer) == "function" then
        local toc_list = self.ui and self.ui.toc and self.ui.toc.toc
        if type(toc_list) == "table" and #toc_list > 0 then
            local count = #toc_list
            local sample_indices = { 1, math.max(1, math.floor(count * 0.35)), math.max(1, math.floor(count * 0.65)) }
            local tried = {}
            for _, idx in ipairs(sample_indices) do
                if not tried[idx] and toc_list[idx] then
                    tried[idx] = true
                    local xp = toc_list[idx].xpointer or toc_list[idx].pos0
                    if type(xp) == "string" and xp ~= "" then
                        local html = safeCall(function()
                            return document:getHTMLFromXPointer(xp, 0x1001, true)
                        end)
                        if BookContext.hasDialogueClassInHTML(html) then
                            found = true
                            break
                        end
                    end
                end
            end
        end
    end
    self.book_has_dialogue_class = found
    return found
end

function BookContext:_bodyLines(skip_headings, skip_blockquotes)
    if skip_headings == nil then skip_headings = true end
    if skip_blockquotes == nil then skip_blockquotes = true end
    local cache_key = "body_lines_" .. tostring(skip_headings) .. "_" .. tostring(skip_blockquotes)
    if self.cache[cache_key] then
        return self.cache[cache_key]
    end

    local document = self.ui.document
    local page = self:_page()
    local lines = self:_rawLines()
    if #lines == 0 then
        return {}
    end

    if not skip_headings and not skip_blockquotes then
        self.cache[cache_key] = lines
        return lines
    end

    local is_vertical = self.vertical_enabled or isVerticalBoxes(lines)
    local page_left, page_right = page.viewport.w, 0
    local page_top, page_bottom = page.viewport.h, 0
    for _, box in ipairs(lines) do
        page_left = math.min(page_left, box.x)
        page_right = math.max(page_right, box.x + box.w)
        page_top = math.min(page_top, box.y)
        page_bottom = math.max(page_bottom, box.y + box.h)
    end
    local max_line_w = page_right - page_left
    local max_col_h = page_bottom - page_top

    local modal = is_vertical and modalWidth(lines) or modalHeight(lines)
    local body = {}
    local xp_cache = {}

    -- Asked once per page, before the loop, and only when full-width quotes are actually
    -- being skipped. Three-valued on purpose, so it cannot go through `and`/`or`: that
    -- idiom collapses nil to false and would turn "the engine cannot tell us" into
    -- "this page has no quotes", silently dropping detection on builds without the
    -- range API instead of falling back to probing each line.
    local page_quotes = nil
    if skip_blockquotes then
        page_quotes = self:_pageHasQuoteMarkup()
    end
    local probe_full_width = skip_blockquotes and page_quotes ~= false

    for _, box in ipairs(lines) do
        local is_heading_or_center = box.is_heading == true
        local is_blockquote = box.is_blockquote == true

        -- Geometric Fast-Path:
        -- Normal body lines span almost the full page width (or height in vertical mode)
        -- and match modal line thickness.
        local needs_dom_check = false
        local geometry_suspect = false
        if box.is_heading == nil and box.is_blockquote == nil then
            if is_vertical then
            local width_matches = not modal or math.abs(box.w - modal) <= modal * 0.15
            local top_gap = box.y - page_top
            local bottom_gap = page_bottom - (box.y + box.h)
            if max_col_h > 50 and top_gap > 15 and bottom_gap > 15 and box.h < max_col_h * 0.88 then
                local diff = math.abs(top_gap - bottom_gap)
                if diff <= math.max(25, max_col_h * 0.1) then
                    is_heading_or_center = true
                end
            end
            if modal and math.abs(box.w - modal) > modal * 0.2 then
                is_heading_or_center = true
            end
            if not is_heading_or_center then
                if skip_blockquotes and (top_gap > 15 or box.h < max_col_h * 0.90) then
                    needs_dom_check, geometry_suspect = true, true
                elseif skip_headings and (box.h < max_col_h * 0.90 or not width_matches) then
                    needs_dom_check, geometry_suspect = true, true
                elseif probe_full_width then
                    needs_dom_check = true
                    geometry_suspect = page_quotes == true
                end
            end
        else
            local height_matches = not modal or math.abs(box.h - modal) <= modal * 0.15
            local left_gap = box.x - page_left
            local right_gap = page_right - (box.x + box.w)

            if max_line_w > 50 and left_gap > 15 and right_gap > 15 and box.w < max_line_w * 0.88 then
                local diff = math.abs(left_gap - right_gap)
                if diff <= math.max(25, max_line_w * 0.1) then
                    is_heading_or_center = true
                end
            end

            if modal and math.abs(box.h - modal) > modal * 0.2 then
                if not is_heading_or_center then
                    is_heading_or_center = true
                end
            end

            -- Only do expensive DOM / HTML inspection if geometric heuristics flag this
            -- line as a candidate (indented or non-standard width) and it's not already resolved.
            -- geometry_suspect distinguishes those lines from the cheap opportunistic probe
            -- below, which is allowed the xpointer lookup but not the costlier follow-ups.
            if not is_heading_or_center then
                if skip_blockquotes and (left_gap > 15 or box.w < max_line_w * 0.90) then
                    needs_dom_check, geometry_suspect = true, true
                elseif skip_headings and (box.w < max_line_w * 0.90 or not height_matches) then
                    needs_dom_check, geometry_suspect = true, true
                elseif probe_full_width then
                    -- A <blockquote> that the book's CSS renders at (or near) full width has
                    -- neither an indent nor a width tell, so geometry can never flag it and it
                    -- used to get underlined as body text. Only reached when the page-level
                    -- read said this page contains quote markup (or could not tell), so an
                    -- ordinary page pays nothing here.
                    needs_dom_check = true
                    -- The page markup check found a quote but the element path may not name it
                    -- (`<div class="quote">` is invisible in an xpointer), so let these lines
                    -- take the HTML pass too. Confined to pages that really have a quote, and
                    -- the element-path cache keeps it to one read per paragraph.
                    geometry_suspect = page_quotes == true
                end
            end
        end
        end -- end if box.is_heading == nil and box.is_blockquote == nil

        if needs_dom_check then
            local _, xp = self:textForBox(box)
            if type(xp) ~= "string" and geometry_suspect then
                -- Second lookup only for geometry-flagged lines: the opportunistic
                -- full-width probe is not worth an extra native call per line.
                local probe_x = is_vertical and (box.x + math.floor(box.w / 2)) or (box.x + 2)
                local probe_y = is_vertical and (box.y + 2) or (box.y + math.floor(box.h / 2))
                local nearest = safeCall(function()
                    return document:getNearestWordFromPosition({
                        x = probe_x,
                        y = probe_y,
                    })
                end)
                xp = type(nearest) == "table" and nearest.pos0
            end
            if type(xp) == "string" then
                local key = elementPath(xp)
                local cached = xp_cache[key]
                -- A full-width probe records its entry without reading HTML, so a
                -- geometry-flagged line landing on that entry still gets the HTML pass.
                if cached and (cached.html_checked or not geometry_suspect) then
                    if cached.is_heading_or_center then is_heading_or_center = true end
                    if cached.is_blockquote then is_blockquote = true end
                else
                    local xp_lower = xp:lower()
                    local xp_is_heading = xp_lower:find("/h%d") or xp_lower:find("title") or xp_lower:find("heading")
                                       or xp_lower:find("center") or xp_lower:find("align=center") or xp_lower:find("align=\"center\"")
                    local xp_is_quote = xp_lower:find("blockquote") or xp_lower:find("quote")

                    if xp_is_heading then is_heading_or_center = true end
                    if xp_is_quote then is_blockquote = true end

                    -- The HTML read is the expensive half, so it stays behind the geometry
                    -- gate, and is skipped once the line is already known to be skippable.
                    local resolved = is_heading_or_center or (is_blockquote and skip_blockquotes)
                    local html_checked = false
                    if geometry_suspect and not resolved
                            and type(document.getHTMLFromXPointer) == "function" then
                        html_checked = true
                        local html = self:_getBlockHTML(xp)
                        if type(html) == "string" and html ~= "" then
                            local html_lower = html:lower()
                            if html_lower:find("<h%d") or html_lower:find("class=\"[^\"]*title[^\"]*\"")
                               or html_lower:find("class=\"[^\"]*center[^\"]*\"")
                               or html_lower:find("align=\"center\"") or html_lower:find("align=center")
                               or html_lower:find("text%-align%s*:%s*center") then
                                is_heading_or_center = true
                                xp_is_heading = true
                            end
                            if isQuoteBlockHTML(html_lower) then
                                is_blockquote = true
                                xp_is_quote = true
                            end
                        end
                    end
                    xp_cache[key] = {
                        is_heading_or_center = xp_is_heading and true or false,
                        is_blockquote = xp_is_quote and true or false,
                        html_checked = html_checked,
                    }
                end
            end
        end

        local skippable = (skip_headings and is_heading_or_center)
                       or (skip_blockquotes and is_blockquote)

        if not skippable then
            table.insert(body, box)
        end
    end
    self.cache[cache_key] = body
    return body
end

BookContext.blockPath = blockPath

function BookContext:snapshot(request)
    request = request or {}
    local snapshot = { page = self:_page() }
    if request.chapter then snapshot.chapter = self:_chapter() end
    if request.line_mode == "body" then
        snapshot.lines = self:_bodyLines(request.skip_headings, request.skip_blockquotes)
    elseif request.line_mode == "all" then
        snapshot.lines = self:_rawLines()
    end
    return snapshot
end

return BookContext
