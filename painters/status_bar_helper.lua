-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

-- painters/status_bar_helper.lua
-- Typefolio Shared Status Bar & Header/Footer Helper
-- Owns slot resolution, divider drawing and the whole bar layout so header_painter
-- and footer_painter stay thin wrappers (they used to hold 95% identical bodies,
-- which is how the slot-id vocabularies drifted apart in the first place).
--
-- Blitbuffer note: only paintRect / paintBorder / colorblitFrom* exist. There is no
-- fillRect and no drawRect on a KOReader blitbuffer -- calling them raises, and
-- ReaderView calls paintTo() without pcall, so it takes the whole reader down.
--
-- TextWidget note: paintTo() blits glyph bitmaps and never fills a background, so it
-- can draw straight onto the reader buffer. The old BB8 "mask" dance (alloc + invert +
-- colorblitFromRGB32 per slot) was both broken and ~3 buffer allocs per page turn.

local item_path = debug.getinfo(1, "S").source:sub(2)
local PLUGIN_ROOT = item_path:match("(.*[/\\]typefolio%.koplugin[/\\])")
    or item_path:match("(.*[/\\])painters[/\\]")
    or item_path:match("(.*[/\\])")
    or "plugins/typefolio.koplugin/"

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local TextWidget = require("ui/widget/textwidget")
local Screen = Device.screen
local ModuleLoader = dofile(PLUGIN_ROOT .. "core/module_loader.lua")
local Config = ModuleLoader.load(PLUGIN_ROOT, "core/config.lua")
local TextNodes = ModuleLoader.load(PLUGIN_ROOT, "core/text_nodes.lua")

local rendertext_ok, RenderText = pcall(require, "ui/rendertext")
if not rendertext_ok then RenderText = nil end

local StatusBarHelper = {}
StatusBarHelper.__index = StatusBarHelper

-- Ids saved before the vocabularies were unified. Config.normalize translates these on
-- the way in, so the painter sees a legacy id only when it is handed a config table that
-- never went through normalize. Read from Config rather than re-listed here: a second
-- copy of an alias table is how the vocabularies drifted in the first place.
local SLOT_ALIASES = Config.STATUS_SLOT_ALIASES
local DIVIDER_ALIASES = Config.STATUS_DIVIDER_ALIASES

local DEFAULT_ZH_STRINGS = {
    STATUS_CLOCK_AM = "上午%d:%s",
    STATUS_CLOCK_PM = "下午%d:%s",
    STATUS_PAGE_N = "第 %d 页",
    STATUS_BOOK_FALLBACK = "书籍正文",
    STATUS_CHAPTER_PAGES_LEFT = "本章还剩 %d 页",
    STATUS_CHAPTER_LAST_PAGE = "本章最后一页",
    STATUS_CHAPTER_TIME_LEFT = "本章还剩 %s",
    STATUS_BOOK_TIME_LEFT = "预计 %s 后读完",
    STATUS_BOOK_PAGES_LEFT = "全书还剩 %d 页",
    STATUS_BOOK_ALMOST_DONE = "即将读完",
}

local DEFAULT_EN_STRINGS = {
    STATUS_CLOCK_AM = "%d:%s AM",
    STATUS_CLOCK_PM = "%d:%s PM",
    STATUS_PAGE_N = "Page %d",
    STATUS_BOOK_FALLBACK = "Book",
    STATUS_CHAPTER_PAGES_LEFT = "%d pages left in chapter",
    STATUS_CHAPTER_LAST_PAGE = "Last page of chapter",
    STATUS_CHAPTER_TIME_LEFT = "%s left in chapter",
    STATUS_BOOK_TIME_LEFT = "%s left in book",
    STATUS_BOOK_PAGES_LEFT = "%d pages left",
    STATUS_BOOK_ALMOST_DONE = "Almost finished",
}

local function resolveStatusString(ctx, key)
    if ctx and ctx.tr then
        local ok, translated = pcall(ctx.tr, key)
        if ok and type(translated) == "string" and translated ~= "" and translated ~= key then
            return translated
        end
    end
    local lang = ctx and ctx.lang
    if type(lang) ~= "string" then
        local settings = rawget(_G, "G_reader_settings")
        if settings and type(settings.readSetting) == "function" then
            local ok1, v1 = pcall(settings.readSetting, settings, "typefolio_language")
            if ok1 and type(v1) == "string" and v1 ~= "" and v1 ~= "system" then
                lang = v1
            else
                local ok2, v2 = pcall(settings.readSetting, settings, "language")
                if ok2 and type(v2) == "string" and v2 ~= "" then
                    lang = v2
                end
            end
        end
    end
    if type(lang) == "string" then
        local lowered = lang:lower()
        if lowered == "c" or lowered:sub(1, 2) == "en" then
            return DEFAULT_EN_STRINGS[key] or key
        end
    end
    return DEFAULT_ZH_STRINGS[key] or key
end

function StatusBarHelper.new()
    local self = setmetatable({}, StatusBarHelper)
    self.toc_cache = nil
    self._text_h_cache = {}
    return self
end

function StatusBarHelper.safeCall(fn)
    local ok, res = pcall(fn)
    if ok then return res end
    return nil
end

local function safeCall(fn)
    local ok, res = pcall(fn)
    if ok then return res end
    return nil
end

function StatusBarHelper.canonicalSlot(id)
    if type(id) ~= "string" then return "none" end
    return SLOT_ALIASES[id] or id
end

function StatusBarHelper.canonicalDivider(id)
    if type(id) ~= "string" then return "none" end
    return DIVIDER_ALIASES[id] or id
end

function StatusBarHelper.formatClock(is_12h, ctx)
    if is_12h then
        local hour = tonumber(os.date("%H")) or 0
        local min_str = os.date("%M")
        local is_pm = hour >= 12
        local h12 = hour % 12
        if h12 == 0 then h12 = 12 end
        local fmt = resolveStatusString(ctx, is_pm and "STATUS_CLOCK_PM" or "STATUS_CLOCK_AM")
        return string.format(fmt, h12, min_str)
    else
        return os.date("%H:%M")
    end
end

function StatusBarHelper.getBatteryInfo(ui)
    local cap = nil
    local is_charging = false
    local is_charged = false
    -- Match KOReader's ReaderFooter: getPowerDevice() is the public route, while
    -- Device.powerd keeps this compatible with older devices and the test harness.
    local powerd = safeCall(function() return Device:getPowerDevice() end) or Device.powerd
    if powerd then
        cap = safeCall(function() return powerd:getCapacity() end)
        is_charging = safeCall(function() return powerd:isCharging() end) or false
        is_charged = safeCall(function() return powerd:isCharged() end) or false
    end
    if not cap and ui and ui.battery_capacity then
        cap = ui.battery_capacity
    end
    local percent = tonumber(cap) or 100
    percent = math.max(0, math.min(100, percent))
    local symbol = powerd and safeCall(function()
        return powerd:getBatterySymbol(is_charged, is_charging, percent)
    end)
    -- getBatterySymbol is available in current KOReader, but this is also KOReader's
    -- bundled battery-prefix glyph, so older builds still show an icon instead of
    -- silently falling back to a bare percentage.
    if type(symbol) ~= "string" or symbol == "" then symbol = "" end
    return {
        percent = percent,
        is_charging = is_charging,
        is_charged = is_charged,
        symbol = symbol,
        text = string.format("%s%d%%", symbol, percent),
    }
end

-- Chapter tick positions as 0..1 fractions of the book, for the progress-bar divider.
-- ReaderToc:getTocTicksFlattened() already returns a flat, deduplicated, sorted page
-- list and caches it, so this is one native call on a cache miss and zero afterwards.
function StatusBarHelper:getChapterTicks(ui, total_pages)
    if not ui or not total_pages or total_pages <= 0 then return {} end
    if self.toc_cache and self.toc_cache.total_pages == total_pages then
        return self.toc_cache.ticks
    end

    local ticks = {}
    local toc = ui.toc
    if toc then
        local pages = safeCall(function() return toc:getTocTicksFlattened() end)
        if type(pages) == "table" then
            local last_pct = -1
            for _, page in ipairs(pages) do
                if type(page) == "number" and page > 1 and page <= total_pages then
                    local pct = page / total_pages
                    -- Drop ticks closer than half a percent: on a 1000px bar they
                    -- would land on the same column anyway.
                    if pct - last_pct >= 0.005 then
                        ticks[#ticks + 1] = pct
                        last_pct = pct
                    end
                end
            end
        end
    end

    self.toc_cache = {
        total_pages = total_pages,
        ticks = ticks,
    }
    return ticks
end

function StatusBarHelper.invalidateTocCache(self)
    if self then
        self.toc_cache = nil
        self._text_h_cache = {}
    end
end

-- Pages left in the current chapter. ReaderToc:getChapterPagesLeft returns nil in the
-- last chapter (there is no next chapter to count towards), which is the signal the
-- caller needs to switch to the book-level number.
function StatusBarHelper.getChapterPagesLeft(ui, page_num)
    if not (ui and ui.toc) then return nil end
    local left = safeCall(function() return ui.toc:getChapterPagesLeft(page_num) end)
    if type(left) == "number" and left >= 0 then return left end
    return nil
end

function StatusBarHelper.getBookPagesLeft(ui, page_num, total_pages)
    if ui and ui.document then
        local left = safeCall(function() return ui.document:getTotalPagesLeft(page_num) end)
        if type(left) == "number" and left >= 0 then return left end
    end
    if type(total_pages) == "number" and type(page_num) == "number" and total_pages > page_num then
        return total_pages - page_num
    end
    return nil
end

-- Time estimates come from the statistics plugin, which already knows the reader's
-- real average page time and formats the duration per the user's duration_format.
-- It returns nil when statistics are disabled or no average exists yet.
local function timeForPages(ui, pages)
    if not (ui and ui.statistics and type(pages) == "number" and pages > 0) then return nil end
    local text = safeCall(function() return ui.statistics:getTimeForPages(pages) end)
    if type(text) == "string" and text ~= "" then return text end
    return nil
end

function StatusBarHelper.getChapterRemainingInfo(ui, page_num, ctx)
    local pages_left = StatusBarHelper.getChapterPagesLeft(ui, page_num)
    local time_text = timeForPages(ui, pages_left)

    local formatted
    if time_text then
        formatted = string.format(resolveStatusString(ctx, "STATUS_CHAPTER_TIME_LEFT"), time_text)
    elseif pages_left and pages_left > 0 then
        formatted = string.format(resolveStatusString(ctx, "STATUS_CHAPTER_PAGES_LEFT"), pages_left)
    else
        formatted = resolveStatusString(ctx, "STATUS_CHAPTER_LAST_PAGE")
    end

    return {
        pages_left = pages_left,
        time_text = time_text,
        formatted = formatted,
    }
end

function StatusBarHelper.getBookRemainingInfo(ui, page_num, total_pages, ctx)
    local pages_left = StatusBarHelper.getBookPagesLeft(ui, page_num, total_pages)
    local time_text = timeForPages(ui, pages_left)

    local formatted
    if time_text then
        formatted = string.format(resolveStatusString(ctx, "STATUS_BOOK_TIME_LEFT"), time_text)
    elseif pages_left and pages_left > 0 then
        formatted = string.format(resolveStatusString(ctx, "STATUS_BOOK_PAGES_LEFT"), pages_left)
    else
        formatted = resolveStatusString(ctx, "STATUS_BOOK_ALMOST_DONE")
    end

    return {
        pages_left = pages_left,
        time_text = time_text,
        formatted = formatted,
    }
end

-- Horizontal page margins, in screen pixels, so the bar can line up with the text
-- block. document.configurable.h_page_margins is {left, right} in unscaled units.
function StatusBarHelper.getEffectiveMargins(ui)
    local default_margin = Screen:scaleBySize(20)
    local left_margin, right_margin = default_margin, default_margin
    local configurable = ui and ui.document and ui.document.configurable
    local h_margins = configurable and configurable.h_page_margins
    if type(h_margins) == "table" then
        if type(h_margins[1]) == "number" then
            left_margin = Screen:scaleBySize(h_margins[1])
        end
        if type(h_margins[2]) == "number" then
            right_margin = Screen:scaleBySize(h_margins[2])
        end
    end
    return left_margin, right_margin
end

local function docTitle(ui, fallback)
    if ui and ui.doc_props and type(ui.doc_props.title) == "string" and ui.doc_props.title ~= "" then
        return ui.doc_props.title
    end
    return fallback
end

-- One resolver per canonical slot id. Config.STATUS_SLOTS is the vocabulary;
-- tests/status_bar_spec.lua fails if an id there has no entry here.
local SLOT_RESOLVERS = {
    none = function() return "" end,

    chapter_title = function(ctx)
        local ui = ctx.ui
        if ui and ui.toc then
            local title = safeCall(function() return ui.toc:getTocTitleByPage(ctx.page_num) end)
            if type(title) == "string" and title ~= "" then return title end
        end
        -- Fall back to the cached BookContext chapter before giving up on a title.
        if ctx.book_context then
            local snapshot = safeCall(function()
                return ctx.book_context:snapshot({ chapter = true })
            end)
            local title = snapshot and snapshot.chapter and snapshot.chapter.title
            if type(title) == "string" and title ~= "" then return title end
        end
        return string.format(resolveStatusString(ctx, "STATUS_PAGE_N"), ctx.page_num)
    end,

    book_title = function(ctx)
        return docTitle(ctx.ui, resolveStatusString(ctx, "STATUS_BOOK_FALLBACK"))
    end,

    author = function(ctx)
        local ui = ctx.ui
        if ui and ui.doc_props and type(ui.doc_props.authors) == "string" and ui.doc_props.authors ~= "" then
            return ui.doc_props.authors
        end
        return ""
    end,

    clock = function(ctx) return StatusBarHelper.formatClock(false, ctx) end,

    clock_12h = function(ctx) return StatusBarHelper.formatClock(true, ctx) end,

    battery = function(ctx) return StatusBarHelper.getBatteryInfo(ctx.ui).text end,

    time_battery = function(ctx)
        return string.format("%s · %s",
            StatusBarHelper.formatClock(false, ctx),
            StatusBarHelper.getBatteryInfo(ctx.ui).text)
    end,

    time_battery_icon = function(ctx)
        return string.format("%s %s",
            StatusBarHelper.formatClock(false, ctx),
            StatusBarHelper.getBatteryInfo(ctx.ui).symbol)
    end,

    reading_percent = function(ctx) return string.format("%d%%", ctx.percent) end,

    page_progress = function(ctx)
        return string.format("%d / %d", ctx.page_num, ctx.total_pages)
    end,

    page_progress_compact = function(ctx)
        return string.format("%d/%d", ctx.page_num, ctx.total_pages)
    end,

    page_number = function(ctx)
        return tostring(ctx.page_num)
    end,

    chapter_page_progress_cn = function(ctx)
        local page = ctx.page_num
        local toc = ctx.ui and ctx.ui.toc
        if not toc then return "" end
        local title = safeCall(function() return toc:getTocTitleByPage(page) end) or ""
        local done = safeCall(function() return toc:getChapterPagesDone(page) end)
        local total = safeCall(function() return toc:getChapterPageCount(page) end)
        if type(done) ~= "number" or type(total) ~= "number" or total < 1 then
            return title ~= "" and title or tostring(page)
        end
        local current = math.max(1, math.min(done + 1, total))
        if title == "" then
            return string.format("%d 之 %d", current, total)
        end
        return string.format("%s · %d 之 %d", title, current, total)
    end,

    progress_combo = function(ctx)
        return string.format("%d%% · %d/%d", ctx.percent, ctx.page_num, ctx.total_pages)
    end,

    time_left_chapter = function(ctx)
        return StatusBarHelper.getChapterRemainingInfo(ctx.ui, ctx.page_num, ctx).formatted
    end,

    time_left_book = function(ctx)
        return StatusBarHelper.getBookRemainingInfo(ctx.ui, ctx.page_num, ctx.total_pages, ctx).formatted
    end,

    book_title_page_progress_cn = function(ctx)
        return string.format("%s · %d 之 %d",
            docTitle(ctx.ui, resolveStatusString(ctx, "STATUS_BOOK_FALLBACK")),
            ctx.page_num, ctx.total_pages)
    end,

    custom_text = function(ctx) return ctx.custom_text or "" end,
}

StatusBarHelper.SLOT_RESOLVERS = SLOT_RESOLVERS

function StatusBarHelper.resolveSlotText(slot_type, ctx)
    local id = StatusBarHelper.canonicalSlot(slot_type)
    local resolver = SLOT_RESOLVERS[id]
    if not resolver then return "" end

    local page_num = ctx.page_num or 1
    local total_pages = math.max(1, ctx.total_pages or 1)
    local resolved = {
        ui = ctx.ui,
        page_num = page_num,
        total_pages = total_pages,
        book_context = ctx.book_context,
        custom_text = ctx.custom_text or "",
        tr = ctx.tr,
        lang = ctx.lang,
        percent = math.max(0, math.min(100, math.floor((page_num / total_pages) * 100))),
    }

    local text = resolver(resolved)
    return type(text) == "string" and text or ""
end

-- Builds a TextWidget that truncates natively at max_width (one measure pass in C
-- instead of one TextWidget per popped character). Caller must :free() it.
local function makeTextWidget(text, face, bold, max_w)
    return TextWidget:new{
        text = text,
        face = face,
        bold = bold,
        max_width = max_w,
        truncate_with_ellipsis = true,
    }
end

StatusBarHelper.makeTextWidget = makeTextWidget

function StatusBarHelper.paintText(bb, text, x, y, max_w, align, face, bold)
    if not text or text == "" or not max_w or max_w <= 0 then return 0 end

    local widget = makeTextWidget(text, face, bold, max_w)
    local size = widget:getSize()
    local draw_x = x
    if align == "center" then
        draw_x = x + math.floor((max_w - size.w) / 2)
    elseif align == "right" then
        draw_x = x + max_w - size.w
    end

    -- Straight onto the reader buffer: TextWidget only blits glyph coverage, it does
    -- not paint a background, so nothing behind the text gets erased.
    widget:paintTo(bb, draw_x, y)
    local height = size.h
    widget:free()
    return height
end

local function paintDots(bb, x, y, width, gap, size)
    for px = x, x + width - size, gap do
        bb:paintRect(px, y, size, size, Blitbuffer.COLOR_BLACK)
    end
end

-- One painter per canonical divider id, keyed the same way as Config.STATUS_DIVIDERS.
local DIVIDER_PAINTERS = {
    none = function() end,

    solid = function(bb, o)
        bb:paintRect(o.x, o.y, o.width, o.thickness, Blitbuffer.COLOR_BLACK)
    end,

    dashed = function(bb, o)
        local dash_len = Screen:scaleBySize(6)
        local gap_len = Screen:scaleBySize(4)
        local cur_x = o.x
        local right = o.x + o.width
        while cur_x < right do
            local draw_len = math.min(dash_len, right - cur_x)
            bb:paintRect(cur_x, o.y, draw_len, o.thickness, Blitbuffer.COLOR_BLACK)
            cur_x = cur_x + dash_len + gap_len
        end
    end,

    dots_small = function(bb, o)
        paintDots(bb, o.x, o.y, o.width, Screen:scaleBySize(4), o.thickness)
    end,

    progress_bar = function(bb, o)
        local bar_h = math.max(1, o.thickness)
        -- Dotted background track.
        paintDots(bb, o.x, o.y, o.width, Screen:scaleBySize(3), 1)

        local pct = math.max(0, math.min(1, o.progress or 0))
        local active_w = math.floor(o.width * pct)
        if active_w > 0 then
            bb:paintRect(o.x, o.y, active_w, bar_h, Blitbuffer.COLOR_BLACK)
        end

        if type(o.chapter_ticks) == "table" and #o.chapter_ticks > 0 then
            local tick_h = bar_h + Screen:scaleBySize(3)
            local tick_y = math.max(0, o.y - 1)
            for _, tick_pct in ipairs(o.chapter_ticks) do
                if tick_pct > 0.01 and tick_pct < 0.99 then
                    local tick_x = o.x + math.floor(o.width * tick_pct)
                    bb:paintRect(tick_x, tick_y, 1, tick_h, Blitbuffer.COLOR_BLACK)
                end
            end
        end
    end,
}

StatusBarHelper.DIVIDER_PAINTERS = DIVIDER_PAINTERS

function StatusBarHelper.paintDivider(bb, divider_type, x, y, width, thickness, progress, chapter_ticks)
    local id = StatusBarHelper.canonicalDivider(divider_type)
    if id == "none" or not width or width <= 0 then return end
    local painter = DIVIDER_PAINTERS[id]
    if not painter then return end

    painter(bb, {
        x = x,
        y = y,
        width = width,
        thickness = math.max(1, thickness or 1),
        progress = progress,
        chapter_ticks = chapter_ticks,
    })
end

-- Vertical-mode side bars ----------------------------------------------------
-- In vertical typesetting the running header moves to the right page edge and
-- the footer to the left edge. Text is drawn upright top-to-bottom, reusing the
-- same slot/divider vocabularies as the horizontal bars; the first configured
-- slot ("left") anchors at the top of the edge, "center" centers, "right"
-- anchors at the bottom (or they split the edge evenly when several are active).

local function paintVerticalDots(bb, x, y, height, gap, dot_h, dot_w)
    dot_w = dot_w or dot_h
    for py = y, y + height - dot_h, gap do
        bb:paintRect(x, py, dot_w, dot_h, Blitbuffer.COLOR_BLACK)
    end
end

local function paintVerticalDivider(bb, style, x, y, height, thickness, progress, chapter_ticks)
    if style == "none" or not height or height <= 0 then return end
    thickness = math.max(1, thickness or 1)
    if style == "solid" then
        bb:paintRect(x, y, thickness, height, Blitbuffer.COLOR_BLACK)
    elseif style == "dashed" then
        local dash_len = Screen:scaleBySize(6)
        local gap_len = Screen:scaleBySize(4)
        local cur_y = y
        local bottom = y + height
        while cur_y < bottom do
            local draw_len = math.min(dash_len, bottom - cur_y)
            bb:paintRect(x, cur_y, thickness, draw_len, Blitbuffer.COLOR_BLACK)
            cur_y = cur_y + dash_len + gap_len
        end
    elseif style == "dots_small" then
        local dot = math.max(1, math.min(thickness, Screen:scaleBySize(2)))
        paintVerticalDots(bb, x + math.floor((thickness - dot) / 2), y, height,
            Screen:scaleBySize(4), dot, dot)
    elseif style == "progress_bar" then
        local bar_w = math.max(1, thickness)
        paintVerticalDots(bb, x, y, height, Screen:scaleBySize(3), 1, bar_w)
        local pct = math.max(0, math.min(1, progress or 0))
        local active_h = math.floor(height * pct)
        if active_h > 0 then
            bb:paintRect(x, y, bar_w, active_h, Blitbuffer.COLOR_BLACK)
        end
        if type(chapter_ticks) == "table" and #chapter_ticks > 0 then
            local tick_extra = Screen:scaleBySize(3)
            for _, tick_pct in ipairs(chapter_ticks) do
                if tick_pct > 0.01 and tick_pct < 0.99 then
                    local tick_y = y + math.floor(height * tick_pct)
                    bb:paintRect(x - 1, tick_y, bar_w + tick_extra, 1, Blitbuffer.COLOR_BLACK)
                end
            end
        end
    end
end

function StatusBarHelper:paintVerticalBar(bb, opts)
    local cfg = opts.config or {}
    local ui = opts.ui
    local page_num = opts.page_num or 1
    local page_count = math.max(1, opts.page_count or 1)
    local side = (opts.side == "left") and "left" or "right"
    local role = (opts.role == "footer") and "footer" or "header"
    if not RenderText then return end

    local font_size = cfg.font_size or (role == "footer" and 12 or 13)
    local face = Font:getFace("cfont", font_size)
    if not face then return end
    local metrics = Config.statusBarSideMetrics({
        enabled = true,
        font_size = font_size,
        top_offset = cfg.top_offset,
        bottom_offset = cfg.bottom_offset,
        divider_style = cfg.divider_style,
        divider_position = cfg.divider_position,
        divider_thickness = cfg.divider_thickness,
        padding_top = cfg.padding_top,
        padding_bottom = cfg.padding_bottom,
    }, role, function(value) return Screen:scaleBySize(value) end)
    if not metrics then return end

    local screen_w, screen_h = Screen:getWidth(), Screen:getHeight()
    local col_x
    if side == "left" then
        col_x = metrics.offset
    else
        col_x = screen_w - metrics.offset - metrics.col_w
    end

    local ctx = {
        ui = ui,
        page_num = page_num,
        total_pages = page_count,
        book_context = opts.book_context,
        custom_text = cfg.custom_text or "",
        tr = opts.tr,
        lang = opts.lang,
    }
    local texts = {
        left = StatusBarHelper.resolveSlotText(cfg.left, ctx),
        center = StatusBarHelper.resolveSlotText(cfg.center, ctx),
        right = StatusBarHelper.resolveSlotText(cfg.right, ctx),
    }
    local bold = cfg.font_bold == true
    local edge_pad = Screen:scaleBySize(cfg.margin_inset and 16 or 12)
    local span_top = edge_pad
    local span_bottom = screen_h - edge_pad
    local span_h = math.max(metrics.char_step, span_bottom - span_top)

    local active = {}
    for _, key in ipairs({ "left", "center", "right" }) do
        if texts[key] ~= "" then active[#active + 1] = key end
    end

    local baseline_offset = math.floor((metrics.char_step + metrics.face_px * 0.72) / 2)
    pcall(function()
        for idx, key in ipairs(active) do
            local region_top = span_top + math.floor((idx - 1) * span_h / #active)
            local region_bottom = (idx == #active) and span_bottom
                or (span_top + math.floor(idx * span_h / #active))
            local region_h = math.max(metrics.char_step, region_bottom - region_top)
            local chars = TextNodes.utf8Chars(texts[key])
            local max_chars = math.max(1, math.floor(region_h / metrics.char_step))
            if #chars > max_chars then
                if max_chars <= 1 then
                    chars = { { char = "…" } }
                else
                    local cut = {}
                    for i = 1, max_chars - 1 do cut[i] = chars[i] end
                    cut[max_chars] = { char = "…" }
                    chars = cut
                end
            end
            local text_h = #chars * metrics.char_step
            local y
            if key == "left" then
                y = region_top
            elseif key == "right" then
                y = region_bottom - text_h
            else
                y = region_top + math.max(0, math.floor((region_h - text_h) / 2))
            end
            for i, entry in ipairs(chars) do
                local display_ch, is_corner = TextNodes.toVerticalChar(entry.char)
                local size = RenderText:sizeUtf8Text(0, metrics.col_w * 2, face, display_ch, false, bold)
                local gw = (type(size) == "table" and type(size.x) == "number") and size.x or metrics.col_w
                local draw_x = col_x + math.floor((metrics.col_w - gw) / 2)
                local draw_y = y + (i - 1) * metrics.char_step + baseline_offset
                if is_corner then
                    draw_x = col_x + math.floor(metrics.col_w * 0.36)
                    draw_y = math.floor(draw_y - metrics.char_step * 0.26)
                end
                RenderText:renderUtf8Text(bb, draw_x, draw_y, face, display_ch, false, bold, Blitbuffer.COLOR_BLACK)
            end
        end

        local divider_style = StatusBarHelper.canonicalDivider(cfg.divider_style or "none")
        if divider_style ~= "none" then
            local thickness = math.max(1, Screen:scaleBySize(cfg.divider_thickness or 1))
            local gap = Screen:scaleBySize(((role == "footer") and cfg.padding_top or cfg.padding_bottom) or 6)
            local outer_side = (role == "header" and cfg.divider_position == "above")
                or (role == "footer" and cfg.divider_position == "below")
            local divider_x
            if side == "right" then
                divider_x = outer_side and (col_x + metrics.col_w + gap) or (col_x - gap - thickness)
            else
                divider_x = outer_side and (col_x - gap - thickness) or (col_x + metrics.col_w + gap)
            end
            local chapter_ticks = nil
            if divider_style == "progress_bar" and cfg.chapter_ticks ~= false then
                chapter_ticks = self:getChapterTicks(ui, page_count)
            end
            paintVerticalDivider(bb, divider_style, divider_x, span_top, span_h, thickness,
                page_num / page_count, chapter_ticks)
        end
    end)
end

-- Shared layout for both bars. opts.position is "top" or "bottom" (or opts.side
-- is "left"/"right" in vertical typesetting); everything else comes from the
-- normalized custom_header / custom_footer config table.
--
-- Per page turn this costs: 3 TextWidget builds (one per non-empty slot, each
-- truncating natively), 3 paintTo blits, and one divider pass. No intermediate
-- buffers are allocated.
function StatusBarHelper:paintBar(bb, opts)
    if opts.side == "left" or opts.side == "right" then
        return self:paintVerticalBar(bb, opts)
    end
    local cfg = opts.config or {}
    local ui = opts.ui
    local page_num = opts.page_num or 1
    local page_count = math.max(1, opts.page_count or 1)

    -- Raw point size, not a scaled one: Font:getFace() calls Screen:scaleBySize() on its
    -- size argument itself. Pre-scaling it scaled twice -- ~1.8x each on a 300 DPI panel,
    -- so a configured 12 became roughly 38 device px -- which is why the bar collided with
    -- the body text and why the slot budgets truncated far earlier than the layout meant
    -- them to. KOReader's own footer passes its text_font_size the same way, unscaled.
    local font_size = cfg.font_size or 12
    local face = Font:getFace("cfont", font_size)
    if not face then return end
    local bold = cfg.font_bold == true

    local h_margin = Screen:scaleBySize(16)
    if cfg.margin_inset ~= false then
        local left_m, right_m = StatusBarHelper.getEffectiveMargins(ui)
        h_margin = math.max(Screen:scaleBySize(12), math.min(left_m, right_m))
    end

    local screen_w = Screen:getWidth()
    local usable_w = screen_w - 2 * h_margin
    if usable_w <= 0 then return end

    local ctx = {
        ui = ui,
        page_num = page_num,
        total_pages = page_count,
        book_context = opts.book_context,
        custom_text = cfg.custom_text or "",
        tr = opts.tr,
        lang = opts.lang,
    }

    local left_text = StatusBarHelper.resolveSlotText(cfg.left, ctx)
    local center_text = StatusBarHelper.resolveSlotText(cfg.center, ctx)
    local right_text = StatusBarHelper.resolveSlotText(cfg.right, ctx)

    -- Build each active slot's TextWidget at most once during width probing, then
    -- reuse that exact widget directly whenever it fits inside its final budget
    -- (rebuilding with max_width only for a slot that actually needs ellipsis truncation).
    local slot_widgets = {}
    local function measureSlot(slot_key, text)
        if not text or text == "" then return 0 end
        local widget = makeTextWidget(text, face, bold, usable_w)
        local size = widget:getSize()
        slot_widgets[slot_key] = { widget = widget, w = size.w, h = size.h }
        return size.w
    end

    local function freeSlot(slot_key)
        local entry = slot_widgets[slot_key]
        if entry and entry.widget then
            entry.widget:free()
            entry.widget = nil
        end
    end

    local function paintSlot(slot_key, text, x, y, max_w, align)
        local entry = slot_widgets[slot_key]
        if not text or text == "" or not max_w or max_w <= 0 then
            freeSlot(slot_key)
            return
        end
        if entry and entry.widget then
            if entry.w <= max_w then
                local draw_x = x
                if align == "center" then
                    draw_x = x + math.floor((max_w - entry.w) / 2)
                elseif align == "right" then
                    draw_x = x + max_w - entry.w
                end
                entry.widget:paintTo(bb, draw_x, y)
                freeSlot(slot_key)
                return
            end
            freeSlot(slot_key)
        end
        StatusBarHelper.paintText(bb, text, x, y, max_w, align, face, bold)
    end

    -- Flexible horizontal slot allocation: give short slots only what they need so
    -- long titles do not truncate prematurely, while keeping the center column
    -- visually centered on the bar and preventing any slot overlap.
    local gap = Screen:scaleBySize(12)
    local left_max_w, center_max_w, right_max_w = 0, 0, 0
    local center_x = h_margin

    if center_text == "" then
        if left_text ~= "" and right_text == "" then
            left_max_w = usable_w
        elseif left_text == "" and right_text ~= "" then
            right_max_w = usable_w
        elseif left_text ~= "" and right_text ~= "" then
            local avail = math.max(0, usable_w - gap)
            local lw = measureSlot("left", left_text)
            local rw = measureSlot("right", right_text)
            if lw + rw <= avail then
                left_max_w = lw
                right_max_w = rw
            else
                local half = math.floor(avail / 2)
                if rw <= half then
                    right_max_w = rw
                    left_max_w = math.max(0, avail - right_max_w)
                elseif lw <= half then
                    left_max_w = lw
                    right_max_w = math.max(0, avail - left_max_w)
                else
                    left_max_w = half
                    right_max_w = avail - half
                end
            end
        end
    else
        if left_text == "" and right_text == "" then
            center_max_w = usable_w
            center_x = h_margin
        else
            local cw = measureSlot("center", center_text)
            local lw = measureSlot("left", left_text)
            local rw = measureSlot("right", right_text)
            local max_side = math.max(lw, rw)
            local base_center_cap = math.floor(usable_w * 0.44)
            local elastic_center_cap = math.min(usable_w - 2 * gap, usable_w - 2 * (max_side + gap))
            local center_cap = math.max(base_center_cap, elastic_center_cap)
            center_max_w = math.max(0, math.min(cw, center_cap))
            center_x = h_margin + math.floor((usable_w - center_max_w) / 2)
            left_max_w = math.max(0, (center_x - gap) - h_margin)
            right_max_w = math.max(0, (h_margin + usable_w) - (center_x + center_max_w + gap))
        end
    end

    -- Text height comes from the widget, not from the font size, and is cached per
    -- (font_size, bold) so page turns do not rebuild a throwaway probe widget.
    self._text_h_cache = self._text_h_cache or {}
    local cache_key = tostring(font_size) .. ":" .. (bold and "1" or "0")
    local text_h = self._text_h_cache[cache_key]
    if not text_h then
        local sample_entry = slot_widgets.left or slot_widgets.center or slot_widgets.right
        if sample_entry and sample_entry.h and sample_entry.h > 0 then
            text_h = sample_entry.h
        else
            local probe = makeTextWidget("Ag", face, bold, usable_w)
            text_h = probe:getSize().h
            probe:free()
        end
        self._text_h_cache[cache_key] = text_h
    end

    local text_y
    if opts.position == "bottom" then
        local bottom_offset = Screen:scaleBySize(cfg.bottom_offset or 12)
        text_y = Screen:getHeight() - bottom_offset - text_h
    else
        text_y = Screen:scaleBySize(cfg.top_offset or 12)
    end
    if text_y < 0 then text_y = 0 end

    local left_x = h_margin
    local right_x = h_margin + usable_w - right_max_w

    -- Optional: place a right-slot value (for example the page number) on the
    -- chapter-title line instead of the running-header line on chapter starts.
    local right_y = text_y
    if opts.position == "top" and cfg.page_number_title_line then
        local snapshot = safeCall(function()
            return opts.book_context and opts.book_context:snapshot({ chapter = true })
        end)
        if snapshot and snapshot.chapter and snapshot.chapter.is_start then
            right_y = text_y + Screen:scaleBySize(50)
        end
    end

    paintSlot("left", left_text, left_x, text_y, left_max_w, "left")
    paintSlot("center", center_text, center_x, text_y, center_max_w, "center")
    paintSlot("right", right_text, right_x, right_y, right_max_w, "right")

    local divider_style = StatusBarHelper.canonicalDivider(cfg.divider_style or "none")
    if divider_style ~= "none" then
        local thickness = math.max(1, Screen:scaleBySize(cfg.divider_thickness or 1))
        local divider_y
        local divider_position = cfg.divider_position or "auto"
        if divider_position == "below" then
            divider_y = text_y + text_h + Screen:scaleBySize(
                opts.position == "bottom" and (cfg.padding_top or 6)
                    or (cfg.padding_bottom or 6))
        elseif divider_position == "above" then
            divider_y = text_y - Screen:scaleBySize(
                opts.position == "bottom" and (cfg.padding_top or 6)
                    or (cfg.padding_bottom or 6)) - thickness
        elseif opts.position == "bottom" then
            divider_y = text_y - Screen:scaleBySize(cfg.padding_top or 6) - thickness
        else
            divider_y = text_y + text_h + Screen:scaleBySize(cfg.padding_bottom or 6)
        end
        if divider_y < 0 then divider_y = 0 end

        local chapter_ticks = nil
        if divider_style == "progress_bar" and cfg.chapter_ticks ~= false then
            chapter_ticks = self:getChapterTicks(ui, page_count)
        end

        StatusBarHelper.paintDivider(
            bb,
            divider_style,
            h_margin,
            divider_y,
            usable_w,
            thickness,
            page_num / page_count,
            chapter_ticks
        )
    end
end

-- Kept for the spec: the vocabularies the painter answers to must equal the ones
-- Config can persist, or a menu entry silently paints nothing.
function StatusBarHelper.knownSlots()
    return Config.STATUS_SLOTS
end

function StatusBarHelper.knownDividers()
    return Config.STATUS_DIVIDERS
end

return StatusBarHelper
