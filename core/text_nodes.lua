-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

-- Block-path and HTML-to-plain-text normalization helpers.
local TextNodes = {}

-- Inline elements that split a paragraph into several text nodes without starting a new block.
local INLINE_TAGS = {
    span = true, em = true, i = true, b = true, strong = true, a = true, u = true, s = true,
    strike = true, small = true, big = true, sub = true, sup = true, code = true, tt = true,
    font = true, cite = true, q = true, abbr = true, acronym = true, mark = true, ruby = true,
    rt = true, rb = true, rp = true, samp = true, kbd = true, var = true, del = true,
    ins = true, nobr = true, bdi = true, bdo = true, label = true, time = true,
}

-- The block element a pointer sits in: its trailing character offset, its text node and any
-- inline wrappers stripped off. Returns (block_path, relative_path, block_tag).
function TextNodes.blockPath(xpointer)
    if type(xpointer) ~= "string" then return nil end
    local path = xpointer:match("^(.*)%.%d+$") or xpointer
    local relative = {}
    local head, step = path:match("^(.*)/([^/]+)$")
    while step do
        local name = step:match("^([%w:_-]+)")
        if step:find("^text%(%)") or (name and INLINE_TAGS[name:lower()]) then
            table.insert(relative, 1, step)
            path = head
            head, step = path:match("^(.*)/([^/]+)$")
        else
            break
        end
    end
    if not step then return nil end
    return path, table.concat(relative, "/"), (step:match("^([%w:_-]+)") or ""):lower()
end

local function codepoint(code)
    if not code then return "" end
    if code < 0x80 then
        return string.char(code)
    elseif code < 0x800 then
        return string.char(0xC0 + math.floor(code / 0x40), 0x80 + (code % 0x40))
    elseif code < 0x10000 then
        return string.char(
            0xE0 + math.floor(code / 0x1000),
            0x80 + math.floor((code % 0x1000) / 0x40),
            0x80 + (code % 0x40))
    end
    return ""
end

function TextNodes.decodeEntities(value)
    if type(value) ~= "string" or value == "" or not value:find("&", 1, true) then
        return value or ""
    end
    local text = value
    if text:find("&#x", 1, true) then
        text = text:gsub("&#x(%x+);", function(hex) return codepoint(tonumber(hex, 16)) end)
    end
    if text:find("&#", 1, true) then
        text = text:gsub("&#(%d+);", function(dec) return codepoint(tonumber(dec, 10)) end)
    end
    return (text:gsub("&quot;", '"'):gsub("&apos;", "'")
        :gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&amp;", "&"))
end

-- Plain text of an HTML fragment: tags out, entities decoded, whitespace collapsed, ends trimmed.
function TextNodes.normalize(html)
    if type(html) ~= "string" or html == "" then return "" end
    local stripped = html
    if stripped:find("<", 1, true) then
        stripped = stripped:gsub("<%s*[sS][cC][rR][iI][pP][tT].-<%s*/%s*[sS][cC][rR][iI][pP][tT]%s*>", " ")
            :gsub("<%s*[sS][tT][yY][lL][eE].-<%s*/%s*[sS][tT][yY][lL][eE]%s*>", " ")
            :gsub("<[^>]*>", "")
    end
    local piece = TextNodes.decodeEntities(stripped)
    if piece:find("&nbsp;", 1, true) then piece = piece:gsub("&nbsp;", " ") end
    if piece:find("\194\160", 1, true) then piece = piece:gsub("\194\160", " ") end
    if piece:find("\194\173", 1, true) then piece = piece:gsub("\194\173", "") end
    if piece:find("\239\187\191", 1, true) then piece = piece:gsub("\239\187\191", "") end
    return (piece:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Unicode CJK Compatibility Vertical Forms (U+FE10-U+FE4F) shared by VerticalEngine
-- and the vertical-mode side status bars.
TextNodes.VERTICAL_PUNCT = {
    ["「"] = "﹁", ["」"] = "﹂",
    ["『"] = "﹃", ["』"] = "﹄",
    ["“"]  = "﹃", ["”"]  = "﹄",
    ["‘"]  = "﹁", ["’"]  = "﹂",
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

TextNodes.CORNER_PUNCT = {
    ["，"] = true, ["。"] = true, ["、"] = true, ["；"] = true, ["："] = true,
    ["？"] = true, ["！"] = true,
    [","]  = true, ["."]  = true, [";"]  = true, [":"]  = true,
    ["?"]  = true, ["!"]  = true,
}

function TextNodes.toVerticalChar(ch)
    if type(ch) ~= "string" then return "", false end
    return TextNodes.VERTICAL_PUNCT[ch] or ch, TextNodes.CORNER_PUNCT[ch] == true
end

-- Splits a UTF-8 string into { { char = s, byte_start = b0, byte_end = b1 }, ... }.
function TextNodes.utf8Chars(text)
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
        out[#out + 1] = {
            char = text:sub(i, j),
            byte_start = i,
            byte_end = j,
        }
        i = j + 1
    end
    return out
end

-- Extracts normalized inner text of dialogue-classed <span> elements in order.
-- Supports nested <span> elements without prematurely closing the outer match.
function TextNodes.extractDialogueSpans(html)
    local out = {}
    if type(html) ~= "string" or html == "" then return out end
    local lowered = html:lower()
    local pos = 1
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
            local depth = 1
            local scan = open_e + 1
            local close_s, close_e
            while scan <= #lowered and depth > 0 do
                local next_open_s, next_open_e = lowered:find("<span[^>]*>", scan)
                local next_close_s, next_close_e = lowered:find("</%s*span%s*>", scan)
                if not next_close_s then break end
                if next_open_s and next_open_s < next_close_s then
                    depth = depth + 1
                    scan = next_open_e + 1
                else
                    depth = depth - 1
                    if depth == 0 then
                        close_s, close_e = next_close_s, next_close_e
                    end
                    scan = next_close_e + 1
                end
            end
            if close_s then
                local inner = TextNodes.normalize(html:sub(open_e + 1, close_s - 1))
                if inner ~= "" then
                    out[#out + 1] = inner
                end
                pos = close_e + 1
            else
                pos = open_e + 1
            end
        else
            pos = open_e + 1
        end
    end
    return out
end

local function stripWhitespaceWithMap(str)
    local out = {}
    local map = {}
    local len = #str
    local i = 1
    while i <= len do
        local b = str:byte(i)
        if b == 32 or b == 9 or b == 10 or b == 13 then
            i = i + 1
        elseif b == 0xC2 and str:byte(i + 1) == 0xA0 then
            i = i + 2 -- UTF-8 NBSP
        elseif b == 0xE3 and str:byte(i + 1) == 0x80 and str:byte(i + 2) == 0x80 then
            i = i + 3 -- UTF-8 full-width space (U+3000)
        else
            out[#out + 1] = str:sub(i, i)
            map[#map + 1] = i
            i = i + 1
        end
    end
    return table.concat(out), map
end

local function utf8Len(str)
    local count = 0
    local i = 1
    local len = #str
    while i <= len do
        local b = str:byte(i)
        if b >= 0xF0 then
            i = i + 4
        elseif b >= 0xE0 then
            i = i + 3
        elseif b >= 0xC0 then
            i = i + 2
        else
            i = i + 1
        end
        count = count + 1
    end
    return count
end

-- Returns true when the entire block HTML consists solely of dialogue-classed
-- <span> text (no narration outside those spans). Immune to line-wrap and
-- cross-page text extraction glitches.
function TextNodes.isWholeBlockDialogue(html, spans)
    if type(html) ~= "string" or type(spans) ~= "table" or #spans == 0 then
        return false
    end
    local full = TextNodes.normalize(html)
    if full == "" then return false end
    local compact_full = stripWhitespaceWithMap(full)
    local compact_spans = stripWhitespaceWithMap(table.concat(spans))
    return compact_full ~= "" and compact_full == compact_spans
end

local function mergeByteRanges(ranges)
    if #ranges <= 1 then return ranges end
    table.sort(ranges, function(a, b)
        return a.s == b.s and a.e < b.e or a.s < b.s
    end)
    local merged = { { s = ranges[1].s, e = ranges[1].e } }
    for i = 2, #ranges do
        local cur = ranges[i]
        local prev = merged[#merged]
        if cur.s <= prev.e + 1 then
            if cur.e > prev.e then prev.e = cur.e end
        else
            merged[#merged + 1] = { s = cur.s, e = cur.e }
        end
    end
    return merged
end

-- Matches extracted dialogue span strings against the visible `block_text`,
-- handling exact matches, whitespace differences from line wraps, and
-- cross-page prefix / suffix / middle slices when a long span crosses a page break.
function TextNodes.matchDialogueRanges(block_text, spans)
    local ranges = {}
    if type(block_text) ~= "string" or block_text == "" or type(spans) ~= "table" or #spans == 0 then
        return ranges
    end
    local search_from = 1
    local compact_block, map_orig

    local function ensureCompactBlock()
        if not compact_block then
            compact_block, map_orig = stripWhitespaceWithMap(block_text)
        end
    end

    for _, inner in ipairs(spans) do
        local f, l = block_text:find(inner, search_from, true)
        if not f and search_from > 1 then
            f, l = block_text:find(inner, 1, true)
        end
        if not f then
            -- Whitespace-insensitive match (line wraps, NBSP, full-width spaces)
            ensureCompactBlock()
            local compact_inner = stripWhitespaceWithMap(inner)
            if compact_inner ~= "" then
                local cf, cl = compact_block:find(compact_inner, 1, true)
                if cf and cl and map_orig[cf] and map_orig[cl] then
                    f, l = map_orig[cf], map_orig[cl]
                elseif utf8Len(compact_block) >= 2 and compact_inner:find(compact_block, 1, true) then
                    -- Current page slice lies entirely inside a multi-page dialogue span.
                    f, l = 1, #block_text
                else
                    -- Cross-page suffix: start of visible block matches tail of `inner`.
                    local max_ov = math.min(#compact_block, #compact_inner)
                    local best_s, best_e
                    local chars_b = TextNodes.utf8Chars(compact_block)
                    -- Try longest prefix of compact_block that is a suffix of compact_inner.
                    for n = #chars_b, 1, -1 do
                        local prefix_end = chars_b[n].byte_end
                        local cand = compact_block:sub(1, prefix_end)
                        if #cand <= max_ov and compact_inner:sub(-#cand) == cand then
                            if n >= 2 or cand == "”" or cand == "」" or cand == "』" then
                                best_s, best_e = map_orig[1], map_orig[prefix_end]
                            end
                            break
                        end
                    end
                    if best_s then
                        ranges[#ranges + 1] = { s = best_s, e = best_e }
                    end
                    -- Cross-page prefix: end of visible block matches head of `inner`.
                    local best_ps, best_pe
                    for i = 1, #chars_b do
                        local suf_start = chars_b[i].byte_start
                        local cand = compact_block:sub(suf_start)
                        local count = #chars_b - i + 1
                        if #cand <= max_ov and compact_inner:sub(1, #cand) == cand then
                            if count >= 2 or cand == "“" or cand == "「" or cand == "『" then
                                best_ps, best_pe = map_orig[suf_start], map_orig[#compact_block]
                            end
                            break
                        end
                    end
                    if best_ps then
                        ranges[#ranges + 1] = { s = best_ps, e = best_pe }
                    end
                end
            end
        end
        if f and l then
            ranges[#ranges + 1] = { s = f, e = l }
            search_from = l + 1
        end
    end
    return mergeByteRanges(ranges)
end

return TextNodes
