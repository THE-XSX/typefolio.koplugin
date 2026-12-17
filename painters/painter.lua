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

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Screen = Device.screen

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
    if not self.enabled or self.underline ~= "all_lines" then return end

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
