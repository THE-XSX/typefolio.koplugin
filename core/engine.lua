-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

local Engine = {}
Engine.__index = Engine

function Engine.new(opts)
    return setmetatable({
        config = assert(opts.config),
        painter_available = assert(opts.painter_available),
        build_tweak_css = assert(opts.build_tweak_css),
        persist = assert(opts.persist),
        apply_css = assert(opts.apply_css),
        apply_painter = assert(opts.apply_painter),
        apply_vertical = opts.apply_vertical,
        refresh = assert(opts.refresh),
        last_css = nil,
    }, Engine)
end

function Engine:apply(value, opts)
    opts = opts or {}
    local config = self.config.normalize(value)
    local css = self.build_tweak_css(config)
    local css_changed = css ~= self.last_css
    local dlg_params = config.tweak_params and config.tweak_params.dialogue_style
    local default_tint_height = self.config.TINT_HEIGHT_DEFAULT or 100
    local cur_tint_height = self.config.normalizeTintHeight
        and self.config.normalizeTintHeight(dlg_params and dlg_params.tint_height)
        or default_tint_height
    local dialogue_tint_painter = config.tweaks and config.tweaks.dialogue_style == true
        and (not dlg_params or dlg_params.tint ~= false)
        and cur_tint_height ~= default_tint_height
        and not (config.vertical_layout and config.vertical_layout.enabled == true)
    local painter_enabled = (config.underline == "all_lines" or dialogue_tint_painter)
        and self.painter_available()

    local persist = opts.persist ~= false
    if persist then self.persist(config) end
    if type(self.apply_vertical) == "function" then
        self.apply_vertical(config, { persist = persist })
    end
    self.apply_css(css, css ~= "", css_changed, persist)
    self.last_css = css
    self.apply_painter(painter_enabled, config)
    self.refresh()

    return {
        config = config,
        css = css,
        css_changed = css_changed,
    }
end

return Engine
