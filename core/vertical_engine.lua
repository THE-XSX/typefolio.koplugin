-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

-- core/vertical_engine.lua
-- Per-document upright vertical typesetting runtime engine (zero 90-degree rotation):
-- Renders text completely upright in right-to-left vertical columns onto
-- KOReader's page buffer inside drawCurrentView using RenderText + Font,
-- with Unicode CJK vertical punctuation mapping, separate body & dialogue
-- colors/fonts, touch/word-lookup/drag-selection/highlight coordinate
-- mapping, and vertical ruled-line box generation.

local item_path = debug.getinfo(1, "S").source:sub(2)
local PLUGIN_ROOT = item_path:match("(.*[/\\]typefolio%.koplugin[/\\])")
    or item_path:match("^(.*)core[/\\]") or item_path:match("(.*[/\\])")
    or "plugins/typefolio.koplugin/"
local ModuleLoader = dofile(PLUGIN_ROOT .. "core/module_loader.lua")
local Config = ModuleLoader.load(PLUGIN_ROOT, "core/config.lua")
local TextNodes = ModuleLoader.load(PLUGIN_ROOT, "core/text_nodes.lua")

local VerticalEngine = {}
VerticalEngine.__index = VerticalEngine

-- Unicode CJK Compatibility Vertical Forms (U+FE10-U+FE4F) for upright vertical layout.
VerticalEngine.VERTICAL_PUNCT = {
    ["「"] = "﹁", ["」"] = "﹂",
    ["『"] = "﹃", ["』"] = "﹄",
    ["“"]  = "﹁", ["”"]  = "﹂",
    ["‘"]  = "﹃", ["’"]  = "﹄",
    ["（"] = "︵", ["）"] = "︶",
    ["("]  = "︵", [")"]  = "︶",
    ["《"] = "︽", ["》"] = "︾",
    ["〈"] = "︿", ["〉"] = "﹀",
    ["【"] = "︻", ["】"] = "︼",
    ["〔"] = "︹", ["〕"] = "︺",
    ["［"] = "﹇", ["］"] = "﹈",
    ["["]  = "﹇", ["]"]  = "﹈",
    ["｛"] = "︷", ["｝"] = "︸",
    ["{"]  = "︷", ["}"]  = "︸",
    ["—"]  = "︱", ["―"]  = "︱",
    ["─"]  = "︱", ["━"]  = "︱",
    ["…"]  = "︙",
    ["～"] = "︴", ["~"]  = "︴",
    ["·"]  = "·",
}

local CORNER_PUNCT = {
    ["，"] = true, ["。"] = true, ["、"] = true, ["；"] = true, ["："] = true,
    [","]  = true, ["."]  = true, [";"]  = true, [":"]  = true,
}

local DIALOGUE_TINT_ALPHA = {
    light = 0.08,
    medium = 0.16,
    strong = 0.25,
}

local function safeRequire(name, override)
    if override ~= nil then return override end
    local ok, mod = pcall(require, name)
    if ok then return mod end
    return nil
end

-- Splits a UTF-8 string into { { char = s, byte_start = b0, byte_end = b1 }, ... }.
function VerticalEngine.utf8Chars(text)
    local out = {}
    if type(text) ~= "string" or text == "" then return out end
    local len = #text
    local i = 1
    while i <= len do
        local b = text:byte(i)
        local step = 1
        if b >= 0xF0 then
            step = 4
        elseif b >= 0xE0 then
            step = 3
        elseif b >= 0xC0 then
            step = 2
        end
        local j = math.min(len, i + step - 1)
        table.insert(out, {
            char = text:sub(i, j),
            byte_start = i,
            byte_end = j,
        })
        i = j + 1
    end
    return out
end

function VerticalEngine.toVerticalChar(ch)
    if type(ch) ~= "string" then return "", false end
    local mapped = VerticalEngine.VERTICAL_PUNCT[ch] or ch
    return mapped, CORNER_PUNCT[ch] == true
end

function VerticalEngine.isVerticalBoxList(boxes)
    if type(boxes) ~= "table" or #boxes == 0 then return false end
    local vertical, horizontal = 0, 0
    for _, box in ipairs(boxes) do
        if type(box) == "table" and type(box.w) == "number" and type(box.h) == "number" then
            if box.h > box.w then
                vertical = vertical + 1
            elseif box.w > box.h then
                horizontal = horizontal + 1
            end
        end
    end
    return vertical > horizontal
end

-- Pure vertical column layout engine.
-- Places blocks right-to-left, characters top-to-bottom within `area = { x, y, w, h }`.
-- Automatically scales down slightly if needed so all visible page characters fit cleanly.
function VerticalEngine.layoutParagraphs(blocks, area, opts)
    opts = opts or {}
    local scale_by = opts.scale_by or 1
    local raw_font_pt = math.max(10, tonumber(opts.font_size) or 20)
    local line_spacing_pct = tonumber(opts.line_spacing) or 140
    local spacing_factor = math.max(1.22, math.min(2.20, line_spacing_pct / 100))
    local para_gap_em = tonumber(opts.paragraph_gap_em) or 0

    local function buildPass(font_scale, tighten)
        local pt = math.max(10, math.floor(raw_font_pt * font_scale + 0.5))
        local char_px = math.max(10, math.floor(pt * scale_by))
        local col_w = math.max(10, math.floor(char_px * 1.05))
        local char_step = math.max(10, math.floor(char_px * 1.12))
        local eff_factor = tighten and math.max(1.06, spacing_factor * tighten) or spacing_factor
        local col_step = math.max(col_w + 2, math.floor(char_px * eff_factor))
        local para_gap = para_gap_em > 0 and math.floor(char_px * para_gap_em * 0.55) or 0

        local start_x = area.x + area.w - col_w
        local cur_x = start_x
        local cur_y = area.y
        local bottom_y = area.y + area.h
        local chars = {}
        local columns = {}
        local col_idx = 0
        local active_col = nil

        local function beginColumn(block, col_x, start_y)
            col_idx = col_idx + 1
            local col = {
                x = col_x,
                y = start_y,
                w = col_w,
                h = char_step,
                col_idx = col_idx,
                is_heading = block.is_heading == true,
                is_blockquote = block.is_blockquote == true,
            }
            table.insert(columns, col)
            active_col = col
            return col
        end

        for b_idx, block in ipairs(blocks or {}) do
            local b_chars = block.chars or {}
            if #b_chars > 0 then
                local indent = 0
                if block.indent and not block.is_heading and not block.is_blockquote then
                    local first_ch = b_chars[1].char
                    if first_ch ~= "　" and first_ch ~= " " then
                        indent = 2
                    end
                end
                local top_y = area.y + (block.is_blockquote and math.floor(char_step * 1.0) or 0)
                cur_y = top_y + indent * char_step
                if cur_y + char_step > bottom_y then
                    cur_y = top_y
                end
                active_col = nil

                for _, entry in ipairs(b_chars) do
                    local ch = entry.char
                    if ch == "\n" then
                        if active_col then
                            cur_x = cur_x - col_step
                            cur_y = top_y
                            active_col = nil
                        end
                    elseif ch == "\r" then
                        -- skip
                    else
                        if cur_y + char_step > bottom_y then
                            cur_x = cur_x - col_step
                            cur_y = top_y
                            active_col = nil
                        end
                        if not active_col then
                            beginColumn(block, cur_x, cur_y)
                        else
                            active_col.h = math.max(active_col.h, (cur_y + char_step) - active_col.y)
                        end
                        local display_ch, is_corner = VerticalEngine.toVerticalChar(ch)
                        table.insert(chars, {
                            char = ch,
                            display_char = display_ch,
                            is_corner = is_corner,
                            x = cur_x,
                            y = cur_y,
                            w = col_w,
                            h = char_step,
                            col_idx = col_idx,
                            xp = entry.xp,
                            xp_next = entry.xp_next,
                            is_dialogue = entry.is_dialogue == true,
                            is_bold = entry.is_bold == true or block.is_bold == true,
                            is_heading = block.is_heading == true,
                            is_blockquote = block.is_blockquote == true,
                        })
                        cur_y = cur_y + char_step
                    end
                end

                if b_idx < #blocks then
                    cur_x = cur_x - col_step - para_gap
                end
            end
        end

        local min_x = (#columns > 0) and columns[#columns].x or start_x
        local fits = min_x >= area.x
        return {
            chars = chars,
            columns = columns,
            font_pt = pt,
            char_px = char_px,
            col_w = col_w,
            char_step = char_step,
            col_step = col_step,
            fits = fits,
        }
    end

    local result = buildPass(1.0, nil)
    if result.fits then return result end

    for _, step_scale in ipairs({ 0.92, 0.85, 0.78, 0.72, 0.66 }) do
        local attempt = buildPass(step_scale, nil)
        result = attempt
        if attempt.fits then return attempt end
    end
    for _, tighten in ipairs({ 0.90, 0.82 }) do
        local attempt = buildPass(0.66, tighten)
        result = attempt
        if attempt.fits then return attempt end
    end
    return result
end

-- Hit-tests the nearest character in `chars` for screen coordinate (x, y).
function VerticalEngine.hitTestChar(chars, x, y, max_dist)
    if type(chars) ~= "table" or #chars == 0 or type(x) ~= "number" or type(y) ~= "number" then
        return nil
    end
    -- Exact bounding-box hit first
    for i, ch in ipairs(chars) do
        if x >= ch.x and x <= ch.x + ch.w and y >= ch.y and y <= ch.y + ch.h then
            return i
        end
    end
    -- Nearest character center fallback
    local limit_sq = (max_dist or 40) ^ 2
    local best_i, best_d2 = nil, limit_sq
    for i, ch in ipairs(chars) do
        local cx = ch.x + ch.w / 2
        local cy = ch.y + ch.h / 2
        local d2 = (x - cx) ^ 2 + (y - cy) ^ 2
        if d2 <= best_d2 then
            best_d2 = d2
            best_i = i
        end
    end
    return best_i
end

-- Merges contiguous character rects for indices [i0..i1] into one rect per vertical column.
function VerticalEngine.mergeCharBoxes(chars, i0, i1)
    if type(chars) ~= "table" or #chars == 0 then return {} end
    i0 = math.max(1, i0 or 1)
    i1 = math.min(#chars, i1 or #chars)
    if i0 > i1 then return {} end
    local boxes = {}
    local cur = nil
    for i = i0, i1 do
        local ch = chars[i]
        if not cur or cur.col_idx ~= ch.col_idx then
            cur = {
                x = ch.x,
                y = ch.y,
                w = ch.w,
                h = ch.h,
                col_idx = ch.col_idx,
            }
            table.insert(boxes, cur)
        else
            local top = math.min(cur.y, ch.y)
            local bottom = math.max(cur.y + cur.h, ch.y + ch.h)
            cur.y = top
            cur.h = bottom - top
            cur.w = math.max(cur.w, ch.w)
        end
    end
    return boxes
end

function VerticalEngine.new(opts)
    opts = opts or {}
    local Device = opts.Device or safeRequire("device")
    local Screen = opts.Screen or (Device and Device.screen)
    local Blitbuffer = opts.Blitbuffer or safeRequire("ffi/blitbuffer")
    local Size = opts.Size or safeRequire("ui/size")
    local Font = opts.Font or safeRequire("ui/font")
    local RenderText = opts.RenderText or safeRequire("ui/rendertext")
    local cre = opts.cre or safeRequire("libs/libkoreader-cre")
    local logger = opts.logger or safeRequire("logger")
    return setmetatable({
        ui = assert(opts.ui),
        Screen = Screen,
        Blitbuffer = Blitbuffer,
        Size = Size,
        Font = Font,
        RenderText = RenderText,
        cre = cre,
        logger = logger,
        enabled = false,
        highlight_support = true,
        underline_side = "left",
        config = nil,
        _doc_hooks = nil,
        _hooked_doc = nil,
        _view_hooks = nil,
        _hooked_view = nil,
        _page_cache = nil,
        _font_cache = {},
    }, VerticalEngine)
end

function VerticalEngine:isVerticalActive()
    return self.enabled == true
end

function VerticalEngine:invalidate()
    self._page_cache = nil
end

function VerticalEngine:_logWarn(...)
    if self.logger and type(self.logger.warn) == "function" then
        pcall(self.logger.warn, "[TYPEFOLIO-VERT]", ...)
    end
end

function VerticalEngine:_wrapDocMethod(doc, name, wrapper)
    if type(doc[name]) ~= "function" then return end
    local had_own = rawget(doc, name) ~= nil
    local orig = doc[name]
    self._doc_hooks[name] = { orig = orig, had_own = had_own }
    doc[name] = function(target_doc, ...)
        return wrapper(target_doc, orig, ...)
    end
end

function VerticalEngine:_resolveFontFace(face_name, raw_pt, bold)
    local Font = self.Font
    if not Font then return nil end
    local key = tostring(face_name or "")
    local info = self._font_cache[key]
    if info == nil then
        info = false
        if key ~= "" and self.cre and type(self.cre.getFontFaceFilenameAndFaceIndex) == "function" then
            local ok, file, idx = pcall(self.cre.getFontFaceFilenameAndFaceIndex, key, false, false)
            if ok and type(file) == "string" and file ~= "" then
                info = { file = file, idx = idx or 0 }
            end
        end
        self._font_cache[key] = info
    end
    local face
    if type(info) == "table" then
        local ok, f = pcall(function() return Font:getFace(info.file, raw_pt, info.idx) end)
        if ok and type(f) == "table" then face = f end
    end
    if not face then
        local ok, f = pcall(function() return Font:getFace("cfont", raw_pt) end)
        if ok and type(f) == "table" then face = f end
    end
    return face
end

function VerticalEngine:_resolveColor(hex_str, fallback)
    local Blitbuffer = self.Blitbuffer
    if not Blitbuffer then return fallback end
    if type(hex_str) == "string" and hex_str ~= ""
            and type(Blitbuffer.colorFromString) == "function" then
        local ok, c = pcall(Blitbuffer.colorFromString, hex_str)
        if ok and c ~= nil then return c end
    end
    return fallback or Blitbuffer.COLOR_BLACK
end

function VerticalEngine:_visibleRange(doc)
    local ok0, xp0 = pcall(function() return doc:getXPointer() end)
    if not ok0 or not xp0 then return nil, nil end
    local _, current = pcall(function() return doc:getCurrentPage() end)
    local _, last = pcall(function() return doc:getPageCount() end)
    local _, count = pcall(function()
        if type(doc.getVisiblePageNumberCount) == "function" then
            return doc:getVisiblePageNumberCount()
        end
        if type(doc.getVisiblePageCount) == "function" then
            return doc:getVisiblePageCount()
        end
        return 1
    end)
    if type(current) == "number" and type(last) == "number" then
        local next_page = current + math.max(tonumber(count) or 1, 1)
        if next_page <= last then
            local ok1, xp1 = pcall(function() return doc:getPageXPointer(next_page) end)
            if ok1 and xp1 then return xp0, xp1 end
        end
    end
    return xp0, nil
end

local function isHeadingHTML(html_lower)
    return html_lower:find("<h%d") ~= nil
        or html_lower:find('class="[^"]*title[^"]*"') ~= nil
        or html_lower:find('class="[^"]*center[^"]*"') ~= nil
        or html_lower:find('align="center"') ~= nil
        or html_lower:find("align=center") ~= nil
        or html_lower:find("text%-align%s*:%s*center") ~= nil
end

local function isBlockquoteHTML(html_lower)
    return html_lower:find("<blockquote", 1, true) ~= nil
        or html_lower:find('class="[^"]*quote[^"]*"') ~= nil
        or html_lower:find('class="[^"]*epigraph[^"]*"') ~= nil
        or html_lower:find('class="[^"]*citation[^"]*"') ~= nil
end

local function markDialogueSpansInBlock(block_chars, block_text, html, dlg_enabled)
    -- 1. Prefer explicit dialogue class spans (<span class="tf-dlg">, .dialogue, etc.)
    local has_dlg_class = false
    if type(html) == "string" and html ~= "" then
        local lowered = html:lower()
        local pos = 1
        local search_from = 1
        while pos <= #lowered do
            local open_s, open_e = lowered:find("<span[^>]*>", pos)
            if not open_s then break end
            local tag_str = lowered:sub(open_s, open_e)
            local is_dlg_tag = tag_str:find("tf%-dlg", 1) ~= nil
                or tag_str:find("dialogue", 1, true) ~= nil
                or tag_str:find("dialog", 1, true) ~= nil
                or tag_str:find("speech", 1, true) ~= nil
                or tag_str:find("quote%-text", 1) ~= nil
                or tag_str:find('["\'%s]dlg["\'%s]', 1) ~= nil
            if is_dlg_tag then
                local close_s, close_e = lowered:find("</%s*span%s*>", open_e + 1)
                if close_s then
                    local inner = TextNodes.normalize(html:sub(open_e + 1, close_s - 1))
                    if inner ~= "" then
                        local f, l = block_text:find(inner, search_from, true)
                        if not f and search_from > 1 then
                            f, l = block_text:find(inner, 1, true)
                        end
                        if f and l then
                            has_dlg_class = true
                            search_from = l + 1
                            for _, ch in ipairs(block_chars) do
                                if ch.byte_start >= f and ch.byte_end <= l then
                                    ch.is_dialogue = true
                                end
                            end
                        end
                    end
                    pos = close_e + 1
                else
                    pos = open_e + 1
                end
            else
                pos = open_e + 1
            end
        end
    end
local QUOTE_PATTERNS = { "(“.-”)", "(「.-」)", "(『.-』)", '(".-")' }

local function quoteRanges(text)
    if type(text) ~= "string" or text == "" then return {} end
    if not (text:find("“", 1, true) or text:find("「", 1, true)
            or text:find("『", 1, true) or text:find('"', 1, true)) then
        return {}
    end
    local found = {}
    for _, pat in ipairs(QUOTE_PATTERNS) do
        local init = 1
        while init <= #text do
            local first, last, inner = text:find(pat, init)
            if not first then break end
            if inner and inner ~= "" then
                table.insert(found, { first = first, last = last })
            end
            init = last + 1
        end
    end
    table.sort(found, function(a, b) return a.first < b.first end)
    local merged = {}
    for _, range in ipairs(found) do
        local prev = merged[#merged]
        if prev and range.first <= prev.last then
            if range.last > prev.last then prev.last = range.last end
        else
            table.insert(merged, { first = range.first, last = range.last })
        end
    end
    return merged
end

    -- 2. Fallback: when dialogue styling is enabled on an untagged book, highlight quoted runs
    if not has_dlg_class and dlg_enabled then
        local ranges = quoteRanges(block_text)
        for _, r in ipairs(ranges) do
            for _, ch in ipairs(block_chars) do
                if ch.byte_start >= r.first and ch.byte_end <= r.last then
                    ch.is_dialogue = true
                end
            end
        end
    end
end

function VerticalEngine:_extractPageBlocks(doc, orig_get_boxes, orig_get_text)
    local xp0, xp1 = self:_visibleRange(doc)
    if not xp0 then return nil end

    local raw_boxes
    if xp1 then
        local ok_cmp, cmp = pcall(function() return doc:compareXPointers(xp0, xp1) end)
        if ok_cmp and cmp == 1 then
            local ok_b, boxes = pcall(orig_get_boxes, doc, xp0, xp1, true)
            if ok_b and type(boxes) == "table" and #boxes > 0 then
                raw_boxes = boxes
            end
        end
    end
    if (type(raw_boxes) ~= "table" or #raw_boxes == 0) and orig_get_text then
        local screen_w, screen_h = 0, 0
        if self.Screen and type(self.Screen.getSize) == "function" then
            local dim = self.Screen:getSize()
            if type(dim) == "table" then
                screen_w, screen_h = dim.w or 0, dim.h or 0
            end
        end
        if screen_w > 0 and screen_h > 0 then
            local ok_t, res = pcall(orig_get_text, doc, { x = 0, y = 0 }, { x = screen_w, y = screen_h }, true)
            if ok_t and type(res) == "table" and type(res.sboxes) == "table" then
                raw_boxes = res.sboxes
            end
        end
    end
    if type(raw_boxes) ~= "table" or #raw_boxes == 0 then
        return nil
    end

    table.sort(raw_boxes, function(a, b)
        local ay = a.y or a.y0 or 0
        local by = b.y or b.y0 or 0
        local ax = a.x or a.x0 or 0
        local bx = b.x or b.x0 or 0
        return ay == by and ax < bx or ay < by
    end)

    local raw_doc = doc._document
    local dlg_enabled = self.config and self.config.tweaks and self.config.tweaks.dialogue_style == true
    local blocks = {}
    local cur_block = nil
    local cur_key = nil
    local html_cache = {}

    for _, box in ipairs(raw_boxes) do
        local bx = box.x or box.x0
        local by = box.y or box.y0
        local bw = box.w or (box.x1 and bx and (box.x1 - bx))
        local bh = box.h or (box.y1 and by and (box.y1 - by))
        if type(bx) == "number" and type(by) == "number"
                and type(bw) == "number" and type(bh) == "number"
                and bw > 0 and bh > 0 then
            local x0 = bx + 1
            local y0 = by + math.max(1, math.floor(bh * 0.25))
            local x1 = bx + math.max(2, bw - 1)
            local y1 = by + math.max(2, math.floor(bh * 0.75))
            local res
            if raw_doc and type(raw_doc.getTextFromPositions) == "function" then
                local ok_line, lres = pcall(function()
                    return raw_doc:getTextFromPositions(x0, y0, x1, y1, false, false)
                end)
                if ok_line and type(lres) == "table" then res = lres end
            end
            if type(res) ~= "table" and orig_get_text then
                local ok_line2, lres2 = pcall(orig_get_text, doc,
                    { x = x0, y = y0 }, { x = x1, y = y1 }, true)
                if ok_line2 and type(lres2) == "table" then res = lres2 end
            end
            if type(res) == "table" and type(res.text) == "string" then
                local line_text = res.text
                    :gsub("\194\173", "")
                    :gsub("\239\187\191", "")
                    :gsub("%s+$", "")
                if line_text ~= "" then
                    local pos0 = type(res.pos0) == "string" and res.pos0 or nil
                    local bpath = pos0 and (TextNodes.blockPath(pos0) or pos0:match("^(.*)%.%d+$")) or "__unknown"
                    if not cur_block or bpath ~= cur_key then
                        local html
                        if pos0 and type(doc.getHTMLFromXPointer) == "function" then
                            if html_cache[bpath] == nil then
                                local ok_h, h = pcall(function()
                                    return doc:getHTMLFromXPointer(pos0, 0x1001, true)
                                end)
                                html_cache[bpath] = (ok_h and type(h) == "string") and h or false
                            end
                            html = html_cache[bpath] or nil
                        end
                        local is_heading, is_blockquote, is_bold = false, false, false
                        if type(html) == "string" and html ~= "" then
                            local hl = html:lower()
                            is_heading = isHeadingHTML(hl)
                            is_blockquote = isBlockquoteHTML(hl)
                            is_bold = is_heading or hl:find("<b[%s>]") ~= nil or hl:find("<strong[%s>]") ~= nil
                        elseif pos0 then
                            local pl = pos0:lower()
                            is_heading = pl:find("/h%d") ~= nil or pl:find("title") ~= nil
                            is_blockquote = pl:find("blockquote") ~= nil
                        end
                        local offset_num = pos0 and tonumber(pos0:match("%.([0-9]+)$"))
                        local indent = (offset_num == 0)
                        cur_key = bpath
                        cur_block = {
                            text_parts = {},
                            chars = {},
                            html = html,
                            is_heading = is_heading,
                            is_blockquote = is_blockquote,
                            is_bold = is_bold,
                            indent = indent,
                        }
                        table.insert(blocks, cur_block)
                    end

                    local base_path, start_off = nil, nil
                    if pos0 then
                        local bp, off = pos0:match("^(.*)%.(%d+)$")
                        if bp and off then
                            base_path = bp
                            start_off = tonumber(off)
                        end
                    end

                    local line_chars = VerticalEngine.utf8Chars(line_text)
                    local prefix_len = #table.concat(cur_block.text_parts, "")
                    table.insert(cur_block.text_parts, line_text)
                    for idx, item in ipairs(line_chars) do
                        local char_xp, char_xp_next
                        if base_path and start_off then
                            char_xp = base_path .. "." .. tostring(start_off + idx - 1)
                            char_xp_next = base_path .. "." .. tostring(start_off + idx)
                        else
                            char_xp = pos0
                            char_xp_next = pos0
                        end
                        table.insert(cur_block.chars, {
                            char = item.char,
                            byte_start = prefix_len + item.byte_start,
                            byte_end = prefix_len + item.byte_end,
                            xp = char_xp,
                            xp_next = char_xp_next,
                        })
                    end
                end
            end
        end
    end

    if #blocks == 0 then return nil end

    for _, block in ipairs(blocks) do
        local full_text = table.concat(block.text_parts, "")
        block.text = full_text
        markDialogueSpansInBlock(block.chars, full_text, block.html, dlg_enabled)
    end

    return blocks, xp0, xp1
end

function VerticalEngine:_ensurePageLayout(doc, rect)
    local hooks = self._doc_hooks
    local orig_get_boxes = hooks and hooks.getScreenBoxesFromPositions and hooks.getScreenBoxesFromPositions.orig
    local orig_get_text = hooks and hooks.getTextFromPositions and hooks.getTextFromPositions.orig
    if not orig_get_boxes then return nil end

    local Screen = self.Screen
    local screen_w = rect and rect.w or (Screen and Screen:getWidth()) or 0
    local screen_h = rect and rect.h or (Screen and Screen:getHeight()) or 0
    if screen_w <= 0 or screen_h <= 0 then return nil end

    local _, page = pcall(function() return doc:getCurrentPage() end)
    local xp0 = select(1, self:_visibleRange(doc))
    local cfg = self.config or {}
    local configurable = doc.configurable or {}
    local font_face = (self.ui.doc_settings and self.ui.doc_settings:readSetting("font_face"))
        or (self.ui.font and self.ui.font.font_face) or ""
    local cache_key = table.concat({
        tostring(page or ""),
        tostring(xp0 or ""),
        tostring(screen_w) .. "x" .. tostring(screen_h),
        tostring(configurable.font_size or ""),
        tostring(configurable.line_spacing or ""),
        tostring(font_face),
        tostring(cfg.tweaks and cfg.tweaks.body_color),
        tostring(cfg.tweak_params and cfg.tweak_params.body_color and cfg.tweak_params.body_color.font_color),
        tostring(cfg.tweaks and cfg.tweaks.dialogue_style),
        tostring(cfg.tweak_params and cfg.tweak_params.dialogue_style and cfg.tweak_params.dialogue_style.font_color),
        tostring(cfg.tweak_params and cfg.tweak_params.dialogue_style and cfg.tweak_params.dialogue_style.font_family),
        tostring(cfg.tweaks and cfg.tweaks.paragraph_spacing),
        tostring(cfg.tweak_params and cfg.tweak_params.paragraph_spacing and cfg.tweak_params.paragraph_spacing.gap),
    }, "|")

    if self._page_cache and self._page_cache.key == cache_key then
        return self._page_cache
    end

    local blocks, vis_xp0, vis_xp1 = self:_extractPageBlocks(doc, orig_get_boxes, orig_get_text)
    if not blocks then
        self._page_cache = { key = cache_key, empty = true }
        return self._page_cache
    end

    local scale_by = (Screen and type(Screen.scaleBySize) == "function")
        and (Screen:scaleBySize(100) / 100) or 1
    local h_margins = configurable.h_page_margins
    local left_m = Screen and Screen:scaleBySize(type(h_margins) == "table" and h_margins[1] or 20) or 20
    local right_m = Screen and Screen:scaleBySize(type(h_margins) == "table" and h_margins[2] or 20) or 20
    local top_m = Screen and Screen:scaleBySize(tonumber(configurable.t_page_margin) or 26) or 26
    local bottom_m = Screen and Screen:scaleBySize(tonumber(configurable.b_page_margin) or 26) or 26
    if cfg.custom_header and cfg.custom_header.enabled then
        top_m = math.max(top_m, Screen and Screen:scaleBySize(34) or 34)
    end
    if cfg.custom_footer and cfg.custom_footer.enabled then
        bottom_m = math.max(bottom_m, Screen and Screen:scaleBySize(34) or 34)
    end

    local area = {
        x = left_m,
        y = top_m,
        w = math.max(40, screen_w - left_m - right_m),
        h = math.max(40, screen_h - top_m - bottom_m),
    }

    local para_gap_em = 0
    if cfg.tweaks and cfg.tweaks.paragraph_spacing then
        para_gap_em = tonumber(cfg.tweak_params and cfg.tweak_params.paragraph_spacing
            and cfg.tweak_params.paragraph_spacing.gap) or 0.45
    end

    local layout = VerticalEngine.layoutParagraphs(blocks, area, {
        scale_by = scale_by,
        font_size = tonumber(configurable.font_size) or 20,
        line_spacing = tonumber(configurable.line_spacing) or 140,
        paragraph_gap_em = para_gap_em,
    })

    layout.key = cache_key
    layout.xp0 = vis_xp0
    layout.xp1 = vis_xp1
    layout.area = area
    layout.body_font_face = font_face
    self._page_cache = layout
    return layout
end

function VerticalEngine:_attachDocumentHooks()
    local doc = self.ui and self.ui.document
    if not doc or self._hooked_doc == doc then return end
    self:_detachDocumentHooks()
    self._doc_hooks = {}
    self._hooked_doc = doc

    local engine = self
    local Blitbuffer = self.Blitbuffer
    local RenderText = self.RenderText

    self:_wrapDocMethod(doc, "drawCurrentView", function(d, orig, target, x, y, rect, pos)
        if not engine:isVerticalActive() or not (Blitbuffer and RenderText) then
            return orig(d, target, x, y, rect, pos)
        end
        local layout = engine:_ensurePageLayout(d, rect)
        if not layout or layout.empty or not layout.chars or #layout.chars == 0 then
            orig(d, target, x, y, rect, pos)
            if (d._drawn_images_count or 0) == 0 then
                engine:invalidate()
                layout = engine:_ensurePageLayout(d, rect)
            end
            if not layout or layout.empty or not layout.chars or #layout.chars == 0 then
                return
            end
        end

        local cfg = engine.config or {}
        local body_face = engine:_resolveFontFace(layout.body_font_face, layout.font_pt)
        local heading_face = engine:_resolveFontFace(layout.body_font_face, math.min(36, layout.font_pt + 2))
            or body_face
        if not body_face then
            return orig(d, target, x, y, rect, pos)
        end

        local dlg_on = cfg.tweaks and cfg.tweaks.dialogue_style == true
        local dlg_params = dlg_on and cfg.tweak_params and cfg.tweak_params.dialogue_style or nil
        local dlg_face = body_face
        if dlg_on and dlg_params and type(dlg_params.font_family) == "string" and dlg_params.font_family ~= "" then
            dlg_face = engine:_resolveFontFace(dlg_params.font_family, layout.font_pt) or body_face
        end

        local body_hex = (cfg.tweaks and cfg.tweaks.body_color == true)
            and Config.resolveFontColorHex(cfg.tweak_params and cfg.tweak_params.body_color
                and cfg.tweak_params.body_color.font_color)
            or nil
        local body_include_headings = cfg.tweaks and cfg.tweaks.body_color == true
            and cfg.tweak_params and cfg.tweak_params.body_color
            and cfg.tweak_params.body_color.include_headings == true
        local body_color = engine:_resolveColor(body_hex, Blitbuffer.COLOR_BLACK)
        local heading_color = body_include_headings and body_color or Blitbuffer.COLOR_BLACK

        local dlg_hex = dlg_on and dlg_params and Config.resolveFontColorHex(dlg_params.font_color) or nil
        local dlg_color = dlg_hex and engine:_resolveColor(dlg_hex, body_color) or body_color
        local dlg_bold = dlg_on and dlg_params and dlg_params.bold == true
        local dlg_tint_alpha = nil
        if dlg_on and (not dlg_params or dlg_params.tint ~= false) then
            local level = (dlg_params and dlg_params.tint_level) or "light"
            dlg_tint_alpha = DIALOGUE_TINT_ALPHA[level] or 0.08
        end

        local ok_paint, paint_err = pcall(function()
            target:paintRect(x, y, rect.w, rect.h, Blitbuffer.COLOR_WHITE)
            local baseline_cache = {}
            local function baselineOffset(face)
                if baseline_cache[face] then return baseline_cache[face] end
                local face_px = (type(face.size) == "number" and face.size > 0)
                    and face.size or layout.char_px
                local off = math.floor((layout.char_step + face_px * 0.72) / 2)
                baseline_cache[face] = off
                return off
            end

            for _, ch in ipairs(layout.chars) do
                if dlg_tint_alpha and ch.is_dialogue then
                    target:darkenRect(x + ch.x, y + ch.y, ch.w, ch.h, dlg_tint_alpha)
                end
                if ch.display_char ~= " " and ch.display_char ~= "\t" then
                    local face = ch.is_heading and heading_face
                        or (ch.is_dialogue and dlg_face or body_face)
                    local color = ch.is_heading and heading_color
                        or (ch.is_dialogue and dlg_color or body_color)
                    local bold = ch.is_bold or (ch.is_dialogue and dlg_bold)
                    local size = RenderText:sizeUtf8Text(0, ch.w * 2, face, ch.display_char, false, bold)
                    local gw = (type(size) == "table" and type(size.x) == "number") and size.x or ch.w
                    local draw_x = math.floor(x + ch.x + (ch.w - gw) / 2)
                    local draw_y = math.floor(y + ch.y + baselineOffset(face))
                    if ch.is_corner then
                        draw_x = math.floor(x + ch.x + ch.w * 0.36)
                        draw_y = math.floor(draw_y - ch.h * 0.26)
                    end
                    RenderText:renderUtf8Text(target, draw_x, draw_y, face, ch.display_char, false, bold, color)
                end
            end
        end)
        if not ok_paint then
            engine:_logWarn("drawCurrentView paint failed:", tostring(paint_err))
            return orig(d, target, x, y, rect, pos)
        end
    end)

    self:_wrapDocMethod(doc, "getScreenBoxesFromPositions", function(d, orig, xp0, xp1, get_segments)
        if not engine:isVerticalActive() then
            return orig(d, xp0, xp1, get_segments)
        end
        local layout = engine:_ensurePageLayout(d)
        if not layout or layout.empty or not layout.chars or #layout.chars == 0 then
            return orig(d, xp0, xp1, get_segments)
        end
        if xp0 == layout.xp0 and (xp1 == nil or xp1 == layout.xp1) then
            return layout.columns
        end
        if not (xp0 and xp1) then return {} end

        local chars = layout.chars
        -- Check whether [xp0, xp1] overlaps this page before searching
        local first_xp = chars[1].xp
        local last_xp = chars[#chars].xp_next
        if first_xp and last_xp then
            local ok1, c_end = pcall(function() return d:compareXPointers(xp1, first_xp) end)
            if ok1 and (c_end == 1 or c_end == 0) then return {} end
            local ok2, c_start = pcall(function() return d:compareXPointers(last_xp, xp0) end)
            if ok2 and (c_start == 1 or c_start == 0) then return {} end
        end

        local i0, i1
        for i, ch in ipairs(chars) do
            if not i0 and ch.xp_next then
                local ok, cmp = pcall(function() return d:compareXPointers(xp0, ch.xp_next) end)
                if ok and cmp == 1 then
                    i0 = i
                end
            end
            if ch.xp then
                local ok, cmp = pcall(function() return d:compareXPointers(ch.xp, xp1) end)
                if ok and cmp == 1 then
                    i1 = i
                elseif ok and cmp == -1 then
                    break
                end
            end
        end
        if i0 and i1 and i0 <= i1 then
            return VerticalEngine.mergeCharBoxes(chars, i0, i1)
        end
        return {}
    end)

    local function lookupWordAt(d, orig, pos, arg2, wide)
        if not (engine:isVerticalActive() and engine.highlight_support and type(pos) == "table") then
            return orig(d, pos, arg2)
        end
        local layout = engine:_ensurePageLayout(d)
        if not layout or layout.empty or not layout.chars or #layout.chars == 0 then
            return orig(d, pos, arg2)
        end
        local max_dist = wide and math.max(layout.col_step * 2, 80) or math.max(layout.col_step * 0.75, 28)
        local idx = VerticalEngine.hitTestChar(layout.chars, pos.x, pos.y, max_dist)
        if not idx then return nil end

        local chars = layout.chars
        local i0, i1 = idx, idx
        if chars[idx].char:match("^[%w']$") then
            while i0 > 1 and chars[i0 - 1].char:match("^[%w']$") do
                i0 = i0 - 1
            end
            while i1 < #chars and chars[i1 + 1].char:match("^[%w']$") do
                i1 = i1 + 1
            end
        end
        local parts = {}
        for i = i0, i1 do
            table.insert(parts, chars[i].char)
        end
        local boxes = VerticalEngine.mergeCharBoxes(chars, i0, i1)
        local _, page = pcall(function() return d:getCurrentPage() end)
        return {
            word = table.concat(parts),
            sbox = boxes[1],
            sboxes = boxes,
            pos0 = chars[i0].xp,
            pos1 = chars[i1].xp_next,
            page = page,
        }
    end

    self:_wrapDocMethod(doc, "getWordFromPosition", function(d, orig, pos, do_not_draw_selection)
        return lookupWordAt(d, orig, pos, do_not_draw_selection, false)
    end)

    self:_wrapDocMethod(doc, "getNearestWordFromPosition", function(d, orig, pos, direction)
        return lookupWordAt(d, orig, pos, direction, true)
    end)

    self:_wrapDocMethod(doc, "getTextFromPositions", function(d, orig, pos0, pos1, do_not_draw_selection, grab_words)
        if not (engine:isVerticalActive() and engine.highlight_support
                and type(pos0) == "table" and type(pos1) == "table"
                and type(pos0.x) == "number" and type(pos0.y) == "number"
                and type(pos1.x) == "number" and type(pos1.y) == "number") then
            return orig(d, pos0, pos1, do_not_draw_selection, grab_words)
        end
        local layout = engine:_ensurePageLayout(d)
        if not layout or layout.empty or not layout.chars or #layout.chars == 0 then
            return orig(d, pos0, pos1, do_not_draw_selection, grab_words)
        end
        local chars = layout.chars
        local dist = math.max(layout.col_step * 1.5, 60)
        local i0 = VerticalEngine.hitTestChar(chars, pos0.x, pos0.y, dist)
        local i1 = VerticalEngine.hitTestChar(chars, pos1.x, pos1.y, dist)
        if not (i0 and i1) then
            -- Full-page fallback query (e.g. BookContext:_rawLines)
            if pos0.x <= 4 and pos0.y <= 4 and layout.area
                    and pos1.x >= layout.area.x + layout.area.w - 4
                    and pos1.y >= layout.area.y + layout.area.h - 4 then
                i0, i1 = 1, #chars
            else
                return nil
            end
        end
        if i0 > i1 then i0, i1 = i1, i0 end
        local parts = {}
        for i = i0, i1 do
            table.insert(parts, chars[i].char)
        end
        local boxes = VerticalEngine.mergeCharBoxes(chars, i0, i1)
        return {
            text = table.concat(parts),
            pos0 = chars[i0].xp,
            pos1 = chars[i1].xp_next,
            sboxes = boxes,
            sbox = boxes[1],
        }
    end)
end

function VerticalEngine:_detachDocumentHooks()
    local doc = self._hooked_doc
    if doc and self._doc_hooks then
        for name, saved in pairs(self._doc_hooks) do
            if saved.had_own then
                doc[name] = saved.orig
            else
                doc[name] = nil
            end
        end
    end
    self._doc_hooks = nil
    self._hooked_doc = nil
    self._page_cache = nil
end

local function resolveHighlightColor(Blitbuffer, color)
    if not Blitbuffer then return nil end
    if type(color) == "string" and color ~= "" and type(Blitbuffer.colorFromString) == "function" then
        local ok, parsed = pcall(Blitbuffer.colorFromString, color)
        if ok and parsed ~= nil then return parsed end
    elseif color ~= nil and type(color) ~= "boolean" then
        return color
    end
    return Blitbuffer.COLOR_GRAY_5 or Blitbuffer.COLOR_BLACK
end

function VerticalEngine:_attachViewHooks()
    local view = self.ui and self.ui.view
    if not view or self._hooked_view == view then return end
    self:_detachViewHooks()
    if type(view.drawHighlightRect) ~= "function" then return end

    local had_own = rawget(view, "drawHighlightRect") ~= nil
    local orig = view.drawHighlightRect
    self._view_hooks = { orig = orig, had_own = had_own }
    self._hooked_view = view

    local engine = self
    local Blitbuffer = self.Blitbuffer
    local Screen = self.Screen
    local Size = self.Size

    view.drawHighlightRect = function(v, bb, _x, _y, rect, drawer, arg6, arg7)
        local color, draw_note_mark
        if type(arg6) == "boolean" or (arg6 == nil and arg7 == nil) then
            draw_note_mark = arg6
            color = nil
        else
            color = arg6
            draw_note_mark = arg7
        end

        if engine:isVerticalActive() and engine.highlight_support
                and drawer == "underscore" and type(rect) == "table"
                and type(rect.x) == "number" and type(rect.y) == "number"
                and type(rect.w) == "number" and type(rect.h) == "number"
                and rect.h >= rect.w then
            local ok = pcall(function()
                local thickness = (Size and Size.line and Size.line.thick)
                    or (Screen and math.max(2, Screen:scaleBySize(2)))
                    or 2
                local line_x = (engine.underline_side == "right")
                    and (_x + rect.x + rect.w - thickness)
                    or (_x + rect.x)
                local draw_color = resolveHighlightColor(Blitbuffer, color)
                bb:paintRect(line_x, _y + rect.y, thickness, rect.h, draw_color)
                if draw_note_mark then
                    local mark_len = math.max(thickness * 2, math.min(rect.w, thickness * 3))
                    local mark_x = (engine.underline_side == "right")
                        and (line_x - mark_len + thickness)
                        or line_x
                    bb:paintRect(mark_x, _y + rect.y + rect.h - thickness, mark_len, thickness, draw_color)
                end
            end)
            if ok then return end
        end
        return orig(v, bb, _x, _y, rect, drawer, arg6, arg7)
    end
end

function VerticalEngine:_detachViewHooks()
    local view = self._hooked_view
    if view and self._view_hooks then
        if self._view_hooks.had_own then
            view.drawHighlightRect = self._view_hooks.orig
        else
            view.drawHighlightRect = nil
        end
    end
    self._view_hooks = nil
    self._hooked_view = nil
end

function VerticalEngine:apply(config, opts)
    self.config = config
    local vl = (type(config) == "table" and type(config.vertical_layout) == "table")
        and config.vertical_layout or {}

    local was_enabled = self:isVerticalActive()
    self.enabled = vl.enabled == true
    self.highlight_support = vl.highlight_support ~= false
    self.underline_side = (vl.underline_side == "right") and "right" or "left"

    local now_enabled = self:isVerticalActive()
    self:invalidate()
    if now_enabled then
        self:_attachDocumentHooks()
    else
        self:_detachDocumentHooks()
    end

    if now_enabled and self.highlight_support then
        self:_attachViewHooks()
    else
        self:_detachViewHooks()
    end

    if was_enabled ~= now_enabled and self.ui and self.ui.view then
        local UIManager = safeRequire("ui/uimanager")
        if UIManager and type(UIManager.setDirty) == "function" then
            UIManager:setDirty(self.ui.view.dialog, "ui")
        end
    end
end

function VerticalEngine:detach()
    self:_detachDocumentHooks()
    self:_detachViewHooks()
    self.enabled = false
    self._page_cache = nil
end

return VerticalEngine
