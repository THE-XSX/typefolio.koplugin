-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

local item_path = debug.getinfo(1, "S").source:sub(2)
local PLUGIN_ROOT = item_path:match("(.*[/\\]typefolio%.koplugin[/\\])")
    or item_path:match("^(.*)painters[/\\]") or item_path:match("(.*[/\\])")
    or "plugins/typefolio.koplugin/"
local ModuleLoader = dofile(PLUGIN_ROOT .. "core/module_loader.lua")
local Config = ModuleLoader.load(PLUGIN_ROOT, "core/config.lua")
local TextNodes = ModuleLoader.load(PLUGIN_ROOT, "core/text_nodes.lua")

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Screen = Device.screen

local function safeRequire(name)
    local ok, mod = pcall(require, name)
    if ok then return mod end
    return nil
end

local function measureTextWidth(RenderText, face, text, max_w, bold)
    if type(text) ~= "string" or text == "" then return 0 end
    if RenderText and face and type(RenderText.sizeUtf8Text) == "function" then
        local ok, sz = pcall(function()
            return RenderText:sizeUtf8Text(0, math.max(max_w * 2, 1000), face, text, false, bold == true)
        end)
        if ok and type(sz) == "table" and type(sz.x) == "number" and sz.x >= 0 then
            return sz.x
        end
    end
    -- Fallback heuristic: CJK characters ~1.0 unit, ASCII ~0.55 unit
    local units = 0
    for _, ch in ipairs(TextNodes.utf8Chars(text)) do
        units = units + (#ch.char >= 3 and 1.0 or 0.55)
    end
    return units * 10
end

local function resolveFontFace(ui, family, raw_pt, bold, italic)
    local Font = safeRequire("ui/font")
    if not Font or type(Font.getFace) ~= "function" then return nil end
    local cre = safeRequire("libs/libkoreader-cre")
    local info
    if type(family) == "string" and family ~= "" and cre and type(cre.getFontFaceFilenameAndFaceIndex) == "function" then
        local ok, file, idx = pcall(cre.getFontFaceFilenameAndFaceIndex, family, bold == true, italic == true)
        if (not ok or type(file) ~= "string" or file == "") and (bold or italic) then
            ok, file, idx = pcall(cre.getFontFaceFilenameAndFaceIndex, family, false, false)
        end
        if ok and type(file) == "string" and file ~= "" then
            info = { file = file, idx = idx or 0 }
        end
    end
    if info then
        local ok, f = pcall(function() return Font:getFace(info.file, raw_pt, info.idx) end)
        if ok and type(f) == "table" then return f end
    end
    local ok, f = pcall(function() return Font:getFace("cfont", raw_pt) end)
    if ok and type(f) == "table" then return f end
    return nil
end

local function isAsciiByte(b)
    return b ~= nil and b >= 0x21 and b <= 0x7E
end

local function cleanLineText(raw)
    if type(raw) ~= "string" then return "" end
    local cleaned = raw:gsub("\194\173", ""):gsub("\239\187\191", "")
    cleaned = cleaned:gsub("^%s+", ""):gsub("%s+$", "")
    return cleaned
end

local function mergeRanges(ranges)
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

local function findDialogueRanges(block_text, spans)
    local ranges = {}
    local search_from = 1
    for _, inner in ipairs(spans) do
        local f, l = block_text:find(inner, search_from, true)
        if not f and search_from > 1 then
            f, l = block_text:find(inner, 1, true)
        end
        if not f then
            -- Fallback: try matching with spaces collapsed inside inner and block_text
            local compact_inner = inner:gsub("%s+", "")
            if compact_inner ~= "" and compact_inner ~= inner then
                local compact_block, map_orig = {}, {}
                for i = 1, #block_text do
                    local b = block_text:byte(i)
                    if b ~= 32 and b ~= 9 and b ~= 10 and b ~= 13 then
                        compact_block[#compact_block + 1] = block_text:sub(i, i)
                        map_orig[#map_orig + 1] = i
                    end
                end
                local cb = table.concat(compact_block)
                local cf, cl = cb:find(compact_inner, 1, true)
                if cf and cl and map_orig[cf] and map_orig[cl] then
                    f, l = map_orig[cf], map_orig[cl]
                end
            end
        end
        if f and l then
            ranges[#ranges + 1] = { s = f, e = l }
            search_from = l + 1
        end
    end
    return mergeRanges(ranges)
end

local Painter = WidgetContainer:extend{
    enabled = false,
    underline = "none",
    dash_pattern = "normal",
    line_thickness = 1.5,
}

function Painter:setConfig(config)
    local underline = config.underline or "none"
    local alias = Config.UNDERLINE_ALIASES[underline]
    self.underline = alias and alias.underline or underline
    self.dash_pattern = config.dash_pattern or "normal"
    self.line_thickness = tonumber((tostring(config.line_thickness or "1.5px"):gsub("px", ""))) or 1.5
    self.underline_mode = config.underline_mode or "every_line"
    self.underline_extent = config.underline_extent or "text"
    self.underline_gap = tonumber(config.underline_gap) or 0
    self.underline_position = config.underline_position or "auto"
    self.skip_headings = config.skip_headings ~= false
    self.skip_blockquotes = config.skip_blockquotes ~= false
    local vl = type(config.vertical_layout) == "table" and config.vertical_layout or {}
    self.vertical_enabled = vl.enabled == true
    self.vertical_underline_side = (vl.underline_side == "right") and "right" or "left"
    local dlg = config.tweak_params and config.tweak_params.dialogue_style or {}
    self.dlg_enabled = config.tweaks and config.tweaks.dialogue_style == true or false
    self.dlg_tint = self.dlg_enabled and dlg.tint ~= false
    self.dlg_tint_level = dlg.tint_level or "light"
    self.dlg_tint_color = Config.normalizeTintColor(dlg.tint_color)
    self.dlg_tint_height = Config.normalizeTintHeight(dlg.tint_height)
    self.dlg_font_family = Config.sanitizeFontFamily(dlg.font_family)
    self.dlg_bold = dlg.bold == true
    self.dlg_italic = dlg.italic == true
end

function Painter:getDialogueTintRects()
    if not self.context then return {} end
    local cache = self.context.cache
    local cache_key = "dialogue_tint_rects_" .. tostring(self.dlg_tint_height)
        .. "_" .. tostring(self.dlg_font_family) .. "_" .. tostring(self.dlg_bold)
    if cache and cache[cache_key] then
        return cache[cache_key]
    end

    local ok, rects = pcall(function()
        local raw_lines = self.context:_rawLines() or {}
        if #raw_lines == 0 then return {} end

        -- Group consecutive horizontal lines by their containing block element so
        -- dialogue spans that wrap across line breaks match seamlessly.
        local groups = {}
        local cur_group, cur_key
        for _, box in ipairs(raw_lines) do
            if box.w >= box.h then
                local raw_text, pos0 = self.context:textForBox(box)
                local line_text = cleanLineText(raw_text)
                if line_text ~= "" and type(pos0) == "string" and pos0 ~= "" then
                    local bpath = TextNodes.blockPath(pos0) or pos0:match("^(.*)%.%d+$") or pos0
                    if not cur_group or bpath ~= cur_key then
                        cur_group = {
                            bpath = bpath,
                            pos0 = pos0,
                            lines = {},
                        }
                        cur_key = bpath
                        groups[#groups + 1] = cur_group
                    end
                    cur_group.lines[#cur_group.lines + 1] = {
                        box = box,
                        text = line_text,
                    }
                end
            end
        end

        local RenderText = safeRequire("ui/rendertext")
        local ui = self.ui or self.context.ui
        local doc = ui and ui.document
        local cfg = doc and doc.configurable
        local body_family = cfg and cfg.font_face or ""
        local font_pt = (cfg and tonumber(cfg.font_size)) or 20
        local body_face = resolveFontFace(ui, body_family, font_pt, false, false)
        local dlg_family = (self.dlg_font_family ~= "") and self.dlg_font_family or body_family
        local dlg_face = (dlg_family ~= body_family or self.dlg_bold or self.dlg_italic)
            and resolveFontFace(ui, dlg_family, font_pt, self.dlg_bold, self.dlg_italic)
            or body_face

        local pad_x = (Screen and type(Screen.scaleBySize) == "function")
            and Screen:scaleBySize(2) or 2
        local ratio = self.dlg_tint_height / 100
        local out = {}

        for _, group in ipairs(groups) do
            local html = self.context:_getBlockHTML(group.pos0)
            local spans = html and TextNodes.extractDialogueSpans(html) or {}
            if #spans > 0 then
                local parts = {}
                local line_bounds = {}
                local cursor = 1
                for i, entry in ipairs(group.lines) do
                    if i > 1 then
                        local prev_text = group.lines[i - 1].text
                        local prev_b = prev_text:byte(#prev_text)
                        local cur_b = entry.text:byte(1)
                        if isAsciiByte(prev_b) and isAsciiByte(cur_b) then
                            parts[#parts + 1] = " "
                            cursor = cursor + 1
                        end
                    end
                    local b0 = cursor
                    local b1 = cursor + #entry.text - 1
                    line_bounds[i] = { s = b0, e = b1 }
                    parts[#parts + 1] = entry.text
                    cursor = b1 + 1
                end
                local block_text = table.concat(parts)
                local ranges = findDialogueRanges(block_text, spans)

                for _, r in ipairs(ranges) do
                    for i, entry in ipairs(group.lines) do
                        local lb = line_bounds[i]
                        local ov_s = math.max(r.s, lb.s)
                        local ov_e = math.min(r.e, lb.e)
                        if ov_s <= ov_e then
                            local box = entry.box
                            local local_s = ov_s - lb.s + 1
                            local local_e = ov_e - lb.s + 1
                            local rx, rw
                            if local_s == 1 and local_e == #entry.text then
                                rx = box.x
                                rw = box.w
                            else
                                local pre = entry.text:sub(1, local_s - 1)
                                local mid = entry.text:sub(local_s, local_e)
                                local post = entry.text:sub(local_e + 1)
                                local w_pre = measureTextWidth(RenderText, body_face, pre, box.w, false)
                                local w_mid = measureTextWidth(RenderText, dlg_face, mid, box.w, self.dlg_bold)
                                local w_post = measureTextWidth(RenderText, body_face, post, box.w, false)
                                local total_w = w_pre + w_mid + w_post
                                if total_w > 0 then
                                    local scale = box.w / total_w
                                    rx = math.floor(box.x + w_pre * scale - pad_x + 0.5)
                                    local rx_end = math.floor(box.x + (w_pre + w_mid) * scale + pad_x + 0.5)
                                    if rx < box.x then rx = box.x end
                                    if rx_end > box.x + box.w then rx_end = box.x + box.w end
                                    rw = math.max(1, rx_end - rx)
                                else
                                    rx = box.x
                                    rw = box.w
                                end
                            end
                            local bar_h = math.max(1, math.floor(box.h * ratio + 0.5))
                            local bar_y = math.floor(box.y + (box.h - bar_h) / 2 + 0.5)
                            out[#out + 1] = {
                                x = math.floor(rx),
                                y = bar_y,
                                w = math.max(1, math.floor(rw)),
                                h = bar_h,
                            }
                        end
                    end
                end
            end
        end
        return out
    end)
    if not ok or type(rects) ~= "table" then
        rects = {}
    end
    if cache then
        cache[cache_key] = rects
    end
    return rects
end

function Painter:paintDialogueTint(bb)
    if self.vertical_enabled or not self.dlg_enabled or not self.dlg_tint then return end
    if self.dlg_tint_height == Config.TINT_HEIGHT_DEFAULT then return end
    local rects = self:getDialogueTintRects()
    if #rects == 0 then return end

    local alpha = Config.resolveTintAlpha(self.dlg_tint_color, self.dlg_tint_level)
    local is_color = self.dlg_tint_color ~= "gray"
    local mul_color
    if is_color and type(Blitbuffer.colorFromString) == "function" then
        local hex = Config.resolveTintBlendedHex(self.dlg_tint_color, self.dlg_tint_level)
        local ok, c = pcall(Blitbuffer.colorFromString, hex)
        if ok and c then mul_color = c end
    end
    local can_mul = mul_color and type(bb.multiplyRectRGB) == "function"
    for _, r in ipairs(rects) do
        if can_mul then
            local ok = pcall(bb.multiplyRectRGB, bb, r.x, r.y, r.w, r.h, mul_color)
            if not ok then
                bb:darkenRect(r.x, r.y, r.w, r.h, alpha)
            end
        else
            bb:darkenRect(r.x, r.y, r.w, r.h, alpha)
        end
    end
end

function Painter:invalidate(reason)
    if self.context then self.context:invalidate(reason or "painter") end
end

function Painter:getLineBoxes()
    if not self.context then return {} end
    local should_skip = self.skip_headings or self.skip_blockquotes
    return self.context:snapshot({
        line_mode = should_skip and "body" or "all",
        skip_headings = self.skip_headings,
        skip_blockquotes = self.skip_blockquotes,
    }).lines or {}
end

function Painter:paintHorizontal(bb, x, y, length, thickness, dash, stride)
    if length <= 0 then return end
    if stride then
        for offset = 0, length - 1, stride do
            local w = (offset + dash <= length) and dash or (length - offset)
            if w > 0 then
                bb:paintRect(x + offset, y, w, thickness, Blitbuffer.COLOR_BLACK)
            end
        end
    else
        bb:paintRect(x, y, length, thickness, Blitbuffer.COLOR_BLACK)
    end
end

function Painter:paintVertical(bb, x, y, length, thickness, dash, stride)
    if length <= 0 then return end
    if stride then
        for offset = 0, length - 1, stride do
            local h = (offset + dash <= length) and dash or (length - offset)
            if h > 0 then
                bb:paintRect(x, y + offset, thickness, h, Blitbuffer.COLOR_BLACK)
            end
        end
    else
        bb:paintRect(x, y, thickness, length, Blitbuffer.COLOR_BLACK)
    end
end

function Painter:resolveUnderlineSide(vertical)
    local position = self.underline_position or "auto"
    if position == "auto" then
        if vertical then
            return self.vertical_underline_side == "right" and "right" or "left"
        end
        return "bottom"
    end
    return position
end

function Painter:paintTo(bb, _x, _y)
    if not self.enabled then return end
    if not self.vertical_enabled and self.dlg_enabled and self.dlg_tint
            and self.dlg_tint_height ~= Config.TINT_HEIGHT_DEFAULT then
        self:paintDialogueTint(bb)
    end
    if self.underline ~= "all_lines" then return end

    local lines = self:getLineBoxes()
    if #lines == 0 then return end

    local thickness = math.max(1, Screen:scaleBySize(self.line_thickness))
    local gap = math.max(0, Screen:scaleBySize(self.underline_gap or 0))
    local is_dashed = self.dash_pattern == "normal" or self.dash_pattern == "dense"
    local dash, stride
    if is_dashed then
        local is_dense = self.dash_pattern == "dense"
        dash = is_dense and Screen:scaleBySize(2) or Screen:scaleBySize(6)
        local dash_gap = is_dense and Screen:scaleBySize(2) or Screen:scaleBySize(4)
        stride = dash + dash_gap
    end

    local left, right, top, bottom = math.huge, -math.huge, math.huge, -math.huge
    for _, box in ipairs(lines) do
        left = math.min(left, box.x)
        right = math.max(right, box.x + box.w)
        top = math.min(top, box.y)
        bottom = math.max(bottom, box.y + box.h)
    end

    if self.underline_mode == "single" then
        local is_vertical = self.vertical_enabled
        if not is_vertical then
            local vertical_count = 0
            for _, box in ipairs(lines) do
                if box.h > box.w then vertical_count = vertical_count + 1 end
            end
            is_vertical = vertical_count * 2 > #lines
        end
        local side = self:resolveUnderlineSide(is_vertical)
        if side == "bottom" then
            self:paintHorizontal(bb, left, bottom - thickness + gap,
                right - left, thickness, dash, stride)
        elseif side == "top" then
            self:paintHorizontal(bb, left, top - gap,
                right - left, thickness, dash, stride)
        elseif side == "left" then
            self:paintVertical(bb, left - gap, top,
                bottom - top, thickness, dash, stride)
        elseif side == "right" then
            self:paintVertical(bb, right - thickness + gap, top,
                bottom - top, thickness, dash, stride)
        end
        return
    end

    local full = self.underline_extent == "full"
    for _, box in ipairs(lines) do
        local vertical = self.vertical_enabled or box.h > box.w
        local side = self:resolveUnderlineSide(vertical)
        if side == "bottom" then
            local x = full and left or box.x
            local length = full and (right - left) or box.w
            self:paintHorizontal(bb, x, box.y + box.h - thickness + gap,
                length, thickness, dash, stride)
        elseif side == "top" then
            local x = full and left or box.x
            local length = full and (right - left) or box.w
            self:paintHorizontal(bb, x, box.y - gap,
                length, thickness, dash, stride)
        elseif side == "left" then
            local y = full and top or box.y
            local length = full and (bottom - top) or box.h
            self:paintVertical(bb, box.x - gap, y,
                length, thickness, dash, stride)
        elseif side == "right" then
            local y = full and top or box.y
            local length = full and (bottom - top) or box.h
            self:paintVertical(bb, box.x + box.w - thickness + gap, y,
                length, thickness, dash, stride)
        end
    end
end

return Painter
