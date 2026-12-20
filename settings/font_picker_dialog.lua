-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

-- settings/font_picker_dialog.lua
-- Paginated modal font picker dialog that renders each available font name
-- using its own typeface (lazily loaded for the visible page only).

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local Button = require("ui/widget/button")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local RightContainer = require("ui/widget/container/rightcontainer")
local CheckMark = require("ui/widget/checkmark")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local LineWidget = require("ui/widget/linewidget")
local TextWidget = require("ui/widget/textwidget")
local TitleBar = require("ui/widget/titlebar")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")

local Screen = Device.screen

local function isMirroredUI()
    local ok_bd, BD = pcall(require, "ui/bidi")
    return ok_bd and BD and type(BD.mirroredUILayout) == "function" and BD.mirroredUILayout() or false
end

local function loadCre()
    local ok_cre, cre = pcall(require, "libs/libkoreader-cre")
    if ok_cre and cre then return cre end
    return nil
end

local function resolvePreviewFace(entry, font_pt, default_face, cache, cre)
    if not entry or not entry.use_own_font or type(entry.face) ~= "string" or entry.face == "" then
        return default_face
    end
    local cached = cache[entry.face]
    if cached ~= nil then
        return cached or default_face
    end

    local file, idx
    if cre and type(cre.getFontFaceFilenameAndFaceIndex) == "function" then
        local ok_f, f, i = pcall(cre.getFontFaceFilenameAndFaceIndex, entry.face)
        if not ok_f or type(f) ~= "string" or f == "" then
            ok_f, f, i = pcall(cre.getFontFaceFilenameAndFaceIndex, entry.face, false, false)
        end
        if ok_f and type(f) == "string" and f ~= "" then
            file, idx = f, tonumber(i) or 0
        end
    end

    local loaded = false
    if file then
        local ok_face, face_obj = pcall(function()
            return Font:getFace(file, font_pt, idx)
        end)
        if ok_face and type(face_obj) == "table" then
            loaded = face_obj
        end
    end

    cache[entry.face] = loaded
    return loaded or default_face
end

local FontPickerRow = InputContainer:extend{
    entry = nil,
    width = 0,
    height = 0,
    pad_h = 0,
    check_w = 0,
    face = nil,
    check_face = nil,
    on_select = nil,
}

function FontPickerRow:init()
    local entry = self.entry or {}
    local enabled = entry.enabled ~= false
    local label_w = math.max(1, self.width - self.pad_h * 2 - self.check_w)
    local fgcolor = enabled and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY

    local text_widget = TextWidget:new{
        text = entry.label or "",
        face = self.face,
        max_width = label_w,
        fgcolor = fgcolor,
    }
    local left = LeftContainer:new{
        dimen = Geom:new{ w = label_w, h = self.height },
        text_widget,
    }

    local is_selected = enabled and entry.is_selected == true
    local check = CheckMark:new{
        checkable = is_selected,
        checked = is_selected,
        face = self.check_face,
    }
    local right = RightContainer:new{
        dimen = Geom:new{ w = self.check_w, h = self.height },
        check,
    }

    self[1] = HorizontalGroup:new{
        align = "center",
        HorizontalSpan:new{ width = self.pad_h },
        left,
        right,
        HorizontalSpan:new{ width = self.pad_h },
    }
    self.dimen = Geom:new{ w = self.width, h = self.height }

    if enabled and type(self.on_select) == "function" then
        self.ges_events = {
            Tap = {
                GestureRange:new{
                    ges = "tap",
                    range = function() return self.dimen end,
                },
            },
        }
    end
end

function FontPickerRow:paintTo(bb, x, y)
    self.dimen.x = x
    self.dimen.y = y
    InputContainer.paintTo(self, bb, x, y)
end

function FontPickerRow:onTap()
    if self.entry and self.entry.enabled ~= false and type(self.on_select) == "function" then
        self.on_select(self.entry)
    end
    return true
end

local FontPickerDialog = InputContainer:extend{
    title = "",
    items = nil,
    on_select = nil,
    modal = true,
    covers_fullscreen = false,
}

function FontPickerDialog:init()
    self.items = self.items or {}
    self._closed = false
    self._face_cache = {}
    self._cre = loadCre()

    local screen_w = Screen:getWidth()
    local screen_h = Screen:getHeight()
    local width_ratio = (screen_w > screen_h) and 0.65 or 0.88
    self.dialog_w = math.floor(screen_w * width_ratio)
    self.border_size = Size.border.window
    self.inner_w = self.dialog_w - self.border_size * 2
    self.row_h = Screen:scaleBySize(56)
    self.row_pad_h = Size.padding.large
    self.check_w = Screen:scaleBySize(38)
    self.divider_h = Size.line.thin
    self.strong_divider_h = Size.line.medium
    self.footer_h = Screen:scaleBySize(58)

    -- Font:getFace() calls Screen:scaleBySize() internally, so pass logical size.
    self.font_pt = 21
    local ok_df, df = pcall(function() return Font:getFace("cfont", self.font_pt) end)
    self.default_face = (ok_df and type(df) == "table") and df or Font:getFace("smallinfofont")
    self.check_face = Font:getFace("smallinfofont")
    self.page_face = Font:getFace("smallinfofont")

    self.title_bar = TitleBar:new{
        width = self.inner_w,
        align = "center",
        title = self.title,
        with_bottom_line = true,
        close_callback = function()
            self:onClose()
        end,
        show_parent = self,
    }

    local title_h = self.title_bar:getSize().h
    local max_body_h = math.floor(screen_h * 0.82) - title_h - self.footer_h - self.border_size * 2
    local slot_h = self.row_h + self.divider_h
    self.per_page = math.max(4, math.min(10, math.floor(max_body_h / slot_h)))
    self.page_count = math.max(1, math.ceil(#self.items / self.per_page))
    self.page = self:_findSelectedPage()

    self.dialog_frame = FrameContainer:new{
        bordersize = self.border_size,
        radius = Size.radius.window,
        padding = 0,
        margin = 0,
        background = Blitbuffer.COLOR_WHITE,
    }

    self[1] = CenterContainer:new{
        dimen = Screen:getSize(),
        self.dialog_frame,
    }

    self.ges_events = {
        TapClose = {
            GestureRange:new{
                ges = "tap",
                range = Geom:new{ x = 0, y = 0, w = screen_w, h = screen_h },
            },
        },
        Swipe = {
            GestureRange:new{
                ges = "swipe",
                range = function() return self.dialog_frame.dimen end,
            },
        },
    }

    if Device:hasKeys() and Device.input and Device.input.group then
        local g = Device.input.group
        self.key_events = {}
        if g.Back then
            self.key_events.Close = { { g.Back } }
        end
        if g.PgFwd then
            self.key_events.NextPage = { { g.PgFwd } }
        end
        if g.PgBack then
            self.key_events.PrevPage = { { g.PgBack } }
        end
    end

    self:_rebuildPage()
end

function FontPickerDialog:_findSelectedPage()
    for i, entry in ipairs(self.items) do
        if entry.enabled ~= false and entry.is_selected == true then
            return math.floor((i - 1) / self.per_page) + 1
        end
    end
    return 1
end

function FontPickerDialog:_buildPaginationBar()
    local mirrored = isMirroredUI()
    local prev_icon = mirrored and "chevron.right" or "chevron.left"
    local next_icon = mirrored and "chevron.left" or "chevron.right"

    local prev_btn = Button:new{
        icon = prev_icon,
        bordersize = 0,
        enabled = self.page > 1,
        padding = Size.padding.default,
        show_parent = self,
        callback = function()
            self:goToPage(self.page - 1)
        end,
    }
    local page_text = TextWidget:new{
        text = string.format("%d / %d", self.page, self.page_count),
        face = self.page_face,
        fgcolor = Blitbuffer.COLOR_BLACK,
    }
    local next_btn = Button:new{
        icon = next_icon,
        bordersize = 0,
        enabled = self.page < self.page_count,
        padding = Size.padding.default,
        show_parent = self,
        callback = function()
            self:goToPage(self.page + 1)
        end,
    }

    return CenterContainer:new{
        dimen = Geom:new{ w = self.inner_w, h = self.footer_h },
        HorizontalGroup:new{
            align = "center",
            prev_btn,
            HorizontalSpan:new{ width = Screen:scaleBySize(28) },
            page_text,
            HorizontalSpan:new{ width = Screen:scaleBySize(28) },
            next_btn,
        },
    }
end

function FontPickerDialog:_rebuildPage()
    local body = VerticalGroup:new{
        align = "left",
        self.title_bar,
    }

    local start_idx = (self.page - 1) * self.per_page + 1
    local end_idx = math.min(#self.items, start_idx + self.per_page - 1)
    local rendered = 0

    for i = start_idx, end_idx do
        local entry = self.items[i]
        local face = resolvePreviewFace(entry, self.font_pt, self.default_face, self._face_cache, self._cre)
        table.insert(body, FontPickerRow:new{
            entry = entry,
            width = self.inner_w,
            height = self.row_h,
            pad_h = self.row_pad_h,
            check_w = self.check_w,
            face = face,
            check_face = self.check_face,
            on_select = function(selected_entry)
                self:_selectEntry(selected_entry)
            end,
        })
        rendered = rendered + 1

        if i < end_idx then
            local div_h = entry.separator and self.strong_divider_h or self.divider_h
            local div_bg = entry.separator and Blitbuffer.COLOR_DARK_GRAY or Blitbuffer.COLOR_LIGHT_GRAY
            table.insert(body, LineWidget:new{
                dimen = Geom:new{ w = self.inner_w, h = div_h },
                background = div_bg,
            })
        end
    end

    -- Keep dialog height stable across pages so footer controls never jump.
    if self.page_count > 1 and rendered < self.per_page then
        local missing = self.per_page - rendered
        local filler_h = missing * self.row_h + missing * self.divider_h
        if self.page > 1 and self.items[1] and self.items[1].separator then
            filler_h = filler_h + (self.strong_divider_h - self.divider_h)
        end
        table.insert(body, VerticalSpan:new{ width = filler_h })
    end

    table.insert(body, LineWidget:new{
        dimen = Geom:new{ w = self.inner_w, h = self.strong_divider_h },
        background = Blitbuffer.COLOR_DARK_GRAY,
    })
    table.insert(body, self:_buildPaginationBar())

    self.dialog_frame[1] = body
end

function FontPickerDialog:_selectEntry(entry)
    if self._closed then return end
    self._closed = true
    local on_select = self.on_select
    UIManager:close(self)
    if type(on_select) == "function" then
        on_select(entry)
    end
end

function FontPickerDialog:goToPage(target_page)
    if self._closed then return false end
    local clamped = math.max(1, math.min(self.page_count, target_page))
    if clamped == self.page then return false end
    local prev_dimen = self.dialog_frame and self.dialog_frame.dimen and self.dialog_frame.dimen:copy()
    self.page = clamped
    self:_rebuildPage()
    UIManager:setDirty(self, function()
        return "ui", prev_dimen or self.dialog_frame.dimen
    end)
    return true
end

function FontPickerDialog:onNextPage()
    return self:goToPage(self.page + 1)
end

function FontPickerDialog:onPrevPage()
    return self:goToPage(self.page - 1)
end

function FontPickerDialog:onSwipe(arg, ges)
    if self.page_count <= 1 or not ges or not ges.direction then
        return false
    end
    if ges.direction == "west" then
        self:goToPage(self.page + 1)
        return true
    elseif ges.direction == "east" then
        self:goToPage(self.page - 1)
        return true
    end
    return false
end

function FontPickerDialog:onTapClose(arg, ges)
    if ges and ges.pos and self.dialog_frame and self.dialog_frame.dimen
            and ges.pos:notIntersectWith(self.dialog_frame.dimen) then
        self:onClose()
        return true
    end
    return false
end

function FontPickerDialog:onClose()
    if self._closed then return true end
    self._closed = true
    UIManager:close(self)
    return true
end

function FontPickerDialog:onShow()
    UIManager:setDirty(self, function()
        return "ui", self.dialog_frame.dimen
    end)
    return true
end

function FontPickerDialog:onCloseWidget()
    self._face_cache = {}
    UIManager:setDirty(nil, function()
        return "ui", self.dialog_frame.dimen
    end)
end

return FontPickerDialog
