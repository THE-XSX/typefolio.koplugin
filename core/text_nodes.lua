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

return TextNodes
