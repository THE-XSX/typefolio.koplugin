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

-- Unicode CJK Compatibility Vertical Forms (U+FE10-U+FE4F) shared via TextNodes.
VerticalEngine.VERTICAL_PUNCT = TextNodes.VERTICAL_PUNCT
VerticalEngine.utf8Chars = TextNodes.utf8Chars
VerticalEngine.toVerticalChar = TextNodes.toVerticalChar

-- Vertical line-breaking (kinsoku) sets. Characters in NO_COLUMN_START may
-- not open a column; characters in NO_COLUMN_END may not close one.
local NO_COLUMN_START = {
    ["，"] = true, ["。"] = true, ["、"] = true, ["；"] = true, ["："] = true,
    ["？"] = true, ["！"] = true, ["）"] = true, ["］"] = true, ["】"] = true,
    ["〕"] = true, ["〉"] = true, ["》"] = true, ["」"] = true, ["』"] = true,
    ["”"] = true, ["’"] = true, ["…"] = true, ["—"] = true, ["―"] = true,
    ["·"] = true, ["～"] = true, ["%"] = true, ["‰"] = true,
    [","] = true, ["."] = true, [";"] = true, [":"] = true, ["?"] = true,
    ["!"] = true, [")"] = true, ["]"] = true, ["}"] = true,
}

local NO_COLUMN_END = {
    ["（"] = true, ["［"] = true, ["【"] = true, ["〔"] = true, ["〈"] = true,
    ["《"] = true, ["「"] = true, ["『"] = true, ["“"] = true, ["‘"] = true,
    ["("] = true, ["["] = true, ["{"] = true,
}

local function safeRequire(name, override)
    if override ~= nil then return override end
    local ok, mod = pcall(require, name)
    if ok then return mod end
    return nil
end

-- Line-breaking (kinsoku) sets follow below.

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
-- Supports continuous paragraph flow or per-paragraph columns, vertical kinsoku
-- line breaking (closing punctuation never opens a column, opening punctuation
-- never closes one, two-cell dashes/ellipses stay together) and classic titles.
-- Automatically scales down slightly if needed so all visible page characters fit cleanly.
function VerticalEngine.layoutParagraphs(blocks, area, opts)
    opts = opts or {}
    local scale_by = opts.scale_by or 1
    local raw_font_pt = math.max(10, tonumber(opts.font_size) or 20)
    local line_spacing_pct = tonumber(opts.line_spacing) or 140
    local column_spacing_pct = tonumber(opts.column_spacing_pct) or 0
    local follow_column_factor = tonumber(opts.follow_column_factor)
    local effective_factor
    if column_spacing_pct > 0 then
        effective_factor = column_spacing_pct / 100
    elseif follow_column_factor and follow_column_factor > 0 then
        -- Match KOReader/CRE's real horizontal line pitch (font metrics
        -- included), not just the raw line_spacing percentage.
        effective_factor = follow_column_factor
    else
        effective_factor = line_spacing_pct / 100
    end
    local spacing_factor = math.max(1.12, math.min(2.20, effective_factor))
    local char_spacing_pct = tonumber(opts.char_spacing_pct) or 112
    local char_spacing_factor = math.max(1.0, math.min(1.4, char_spacing_pct / 100))
    local indent_chars = math.max(0, math.min(2, tonumber(opts.indent_chars) or 2))
    local para_gap_em = tonumber(opts.paragraph_gap_em) or 0
    local paragraph_mode = opts.paragraph_mode == "column" and "column" or "flow"
    local heading_style = opts.heading_style == "classic" and "classic" or "modern"
    local rule_style = opts.rule_style or "none"

    local function buildAtoms(b_chars, is_heading, is_blockquote, is_bold)
        local atoms = {}
        local i = 1
        while i <= #b_chars do
            local entry = b_chars[i]
            local ch = entry.char
            if ch == "\r" then
                i = i + 1
            elseif ch == "\n" then
                table.insert(atoms, { kind = "break" })
                i = i + 1
            else
                local len = 1
                if (ch == "—" or ch == "―") and i < #b_chars then
                    local nxt = b_chars[i + 1].char
                    if nxt == "—" or nxt == "―" then len = 2 end
                elseif ch == "…" and i < #b_chars and b_chars[i + 1].char == "…" then
                    len = 2
                end
                local entries = {}
                for k = 0, len - 1 do
                    entries[#entries + 1] = b_chars[i + k]
                end
                table.insert(atoms, {
                    kind = "chars",
                    len = len,
                    entries = entries,
                    no_start = NO_COLUMN_START[ch] == true,
                    no_end = NO_COLUMN_END[ch] == true,
                    is_heading = is_heading,
                    is_blockquote = is_blockquote,
                    is_bold = is_bold,
                })
                i = i + len
            end
        end
        return atoms
    end

    local function buildPass(font_scale, tighten)
        local pt = math.max(10, math.floor(raw_font_pt * font_scale + 0.5))
        local char_px = math.max(10, math.floor(pt * scale_by))
        local col_w = math.max(10, math.floor(char_px * 1.05))
        local char_step = math.max(10, math.floor(char_px * char_spacing_factor))
        local eff_factor = tighten and math.max(1.06, spacing_factor * tighten) or spacing_factor
        local col_step = math.max(col_w + 2, math.floor(char_px * eff_factor))
        local para_gap = para_gap_em > 0 and math.floor(char_px * para_gap_em * 0.55) or 0
        local top_limit = area.y
        local bottom_limit = area.y + area.h
        local max_cols = math.max(1, math.floor((area.w - col_w) / col_step) + 1)
        -- Center the full column grid inside the text area so borders and
        -- margins stay symmetric; text still starts from the rightmost column.
        local grid_w = col_w + (max_cols - 1) * col_step
        local grid_left = area.x + math.max(0, math.floor((area.w - grid_w) / 2))
        local start_x = grid_left + grid_w - col_w

        local planned = {}
        local next_slot = 0
        local open = nil
        local extra_x = 0

        local function startColumn(top_y, cap, block_id, allow_pull, lead, need_cells)
            lead = math.max(0, math.floor(lead or 0))
            if lead > 0 then
                lead = math.min(lead, math.max(0, cap - (need_cells or 1)))
            end
            local col = {
                slot = next_slot,
                top_y = top_y,
                cap = cap,
                next_cell = lead,
                atoms = {},
                block_id = block_id,
                allow_pull = allow_pull == true,
                extra_x = extra_x,
            }
            next_slot = next_slot + 1
            planned[#planned + 1] = col
            open = col
            return col
        end

        local function pullFromPrevious(cur_atom)
            if not open or #open.atoms > 0 or not open.allow_pull then return end
            local prev = planned[#planned - 1]
            if not prev or prev.block_id ~= open.block_id or #prev.atoms == 0 then return end
            local pulled = {}
            local total = 0
            local need_atom = cur_atom
            local guard = 0
            while need_atom and need_atom.no_start do
                if #prev.atoms < 2 then break end
                local last = prev.atoms[#prev.atoms]
                if last.atom.kind ~= "chars" then break end
                if open.next_cell + total + last.atom.len + cur_atom.len > open.cap then break end
                table.remove(prev.atoms)
                table.insert(pulled, 1, last)
                total = total + last.atom.len
                need_atom = last.atom
                guard = guard + 1
                if guard >= 4 then break end
            end
            if #pulled > 0 then
                prev.next_cell = pulled[1].y_cell
                for _, item in ipairs(pulled) do
                    item.y_cell = open.next_cell
                    open.atoms[#open.atoms + 1] = item
                    open.next_cell = open.next_cell + item.atom.len
                end
            end
        end

        for b_idx, block in ipairs(blocks or {}) do
            local b_chars = block.chars or {}
            if #b_chars > 0 then
                local is_heading = block.is_heading == true
                local is_blockquote = block.is_blockquote == true
                local is_bold = block.is_bold == true
                local block_top = top_limit + (is_blockquote and char_step or 0)
                local cap = math.max(1, math.floor((bottom_limit - block_top) / char_step))
                local atoms = buildAtoms(b_chars, is_heading, is_blockquote, is_bold)
                if #atoms > 0 then
                    local force_new = is_heading or is_blockquote or paragraph_mode == "column"
                    if force_new then open = nil end

                    local indent_cells = 0
                    if block.indent and not is_heading and not is_blockquote then
                        local first_ch = b_chars[1].char
                        if first_ch ~= "　" and first_ch ~= " " then
                            indent_cells = indent_chars
                        end
                    end
                    local pending_lead = indent_cells
                    if is_heading then
                        -- A short chapter title occupies its own column and is
                        -- centered vertically in that column for both modern
                        -- and classic heading styles; multi-column titles stay
                        -- top-aligned so continuation columns line up.
                        local total = 0
                        local has_break = false
                        for _, atom in ipairs(atoms) do
                            if atom.kind == "break" then
                                has_break = true
                                break
                            end
                            total = total + atom.len
                        end
                        if not has_break and total <= cap then
                            pending_lead = math.floor((cap - total) / 2)
                        else
                            pending_lead = 0
                        end
                    end

                    local block_first = true
                    local after_break = false
                    local atom_i = 0
                    while atom_i < #atoms do
                        atom_i = atom_i + 1
                        local atom = atoms[atom_i]
                        if atom.kind == "break" then
                            open = nil
                            pending_lead = 0
                            after_break = true
                        else
                            -- If an opening bracket/quote would end a column,
                            -- move it to the next column together with the
                            -- following text instead of leaving it dangling.
                            local required = 0
                            if atom.no_end then
                                local j = atom_i + 1
                                while j <= #atoms and atoms[j].kind == "chars" do
                                    required = required + atoms[j].len
                                    if not atoms[j].no_end then break end
                                    j = j + 1
                                end
                                if required > 0 then
                                    required = required + atom.len
                                    if required > cap then required = 0 end
                                end
                            end

                            local lead_for_open = (block_first and pending_lead > 0) and pending_lead or 0
                            local want_new = false
                            if open then
                                if open.next_cell + lead_for_open + atom.len > open.cap then
                                    want_new = true
                                elseif required > 0 and open.next_cell + lead_for_open + required > open.cap then
                                    want_new = true
                                end
                            end
                            if want_new then open = nil end

                            local need = atom.len
                            if required > need then need = required end
                            if not open then
                                local can_pull = (not block_first) and (not after_break) and pending_lead == 0
                                startColumn(block_top, cap, b_idx, can_pull, pending_lead, need)
                                pending_lead = 0
                                if can_pull and atom.no_start then
                                    pullFromPrevious(atom)
                                end
                            else
                                if lead_for_open > 0 then
                                    open.next_cell = open.next_cell + lead_for_open
                                    pending_lead = 0
                                end
                            end

                            if open.next_cell + atom.len > open.cap then
                                open = nil
                                startColumn(block_top, cap, b_idx, false, 0, atom.len)
                            end

                            open.atoms[#open.atoms + 1] = { atom = atom, y_cell = open.next_cell }
                            open.next_cell = open.next_cell + atom.len
                            block_first = false
                            after_break = false
                        end
                    end

                    if is_heading or is_blockquote or paragraph_mode == "column" then
                        open = nil
                        if rule_style == "none" and para_gap > 0 and b_idx < #blocks then
                            extra_x = extra_x + para_gap
                        end
                    end
                end
            end
        end

        local used_cols = 0
        for _, col in ipairs(planned) do
            if #col.atoms > 0 then used_cols = used_cols + 1 end
        end
        -- When a page's text uses fewer columns than the grid holds, center
        -- the used block inside the grid so left/right whitespace stays even.
        -- A single title column then sits in the middle of the page.
        local center_shift = 0
        if opts.center_columns ~= false and used_cols > 0 and used_cols < max_cols then
            -- Shift by whole grid columns so text stays on the ruled grid.
            center_shift = math.floor((max_cols - used_cols) / 2) * col_step
        end

        local chars = {}
        local columns = {}
        local col_idx = 0
        local min_x = nil
        for _, col in ipairs(planned) do
            if #col.atoms > 0 then
                col_idx = col_idx + 1
                local cx = start_x - col.slot * col_step - (col.extra_x or 0) - center_shift
                min_x = cx
                local first_y, last_bottom = nil, nil
                local all_heading, all_blockquote = true, true
                for _, item in ipairs(col.atoms) do
                    local atom = item.atom
                    local cy = col.top_y + item.y_cell * char_step
                    if not atom.is_heading then all_heading = false end
                    if not atom.is_blockquote then all_blockquote = false end
                    for _, entry in ipairs(atom.entries) do
                        local display_ch, is_corner = VerticalEngine.toVerticalChar(entry.char)
                        table.insert(chars, {
                            char = entry.char,
                            display_char = display_ch,
                            is_corner = is_corner,
                            x = cx,
                            y = cy,
                            w = col_w,
                            h = char_step,
                            col_idx = col_idx,
                            xp = entry.xp,
                            xp_next = entry.xp_next,
                            is_dialogue = entry.is_dialogue == true,
                            is_bold = entry.is_bold == true or atom.is_bold == true,
                            is_heading = atom.is_heading == true,
                            is_blockquote = atom.is_blockquote == true,
                        })
                        if not first_y then first_y = cy end
                        last_bottom = cy + char_step
                        cy = cy + char_step
                    end
                end
                if first_y then
                    table.insert(columns, {
                        x = cx,
                        y = first_y,
                        w = col_w,
                        h = last_bottom - first_y,
                        col_idx = col_idx,
                        is_heading = all_heading,
                        is_blockquote = all_blockquote,
                    })
                end
            end
        end

        local fits = (not min_x) or (min_x >= area.x - 0.5)
        return {
            chars = chars,
            columns = columns,
            font_pt = pt,
            char_px = char_px,
            col_w = col_w,
            char_step = char_step,
            col_step = col_step,
            fits = fits,
            grid = {
                start_x = start_x,
                col_w = col_w,
                col_step = col_step,
                cols = max_cols,
                top = top_limit,
                bottom = bottom_limit,
                pad = math.max(2, math.floor(char_px * 0.12)),
            },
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
        first_line_indent = 2,
        paragraph_mode = "flow",
        column_spacing = 0,
        char_spacing = 112,
        heading_style = "modern",
        rule_style = "none",
        rtl_page_turn = true,
        _saved_writing_direction = nil,
        config = nil,
        _doc_hooks = nil,
        _hooked_doc = nil,
        _view_hooks = nil,
        _hooked_view = nil,
        _page_cache = nil,
        _font_cache = {},
        _glyph_width_cache = {},
        _glyph_width_count = 0,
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

function VerticalEngine:_resolveFontFace(face_name, raw_pt, bold, italic)
    local Font = self.Font
    if not Font then return nil end
    local face_key = tostring(face_name or "")
    local cache_key = face_key .. ":" .. (bold and "1" or "0") .. ":" .. (italic and "1" or "0")
    local info = self._font_cache[cache_key]
    if info == nil then
        info = false
        if face_key ~= "" and self.cre and type(self.cre.getFontFaceFilenameAndFaceIndex) == "function" then
            local ok, file, idx = pcall(self.cre.getFontFaceFilenameAndFaceIndex,
                face_key, bold == true, italic == true)
            if (not ok or type(file) ~= "string" or file == "") and (bold or italic) then
                ok, file, idx = pcall(self.cre.getFontFaceFilenameAndFaceIndex, face_key, false, false)
            end
            if ok and type(file) == "string" and file ~= "" then
                info = { file = file, idx = idx or 0 }
            end
        end
        self._font_cache[cache_key] = info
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
        -- Blitbuffer colours are cdata objects with an __eq metamethod that
        -- assumes both operands are colours. Comparing one to nil crashes on
        -- 8bpp devices, so use plain truthiness here.
        if ok and c then return c end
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

local function estimateLinePitch(raw_boxes)
    local centers = {}
    for _, box in ipairs(raw_boxes or {}) do
        local by = box.y or box.y0
        local bh = box.h or (box.y1 and by and (box.y1 - by))
        if type(by) == "number" and type(bh) == "number" and bh > 0 then
            centers[#centers + 1] = by + bh / 2
        end
    end
    if #centers < 2 then return nil end
    table.sort(centers)
    local rows = {}
    for _, cy in ipairs(centers) do
        if #rows == 0 or math.abs(cy - rows[#rows]) > 3 then
            rows[#rows + 1] = cy
        else
            rows[#rows] = (rows[#rows] + cy) / 2
        end
    end
    if #rows < 2 then return nil end
    local diffs = {}
    for i = 2, #rows do
        diffs[#diffs + 1] = rows[i] - rows[i - 1]
    end
    table.sort(diffs)
    return diffs[math.max(1, math.floor((#diffs + 1) / 2))]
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

local function markDialogueSpansInBlock(block_chars, block_text, html, dlg_enabled)
    -- 1. Prefer explicit dialogue class spans (<span class="tf-dlg">, .dialogue, etc.)
    local has_dlg_class = false
    if type(html) == "string" and html ~= "" then
        local spans = TextNodes.extractDialogueSpans(html)
        if #spans > 0 then
            if TextNodes.isWholeBlockDialogue(html, spans) then
                has_dlg_class = true
                for _, ch in ipairs(block_chars) do
                    ch.is_dialogue = true
                end
            else
                local ranges = TextNodes.matchDialogueRanges(block_text, spans)
                if #ranges > 0 then
                    has_dlg_class = true
                    for _, r in ipairs(ranges) do
                        for _, ch in ipairs(block_chars) do
                            if ch.byte_start >= r.s and ch.byte_end <= r.e then
                                ch.is_dialogue = true
                            end
                        end
                    end
                end
            end
        end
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
    local line_pitch = estimateLinePitch(raw_boxes)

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
                        -- New blocks are paragraphs/headings, so they start a fresh
                        -- column. Do not rely on the xpointer offset: crengine may
                        -- report a non-zero offset for a text-indent, which made the
                        -- first-line indent silently disappear. The layout pass
                        -- still skips our indent when the first character is an
                        -- explicit full-width space.
                        local indent = not is_heading and not is_blockquote
                        cur_key = bpath
                        cur_block = {
                            text_parts = {},
                            text_len = 0,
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
                    local prefix_len = cur_block.text_len
                    cur_block.text_len = prefix_len + #line_text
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

    return blocks, xp0, xp1, { line_pitch = line_pitch }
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
    local _, xp0 = pcall(function() return doc:getXPointer() end)
    local cfg = self.config or {}
    local vl = type(cfg.vertical_layout) == "table" and cfg.vertical_layout or {}
    local configurable = doc.configurable or {}
    local h_margins_key = type(configurable.h_page_margins) == "table"
        and (tostring(configurable.h_page_margins[1] or "") .. "," .. tostring(configurable.h_page_margins[2] or ""))
        or ""
    -- The live ReaderFont module reflects the font picked in this session;
    -- doc_settings is only flushed to disk on save/close and can be stale.
    local font_face = (self.ui.font and self.ui.font.font_face)
        or (self.ui.doc_settings and self.ui.doc_settings:readSetting("font_face")) or ""
    local cache_key = table.concat({
        tostring(page or ""),
        tostring(xp0 or ""),
        tostring(screen_w) .. "x" .. tostring(screen_h),
        tostring(configurable.font_size or ""),
        tostring(configurable.line_spacing or ""),
        h_margins_key,
        tostring(configurable.t_page_margin or ""),
        tostring(configurable.b_page_margin or ""),
        tostring(font_face),
        tostring(vl.first_line_indent or 2),
        tostring(vl.paragraph_mode or "flow"),
        tostring(vl.column_spacing or 0),
        tostring(vl.char_spacing or 112),
        tostring(vl.heading_style or "modern"),
        tostring(vl.rule_style or "none"),
        tostring(vl.frame_thickness or 1),
        tostring(vl.frame_padding or 3),
        tostring(vl.rtl_page_turn ~= false),
        tostring(cfg.tweaks and cfg.tweaks.body_color),
        tostring(cfg.tweak_params and cfg.tweak_params.body_color and cfg.tweak_params.body_color.font_color),
        tostring(cfg.tweaks and cfg.tweaks.dialogue_style),
        tostring(cfg.tweak_params and cfg.tweak_params.dialogue_style and cfg.tweak_params.dialogue_style.font_color),
        tostring(cfg.tweak_params and cfg.tweak_params.dialogue_style and cfg.tweak_params.dialogue_style.font_family),
        tostring(cfg.tweaks and cfg.tweaks.paragraph_spacing),
        tostring(cfg.tweak_params and cfg.tweak_params.paragraph_spacing and cfg.tweak_params.paragraph_spacing.gap),
        tostring(cfg.custom_header and cfg.custom_header.enabled),
        tostring(cfg.custom_header and cfg.custom_header.font_size),
        tostring(cfg.custom_header and cfg.custom_header.top_offset),
        tostring(cfg.custom_header and cfg.custom_header.divider_style),
        tostring(cfg.custom_header and cfg.custom_header.divider_position),
        tostring(cfg.custom_header and cfg.custom_header.divider_thickness),
        tostring(cfg.custom_header and cfg.custom_header.padding_bottom),
        tostring(cfg.custom_footer and cfg.custom_footer.enabled),
        tostring(cfg.custom_footer and cfg.custom_footer.font_size),
        tostring(cfg.custom_footer and cfg.custom_footer.bottom_offset),
        tostring(cfg.custom_footer and cfg.custom_footer.divider_style),
        tostring(cfg.custom_footer and cfg.custom_footer.divider_position),
        tostring(cfg.custom_footer and cfg.custom_footer.divider_thickness),
        tostring(cfg.custom_footer and cfg.custom_footer.padding_top),
    }, "|")

    if self._page_cache and self._page_cache.key == cache_key then
        return self._page_cache
    end

    local blocks, vis_xp0, vis_xp1, metrics = self:_extractPageBlocks(doc, orig_get_boxes, orig_get_text)
    if not blocks then
        self._page_cache = { key = cache_key, empty = true }
        return self._page_cache
    end

    local scale_by = (Screen and type(Screen.scaleBySize) == "function")
        and (Screen:scaleBySize(100) / 100) or 1
    local base_char_px = math.max(10, math.floor((tonumber(configurable.font_size) or 20) * scale_by))
    local follow_column_factor = nil
    if metrics and type(metrics.line_pitch) == "number" and metrics.line_pitch > 0 then
        follow_column_factor = metrics.line_pitch / base_char_px
    end
    local h_margins = configurable.h_page_margins
    local left_m = Screen and Screen:scaleBySize(type(h_margins) == "table" and h_margins[1] or 20) or 20
    local right_m = Screen and Screen:scaleBySize(type(h_margins) == "table" and h_margins[2] or 20) or 20
    local top_m = Screen and Screen:scaleBySize(tonumber(configurable.t_page_margin) or 26) or 26
    local bottom_m = Screen and Screen:scaleBySize(tonumber(configurable.b_page_margin) or 26) or 26
    if vl.enabled == true then
        -- Vertical reading moves header/footer to the right/left page edges;
        -- reserve enough horizontal margin for those side status columns.
        local function sz(value)
            if Screen and type(Screen.scaleBySize) == "function" then
                return Screen:scaleBySize(value)
            end
            return value
        end
        local header_metrics = Config.statusBarSideMetrics(cfg.custom_header, "header", sz)
        if header_metrics then
            right_m = math.max(right_m, header_metrics.reserve)
        end
        local footer_metrics = Config.statusBarSideMetrics(cfg.custom_footer, "footer", sz)
        if footer_metrics then
            left_m = math.max(left_m, footer_metrics.reserve)
        end
    else
        if cfg.custom_header and cfg.custom_header.enabled then
            top_m = math.max(top_m, Screen and Screen:scaleBySize(34) or 34)
        end
        if cfg.custom_footer and cfg.custom_footer.enabled then
            bottom_m = math.max(bottom_m, Screen and Screen:scaleBySize(34) or 34)
        end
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
        column_spacing_pct = tonumber(vl.column_spacing) or 0,
        follow_column_factor = follow_column_factor,
        char_spacing_pct = tonumber(vl.char_spacing) or 112,
        indent_chars = tonumber(vl.first_line_indent) or 2,
        paragraph_gap_em = para_gap_em,
        paragraph_mode = vl.paragraph_mode or "flow",
        heading_style = vl.heading_style or "modern",
        rule_style = vl.rule_style or "none",
    })

    layout.key = cache_key
    layout.xp0 = vis_xp0
    layout.xp1 = vis_xp1
    layout.area = area
    layout.body_font_face = font_face
    layout.heading_style = vl.heading_style or "modern"
    layout.rule_style = vl.rule_style or "none"
    layout.frame_thickness = tonumber(vl.frame_thickness) or 1
    layout.frame_padding = tonumber(vl.frame_padding) or 3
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
        if not body_face then
            return orig(d, target, x, y, rect, pos)
        end
        local heading_face, heading_bold
        if layout.heading_style == "classic" then
            heading_face = body_face
            heading_bold = false
        else
            heading_face = engine:_resolveFontFace(layout.body_font_face, math.min(36, layout.font_pt + 2))
                or body_face
            heading_bold = true
        end

        local dlg_on = cfg.tweaks and cfg.tweaks.dialogue_style == true
        local dlg_params = dlg_on and cfg.tweak_params and cfg.tweak_params.dialogue_style or nil
        local dlg_italic = dlg_on and dlg_params and dlg_params.italic == true
        local dlg_font_family = (dlg_on and dlg_params and type(dlg_params.font_family) == "string")
            and dlg_params.font_family or ""
        local dlg_face = body_face
        if dlg_on and (dlg_font_family ~= "" or dlg_italic) then
            local target_family = dlg_font_family ~= "" and dlg_font_family or layout.body_font_face
            dlg_face = engine:_resolveFontFace(target_family, layout.font_pt, false, dlg_italic) or body_face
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
        local dlg_tint_color = "gray"
        local dlg_tint_height = Config.TINT_HEIGHT_DEFAULT
        local dlg_tint_paint_color = nil
        if dlg_on and (not dlg_params or dlg_params.tint ~= false) then
            local level = (dlg_params and dlg_params.tint_level) or "light"
            dlg_tint_color = Config.normalizeTintColor(dlg_params and dlg_params.tint_color)
            dlg_tint_height = Config.normalizeTintHeight(dlg_params and dlg_params.tint_height)
            dlg_tint_alpha = Config.resolveTintAlpha(dlg_tint_color, level)
            if dlg_tint_color ~= "gray" then
                local blended_hex = Config.resolveTintBlendedHex(dlg_tint_color, level)
                dlg_tint_paint_color = engine:_resolveColor(blended_hex, nil)
            end
        end

        local function paintRules()
            local style = layout.rule_style or "none"
            local grid = layout.grid
            if style == "none" or not grid or not grid.cols or grid.cols < 1 then return end
            local scale = 1
            if engine.Screen and type(engine.Screen.scaleBySize) == "function" then
                scale = engine.Screen:scaleBySize(100) / 100
            end
            local frame_th = math.max(1, math.floor((tonumber(layout.frame_thickness) or 1) * scale + 0.5))
            -- The line-thickness setting drives both internal column rules
            -- ("columns only") and outer frames.
            local rule_th = frame_th
            local pad = layout.frame_padding
            if pad == nil then
                pad = grid.pad or 2
            else
                pad = math.max(0, math.floor(tonumber(pad) * scale + 0.5))
            end
            local left = grid.start_x - (grid.cols - 1) * grid.col_step - pad
            local right = grid.start_x + grid.col_w + pad
            local top = grid.top - pad
            local bottom = grid.bottom + pad
            local rule_alpha = 0.34
            local frame_alpha = 0.54
            local double_step = frame_th * 2
            local function paintRect(px, py, pw, ph, alpha)
                px, py = math.floor(px), math.floor(py)
                pw, ph = math.max(1, math.floor(pw)), math.max(1, math.floor(ph))
                local x0 = math.max(x, x + px)
                local y0 = math.max(y, y + py)
                local x1 = math.min(x + rect.w, x + px + pw)
                local y1 = math.min(y + rect.h, y + py + ph)
                if x1 <= x0 or y1 <= y0 then return end
                if type(target.darkenRect) == "function" then
                    target:darkenRect(x0, y0, x1 - x0, y1 - y0, alpha)
                else
                    target:paintRect(x0, y0, x1 - x0, y1 - y0, Blitbuffer.COLOR_BLACK)
                end
            end
            local function vline(px, alpha, width)
                paintRect(px, top, width or rule_th, bottom - top, alpha)
            end
            local function hline(py, alpha, height)
                paintRect(left, py, right - left, height or rule_th, alpha)
            end

            for i = 1, grid.cols - 1 do
                local lx = grid.start_x - i * grid.col_step + (grid.col_step + grid.col_w) / 2
                vline(lx, rule_alpha, rule_th)
            end

            if style == "single" then
                vline(left, frame_alpha, frame_th)
                vline(right - frame_th, frame_alpha, frame_th)
                hline(top, frame_alpha, frame_th)
                hline(bottom - frame_th, frame_alpha, frame_th)
            elseif style == "left_right_double" then
                vline(left, frame_alpha, frame_th)
                vline(left + double_step, frame_alpha, frame_th)
                vline(right - frame_th, frame_alpha, frame_th)
                vline(right - frame_th - double_step, frame_alpha, frame_th)
                hline(top, frame_alpha, frame_th)
                hline(bottom - frame_th, frame_alpha, frame_th)
            elseif style == "double" then
                vline(left, frame_alpha, frame_th)
                vline(left + double_step, frame_alpha, frame_th)
                vline(right - frame_th, frame_alpha, frame_th)
                vline(right - frame_th - double_step, frame_alpha, frame_th)
                hline(top, frame_alpha, frame_th)
                hline(top + double_step, frame_alpha, frame_th)
                hline(bottom - frame_th, frame_alpha, frame_th)
                hline(bottom - frame_th - double_step, frame_alpha, frame_th)
            end
        end

        local ok_paint, paint_err = pcall(function()
            target:paintRect(x, y, rect.w, rect.h, Blitbuffer.COLOR_WHITE)
            paintRules()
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
                    local ratio = dlg_tint_height / 100
                    local bar_w = math.max(1, math.floor(ch.w * ratio + 0.5))
                    local bar_x = math.floor(x + ch.x + (ch.w - bar_w) / 2 + 0.5)
                    local bar_y = math.floor(y + ch.y)
                    local bar_h = math.max(1, math.floor(ch.h + 0.5))
                    if dlg_tint_paint_color then
                        if Blitbuffer.isColor8(dlg_tint_paint_color) then
                            target:paintRect(bar_x, bar_y, bar_w, bar_h, dlg_tint_paint_color)
                        elseif type(target.paintRectRGB32) == "function" then
                            target:paintRectRGB32(bar_x, bar_y, bar_w, bar_h, dlg_tint_paint_color)
                        else
                            target:paintRect(bar_x, bar_y, bar_w, bar_h, dlg_tint_paint_color)
                        end
                    else
                        target:darkenRect(bar_x, bar_y, bar_w, bar_h, dlg_tint_alpha)
                    end
                end
                if ch.display_char ~= " " and ch.display_char ~= "\t" then
                    local face = ch.is_heading and heading_face
                        or (ch.is_dialogue and dlg_face or body_face)
                    local color = ch.is_heading and heading_color
                        or (ch.is_dialogue and dlg_color or body_color)
                    local bold
                    if ch.is_heading then
                        bold = heading_bold
                    else
                        bold = ch.is_bold or (ch.is_dialogue and dlg_bold)
                    end
                    local face_cache = engine._glyph_width_cache[face]
                    if not face_cache then
                        face_cache = {}
                        engine._glyph_width_cache[face] = face_cache
                    end
                    local gw_key = tostring(ch.w) .. (bold and ":B:" or ":R:") .. ch.display_char
                    local gw = face_cache[gw_key]
                    if not gw then
                        local size = RenderText:sizeUtf8Text(0, ch.w * 2, face, ch.display_char, false, bold)
                        gw = (type(size) == "table" and type(size.x) == "number") and size.x or ch.w
                        if (engine._glyph_width_count or 0) >= 4096 then
                            engine._glyph_width_cache = { [face] = face_cache }
                            engine._glyph_width_count = 0
                        end
                        face_cache[gw_key] = gw
                        engine._glyph_width_count = (engine._glyph_width_count or 0) + 1
                    end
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
        local bsearch_ok = true
        local lo, hi = 1, #chars
        while lo <= hi do
            local mid = math.floor((lo + hi) / 2)
            local ch_next = chars[mid].xp_next
            if not ch_next then
                bsearch_ok = false
                break
            end
            local ok, cmp = pcall(function() return d:compareXPointers(xp0, ch_next) end)
            if not ok or type(cmp) ~= "number" then
                bsearch_ok = false
                break
            end
            if cmp == 1 then
                i0 = mid
                hi = mid - 1
            else
                lo = mid + 1
            end
        end

        if bsearch_ok and i0 then
            lo, hi = i0, #chars
            while lo <= hi do
                local mid = math.floor((lo + hi) / 2)
                local ch_xp = chars[mid].xp
                if not ch_xp then
                    bsearch_ok = false
                    break
                end
                local ok, cmp = pcall(function() return d:compareXPointers(ch_xp, xp1) end)
                if not ok or type(cmp) ~= "number" then
                    bsearch_ok = false
                    break
                end
                if cmp == 1 then
                    i1 = mid
                    lo = mid + 1
                else
                    hi = mid - 1
                end
            end
        end

        if not bsearch_ok then
            i0, i1 = nil, nil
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
        local xp0, xp1 = chars[i0].xp, chars[i1].xp_next
        if not boxes[1] or not xp0 or not xp1 then
            return orig(d, pos, arg2)
        end
        local _, page = pcall(function() return d:getCurrentPage() end)
        return {
            word = table.concat(parts),
            sbox = boxes[1],
            sboxes = boxes,
            pos0 = xp0,
            pos1 = xp1,
            pos = {
                page = page,
                x = pos.x,
                y = pos.y,
                zoom = 1,
                rotation = 0,
            },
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
        local xp0, xp1 = chars[i0].xp, chars[i1].xp_next
        if not xp0 or not xp1 then
            return orig(d, pos0, pos1, do_not_draw_selection, grab_words)
        end
        local parts = {}
        for i = i0, i1 do
            table.insert(parts, chars[i].char)
        end
        local boxes = VerticalEngine.mergeCharBoxes(chars, i0, i1)
        return {
            text = table.concat(parts),
            pos0 = xp0,
            pos1 = xp1,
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
        -- Blitbuffer colours are cdata with a color-only __eq metamethod;
        -- comparing one against nil can crash, so use truthiness.
        if ok and parsed then return parsed end
    elseif type(color) ~= "boolean" and type(color) ~= "nil" then
        return color
    end
    return Blitbuffer.COLOR_GRAY_4 or Blitbuffer.COLOR_GRAY_5 or Blitbuffer.COLOR_BLACK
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
        local arg6_is_nil = type(arg6) == "nil"
        local arg7_is_nil = type(arg7) == "nil"
        if type(arg6) == "boolean" or (arg6_is_nil and arg7_is_nil) then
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
                if not draw_color or Blitbuffer.isColor8(draw_color) then
                    draw_color = Blitbuffer.COLOR_GRAY_4 or Blitbuffer.COLOR_GRAY_5 or Blitbuffer.COLOR_BLACK
                end
                local function paintSegment(px, py, pw, ph)
                    if Blitbuffer.isColor8(draw_color) then
                        bb:paintRect(px, py, pw, ph, draw_color)
                    elseif type(bb.paintRectRGB32) == "function" then
                        local c = (Screen and Screen.night_mode) and draw_color:invert() or draw_color
                        bb:paintRectRGB32(px, py, pw, ph, c)
                    else
                        bb:paintRect(px, py, pw, ph, draw_color)
                    end
                end
                paintSegment(line_x, _y + rect.y, thickness, rect.h)
                if draw_note_mark then
                    local mark_len = math.max(thickness * 2, math.min(rect.w, thickness * 3))
                    local mark_x = (engine.underline_side == "right")
                        and (line_x - mark_len + thickness)
                        or line_x
                    paintSegment(mark_x, _y + rect.y + rect.h - thickness, mark_len, thickness)
                end
            end)
            if ok then return end
        end
        return orig(v, bb, _x, _y, rect, drawer, color, draw_note_mark)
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

function VerticalEngine:_applyWritingDirection()
    local doc = self.ui and self.ui.document
    if not doc or type(doc.configurable) ~= "table" then return end
    if self._saved_writing_direction == nil then
        self._saved_writing_direction = doc.configurable.writing_direction
    end
    if self:isVerticalActive() and self.rtl_page_turn then
        -- TBRTL: top-to-bottom, right-to-left. ReaderPaging uses > 0 to flip
        -- tap zones and swipe direction; the CRE renderer itself is bypassed.
        doc.configurable.writing_direction = 2
    else
        doc.configurable.writing_direction = self._saved_writing_direction or 0
    end
end

function VerticalEngine:apply(config, opts)
    self.config = config
    local vl = (type(config) == "table" and type(config.vertical_layout) == "table")
        and config.vertical_layout or {}

    local was_enabled = self:isVerticalActive()
    self.enabled = vl.enabled == true
    self.highlight_support = vl.highlight_support ~= false
    self.underline_side = (vl.underline_side == "right") and "right" or "left"
    self.first_line_indent = math.max(0, math.min(2, tonumber(vl.first_line_indent) or 2))
    self.paragraph_mode = (vl.paragraph_mode == "column") and "column" or "flow"
    self.column_spacing = math.max(0, math.min(200, tonumber(vl.column_spacing) or 0))
    self.char_spacing = math.max(100, math.min(140, tonumber(vl.char_spacing) or 112))
    self.heading_style = (vl.heading_style == "classic") and "classic" or "modern"
    self.rule_style = vl.rule_style or "none"
    self.rtl_page_turn = vl.rtl_page_turn ~= false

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

    self:_applyWritingDirection()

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
    self:_applyWritingDirection()
    self._saved_writing_direction = nil
    self._page_cache = nil
    self._glyph_width_cache = {}
    self._glyph_width_count = 0
end

return VerticalEngine
