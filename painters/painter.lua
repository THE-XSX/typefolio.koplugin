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

function Painter:paintLine(bb, box, thickness, dash, stride)
    local y = box.y + box.h - thickness
    if stride then
        local box_x = box.x
        local box_w = box.w
        local color = Blitbuffer.COLOR_BLACK
        for offset = 0, box_w - 1, stride do
            local w = (offset + dash <= box_w) and dash or (box_w - offset)
            bb:paintRect(box_x + offset, y, w, thickness, color)
        end
    else
        bb:paintRect(box.x, y, box.w, thickness, Blitbuffer.COLOR_BLACK)
    end
end

function Painter:paintVerticalLine(bb, box, thickness, dash, stride, side)
    local x = (side == "right") and (box.x + box.w - thickness) or box.x
    if stride then
        local box_y = box.y
        local box_h = box.h
        local color = Blitbuffer.COLOR_BLACK
        for offset = 0, box_h - 1, stride do
            local h = (offset + dash <= box_h) and dash or (box_h - offset)
            bb:paintRect(x, box_y + offset, thickness, h, color)
        end
    else
        bb:paintRect(x, box.y, thickness, box.h, Blitbuffer.COLOR_BLACK)
    end
end

function Painter:paintTo(bb, _x, _y)
    if not self.enabled or self.underline ~= "all_lines" then return end

    local lines = self:getLineBoxes()
    if #lines == 0 then return end

    local thickness = math.max(1, Screen:scaleBySize(self.line_thickness))
    local is_dashed = self.dash_pattern == "normal" or self.dash_pattern == "dense"
    local dash, stride
    if is_dashed then
        local is_dense = self.dash_pattern == "dense"
        dash = is_dense and Screen:scaleBySize(2) or Screen:scaleBySize(6)
        local gap = is_dense and Screen:scaleBySize(2) or Screen:scaleBySize(4)
        stride = dash + gap
    end
    for _, box in ipairs(lines) do
        if self.vertical_enabled or box.h > box.w then
            self:paintVerticalLine(bb, box, thickness, dash, stride, self.vertical_underline_side)
        else
            self:paintLine(bb, box, thickness, dash, stride)
        end
    end
end

return Painter
