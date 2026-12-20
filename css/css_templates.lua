-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

-- css_templates.lua
-- 集中管理自定义排版与下划线的 CSS 规则模板

local item_path = debug.getinfo(1, "S").source:sub(2)
local PLUGIN_ROOT = item_path:match("(.*[/\\]typefolio%.koplugin[/\\])")
    or item_path:match("^(.*)css[/\\]") or item_path:match("(.*[/\\])")
    or "plugins/typefolio.koplugin/"
local ModuleLoader = dofile(PLUGIN_ROOT .. "core/module_loader.lua")
local Config = ModuleLoader.load(PLUGIN_ROOT, "core/config.lua")

local CSSTemplates = {}

-- 高级排版特效库
-- 每个特效是 function(params) -> css；params 缺省时由各自的 defaults 兜底。
CSSTemplates.tweak_defaults = {
    body_color = { font_color = "default", include_headings = false },
    dialogue_style = {
        tint = true, tint_level = "light", tint_color = "gray", tint_height = 100,
        font_color = "default", bold = false, italic = false, font_family = "",
    },
    header_border = { border = "both", line_style = "solid", thickness = 1, centered = true,
        include_centered = true, bold = false, title_size = "keep", title_spacing = "keep" },
    chapter_pagebreak = { include_centered = true },
    paragraph_spacing = { gap = 0.45 },
    first_line_indent = { indent = "keep" },
    text_align = { align = "keep" },
    blockquote_box = { bar = 5, tint = "light", italic = true },
    drop_caps = { scale = 2.1, bold = true },
}

-- 参数取值域，菜单与模板共用一份，避免两处各写各的
CSSTemplates.tweak_options = {
    tint_level = { "light", "medium", "strong" },
    tint_color = Config.TINT_COLOR_IDS,
    font_color = Config.FONT_COLOR_IDS,
    line_style = { "solid", "dashed", "dotted" },
    border = { "both", "bottom", "top", "left", "none" },
    tint = { "none", "light", "medium" },
    indent = { "keep", "none", "1em", "2em" },
    align = { "keep", "left", "justify" },
    title_size = { "keep", "1.0", "1.1", "1.2", "1.3", "1.4" },
    title_spacing = { "keep", "compact", "normal", "airy" },
}

local TINT_COLORS = { none = nil, light = "#e0e0e0", medium = "#c8c8c8" }

-- Calibre-converted EPUBs often carry no heading tags at all and mark chapter
-- titles as center-aligned paragraphs. Both "chapter page break" and "chapter
-- title decoration" need to recognise them, so the selector list lives here
-- once instead of being spelled out (and drifting) in each template.
local CENTERED_TITLE_SELECTORS = {
    'p[align="center"]', 'p[align="CENTER"]',
    'p[align="centre"]', 'p[align="middle"]',
}

local function centeredTitleSelectors(suffix, prefix)
    local out = {}
    for _, sel in ipairs(CENTERED_TITLE_SELECTORS) do
        table.insert(out, (prefix or "") .. sel .. (suffix or ""))
    end
    return table.concat(out, ", ")
end

-- Every centered-title selector paired with every other, for the
-- adjacent-sibling rules that treat "title + subtitle" as one block.
local function centeredTitlePairs()
    local out = {}
    for _, first in ipairs(CENTERED_TITLE_SELECTORS) do
        for _, second in ipairs(CENTERED_TITLE_SELECTORS) do
            table.insert(out, first .. " + " .. second)
        end
    end
    return table.concat(out, ",\n        ")
end

CSSTemplates.layout_tweaks = {
    body_color = function(params)
        local defaults = CSSTemplates.tweak_defaults.body_color
        local font_color = (params and params.font_color) or defaults.font_color or "default"
        local hex = Config.resolveFontColorHex(font_color)
        if not hex then return "" end
        local include_headings = params and params.include_headings
        if include_headings == nil then include_headings = defaults.include_headings end

        local css = string.format([[
        /* 正文独立字体颜色 */
        body, p, div, li, dd, dt, td, th, p span, div > span, p em, p i, p strong, p b {
            color: %s !important;
        }
    ]], hex)
        if include_headings then
            css = css .. string.format([[
        h1, h2, h3, h4, h5, h6, .title, .chapter-title, .chaptertitle {
            color: %s !important;
        }
    ]], hex)
        end
        return css
    end,

    dialogue_style = function(params)
        local defaults = CSSTemplates.tweak_defaults.dialogue_style
        local tint = params and params.tint
        if tint == nil then tint = defaults.tint end
        local bold = params and params.bold
        if bold == nil then bold = defaults.bold end
        local italic = params and params.italic
        if italic == nil then italic = defaults.italic end
        local tint_level = (params and params.tint_level) or defaults.tint_level
        local tint_color = Config.normalizeTintColor(params and params.tint_color or defaults.tint_color)
        local tint_height = Config.normalizeTintHeight(params and params.tint_height or defaults.tint_height)
        local font_color = (params and params.font_color) or defaults.font_color or "default"
        local font_family = Config.sanitizeFontFamily(params and params.font_family or defaults.font_family)

        local resolved_color = Config.resolveFontColorHex(font_color)

        -- Emit only declarations that are actively requested so e.g. switching dialogue
        -- font alone does not forcibly reset nested <em>/<strong> or add unwanted padding.
        local decls = {}
        if font_family ~= "" then
            -- Omit a generic ", serif" fallback so crengine uses KOReader's configured
            -- CJK fallback font chain cleanly instead of substituting a CJK-incomplete serif.
            table.insert(decls, string.format('font-family: "%s" !important;', font_family))
        end
        if resolved_color then
            table.insert(decls, string.format("color: %s !important;", resolved_color))
        end
        if bold then
            table.insert(decls, "font-weight: bold !important;")
        end
        if italic then
            table.insert(decls, "font-style: italic !important;")
        end
        -- When tint_height == 100%, let crengine draw the full-height background natively
        -- (zero page-turn overhead). When tint_height != 100%, crengine CSS cannot resize
        -- inline span background heights symmetrically, so omit CSS background-color and
        -- let Painter render the centered highlight bar directly over the text line.
        if tint and tint_height == Config.TINT_HEIGHT_DEFAULT then
            local bg = Config.resolveTintCss(tint_color, tint_level)
            table.insert(decls, string.format("background-color: %s !important;", bg))
            table.insert(decls, "padding: 0 2px !important;")
            table.insert(decls, "border-radius: 2px;")
        end
        if #decls == 0 then return "" end

        -- 覆盖文笺离线标注 (.tf-dlg) 与常见对话 class；提高选择器优先级以稳定覆盖正文颜色
        local css = string.format([[
        /* 对话文本样式 (.tf-dlg / .dialogue 等 class 标记) */
        p span.tf-dlg, div span.tf-dlg, span.tf-dlg, .tf-dlg,
        p span.dialogue, span.dialogue, .dialogue,
        p span.dialog, span.dialog, .dialog,
        p span.speech, span.speech,
        p span.quote-text, span.quote-text,
        p span.dlg, span.dlg {
            %s
        }
    ]], table.concat(decls, "\n            "))
        if resolved_color then
            css = css .. string.format([[
        .tf-dlg em, .tf-dlg i, .tf-dlg strong, .tf-dlg b, .tf-dlg span,
        .dialogue em, .dialogue i, .dialogue strong, .dialogue b, .dialogue span,
        .dialog em, .dialog i, .dialog strong, .dialog b, .dialog span {
            color: %s !important;
        }
    ]], resolved_color)
        end
        return css
    end,

    blockquote_box = function(params)
        local defaults = CSSTemplates.tweak_defaults.blockquote_box
        local bar = (params and params.bar) or defaults.bar
        local tint = (params and params.tint) or defaults.tint
        local italic = params and params.italic
        if italic == nil then italic = defaults.italic end

        local color = TINT_COLORS[tint]
        local decls = {}
        if bar > 0 then
            table.insert(decls, string.format("border-left: %dpx solid #000000 !important;", bar))
        else
            table.insert(decls, "border-left: none !important;")
        end
        if color then
            table.insert(decls, string.format("background-color: %s !important;", color))
            table.insert(decls, string.format("background: %s !important;", color))
        end
        table.insert(decls, string.format("font-style: %s !important;", italic and "italic" or "normal"))

        -- 内部 p 标签的白底会盖住引用块底色，必须一并清掉
        return string.format([[
        /* 引用块装饰 */
        blockquote, .quote, .citation, div.quote, p.quote, section.quote {
            %s
            padding: 8px 14px !important;
            margin: 12px 0 !important;
            display: block !important;
        }
        blockquote p, blockquote span, blockquote div,
        .quote p, .quote span, div.quote p, p.quote span {
            background-color: transparent !important;
            background: transparent !important;
        }
    ]], table.concat(decls, "\n            "))
    end,

    header_border = function(params)
        local defaults = CSSTemplates.tweak_defaults.header_border
        local border = (params and params.border) or defaults.border
        local style = (params and params.line_style) or defaults.line_style
        local thickness = (params and params.thickness) or defaults.thickness
        local centered = params and params.centered
        if centered == nil then centered = defaults.centered end
        local include_centered = params and params.include_centered
        if include_centered == nil then include_centered = defaults.include_centered end
        local bold = params and params.bold
        if bold == nil then bold = defaults.bold end

        local rule = string.format("%dpx %s #000000 !important;", thickness, style)
        local decls = {}
        if bold then
            table.insert(decls, "font-weight: bold !important;")
        end
        if border == "left" then
            -- KOBO-inspired left vertical bar beside a flush-left chapter title
            table.insert(decls, "border-top: none !important;")
            table.insert(decls, "border-bottom: none !important;")
            table.insert(decls, "border-left: " .. rule)
            table.insert(decls, string.format("text-align: %s !important;",
                centered and "center" or "left"))
            table.insert(decls, "padding: 0.08em 0 0.08em 0.55em !important;")
            table.insert(decls, "margin: 1.5em 0 1.8em 0 !important;")
        else
            table.insert(decls, (border == "both" or border == "top")
                and ("border-top: " .. rule) or "border-top: none !important;")
            table.insert(decls, (border == "both" or border == "bottom")
                and ("border-bottom: " .. rule) or "border-bottom: none !important;")
            table.insert(decls, "border-left: none !important;")
            table.insert(decls, string.format("text-align: %s !important;",
                centered and "center" or "left"))
            -- 边框为"无"时不必占位留白，也不必收窄——否则只改了版面却什么都看不见
            if border == "bottom" and not centered then
                -- WeRead-style flush-left heading with full-width thin bottom rule
                table.insert(decls, "padding: 0 0 0.45em 0 !important;")
                table.insert(decls, "margin: 1.4em 0 1.3em 0 !important;")
                table.insert(decls, "width: 100% !important;")
            elseif border ~= "none" then
                table.insert(decls, "padding: 8px 0 !important;")
                table.insert(decls, "margin: 18px auto !important;")
                table.insert(decls, "width: 85% !important;")
            end
        end

        local title_size = params and params.title_size
        if title_size == nil then title_size = defaults.title_size end
        if title_size ~= "keep" then
            table.insert(decls, string.format("font-size: %sem !important;", title_size))
        end
        local title_spacing = params and params.title_spacing
        if title_spacing == nil then title_spacing = defaults.title_spacing end
        local spacing_margins = {
            compact = "0.2em 0 0.5em 0",
            normal = "0.5em 0 0.8em 0",
            airy = "0.8em 0 3.0em 0",
        }
        if spacing_margins[title_spacing] then
            table.insert(decls, "margin: " .. spacing_margins[title_spacing] .. " !important;")
        end

        local css = string.format([[
        /* 章节标题装饰 */
        h1, h2, h3, .title, .chapter-title, .chaptertitle {
            %s
        }
    ]], table.concat(decls, "\n            "))

        if include_centered then
            -- Same fallback the page-break tweak uses: books converted without
            -- heading tags mark titles as centered paragraphs.
            css = css .. string.format([[
        /* Centered-paragraph titles (EPUBs converted without heading tags) */
        %s {
            %s
        }
        /* A centered line that merely follows another is a subtitle inside the
           same title block, so it must not get its own frame. crengine has no
           :has(), so the run cannot be detected from the first line; dropping
           the border on followers is what keeps one title from being boxed
           twice. Adjacent-sibling "+" is supported (used by the engine's own
           MathML sheet). */
        %s {
            border-top: none !important;
            border-bottom: none !important;
            border-left: none !important;
            padding-top: 0 !important;
            padding-left: 0 !important;
            margin-top: 0 !important;
        }
    ]], centeredTitleSelectors(), table.concat(decls, "\n            "),
                centeredTitlePairs())
        end
        return css
    end,

    paragraph_spacing = function(params)
        local defaults = CSSTemplates.tweak_defaults.paragraph_spacing
        local gap = tonumber(params and params.gap)
        if gap == nil then gap = defaults.gap end
        if gap < 0 then gap = 0 elseif gap > 1.5 then gap = 1.5 end
        return string.format([[
        /* 段落间距 (em 相对单位，随字号自动等比缩放) */
        p {
            margin-top: 0 !important;
            margin-bottom: %.2fem !important;
        }
        blockquote p:last-child {
            margin-bottom: 0 !important;
        }
    ]], gap)
    end,

    first_line_indent = function(params)
        local defaults = CSSTemplates.tweak_defaults.first_line_indent
        local indent = (params and params.indent) or defaults.indent or "keep"
        -- "keep" is the no-op default: the book's own text-indent stays untouched.
        if indent == "keep" then return "" end
        if indent ~= "none" and indent ~= "1em" and indent ~= "2em" then return "" end
        if indent == "none" then indent = "0" end
        return string.format([[
        /* 首行缩进：微信读书由 App 全局接管，这里用同一套语义覆盖书籍自带缩进 */
        p {
            text-indent: %s !important;
        }
    ]], indent)
    end,

    text_align = function(params)
        local defaults = CSSTemplates.tweak_defaults.text_align
        local align = (params and params.align) or defaults.align or "keep"
        if align ~= "left" and align ~= "justify" then return "" end
        return string.format([[
        /* 正文对齐：Kobo 原生默认左对齐（右侧不强行拉平） */
        p {
            text-align: %s !important;
        }
    ]], align)
    end,

    drop_caps = function(params)
        local defaults = CSSTemplates.tweak_defaults.drop_caps
        local scale = (params and params.scale) or defaults.scale
        local bold = params and params.bold
        if bold == nil then bold = defaults.bold end

        -- 精准定位章节开头首段，排除引用块内段落，避免误伤正文中任意容器首段
        return string.format([[
        /* 章节首字放大下沉 */
        h1 + p, h2 + p, h3 + p, h4 + p,
        h1 + hr + p, h2 + hr + p, h3 + hr + p,
        .title + p, .title + hr + p, .chapter-title + p, .chapter-title + hr + p, .chaptertitle + p, .chaptertitle + hr + p,
        hr + p, section > p:first-of-type, article > p:first-of-type, body > p:first-of-type {
            text-indent: 0 !important;
        }
        h1 + p::first-letter, h2 + p::first-letter, h3 + p::first-letter, h4 + p::first-letter,
        h1 + hr + p::first-letter, h2 + hr + p::first-letter, h3 + hr + p::first-letter,
        .title + p::first-letter, .title + hr + p::first-letter, .chapter-title + p::first-letter, .chapter-title + hr + p::first-letter, .chaptertitle + p::first-letter, .chaptertitle + hr + p::first-letter,
        hr + p::first-letter, section > p:first-of-type::first-letter, article > p:first-of-type::first-letter, body > p:first-of-type::first-letter {
            font-size: %.1fem !important;
            float: left !important;
            line-height: 0.85 !important;
            margin-right: 6px !important;
            margin-top: 2px !important;
            font-weight: %s !important;
        }
        blockquote p::first-letter, .quote p::first-letter {
            font-size: inherit !important;
            float: none !important;
            line-height: inherit !important;
            margin: 0 !important;
            font-weight: inherit !important;
        }
    ]], scale, bold and "bold" or "normal")
    end,

    chapter_pagebreak = function(params)
        local defaults = CSSTemplates.tweak_defaults.chapter_pagebreak
        local include_centered = params and params.include_centered
        if include_centered == nil then include_centered = defaults.include_centered end

        local heading_css = [[
        /* Force a new page before chapter headings inside multi-chapter HTML */
        h1, h2, h3, .title, .chapter-title, .chaptertitle {
            page-break-before: always !important;
            break-before: page !important;
            page-break-after: avoid !important;
            break-after: avoid !important;
            page-break-inside: avoid !important;
            break-inside: avoid !important;
        }
        /* Only skip the very first heading in the document to avoid a blank opening page.
           Do not use bare "div > h2:first-child", or mid-book chapter wrappers lose the break. */
        body > h1:first-child, body > h2:first-child, body > h3:first-child,
        body > .title:first-child, body > .chapter-title:first-child,
        body > .chaptertitle:first-child,
        body > section:first-child > h1:first-child,
        body > section:first-child > h2:first-child,
        body > section:first-child > h3:first-child,
        body > section:first-child > .title:first-child,
        body > section:first-child > .chapter-title:first-child,
        body > div:first-child > h1:first-child,
        body > div:first-child > h2:first-child,
        body > div:first-child > h3:first-child,
        body > div:first-child > .title:first-child,
        body > div:first-child > .chapter-title:first-child {
            page-break-before: auto !important;
            break-before: auto !important;
        }
        ]]
        if include_centered then
            heading_css = heading_css .. [[
        /* Centered-title fallback for EPUBs converted without heading tags
           (calibre "p > font > b" templates): treat center-aligned paragraphs
           as chapter titles. Quoted CSS2.1 form, supported everywhere. */
        ]] .. centeredTitleSelectors() .. [[ {
            page-break-before: always !important;
            break-before: page !important;
            page-break-after: avoid !important;
            break-after: avoid !important;
            page-break-inside: avoid !important;
            break-inside: avoid !important;
        }
        /* Mixed-case variants, kept in a separate block: the case-insensitive
           attribute flag is used by KOReader's own html5.css, but isolating it
           means a parser rejection cannot discard the rule above. */
        p[align=center i], p[align=centre i], p[align=middle i] {
            page-break-before: always !important;
            break-before: page !important;
            page-break-after: avoid !important;
            break-after: avoid !important;
        }
        /* The first title in each DocFragment already gets a break from
           epub.css, so suppress ours there to avoid a blank page. */
        ]] .. centeredTitleSelectors(":first-child", "body > ") .. [[,
        ]] .. centeredTitleSelectors(":first-child", "body > div:first-child > ") .. [[,
        ]] .. centeredTitleSelectors(":first-child", "body > section:first-child > ") .. [[ {
            page-break-before: auto !important;
            break-before: auto !important;
        }
        /* Consecutive centered lines are one title block (title + subtitle),
           not two chapters. */
        ]] .. centeredTitlePairs() .. [[ {
            page-break-before: avoid !important;
            break-before: avoid !important;
        }
        ]]
        end
        return heading_css
    end,
}

-- 内置全局平台风格预设 (Built-in global platform presets)
-- Calibrated from real device screenshots (WeRead, Fanqie, KOBO Native).
-- Applying a global preset configures typography + margins + matching status bar;
-- readers can still swap the status bar independently anytime under "Status bar".
CSSTemplates.presets = {
    weread = {
        order = 1,
        name = "WeRead Style",
        underline = "none",
        dash_pattern = "normal",
        tweaks = {
            paragraph_spacing = true,
            first_line_indent = true,
            header_border = true,
            chapter_pagebreak = true,
        },
        tweak_params = {
            paragraph_spacing = { gap = 0.40 },
            first_line_indent = { indent = "none" },
            header_border = {
                border = "bottom",
                line_style = "solid",
                thickness = 1,
                centered = false,
                include_centered = true,
            },
            chapter_pagebreak = { include_centered = true },
        },
        koreader_settings = {
            copt_font_size = 22,
            copt_line_spacing = 158,
            copt_h_page_margins = { 22, 22 },
            copt_t_page_margin = 30,
            copt_b_page_margin = 30,
            copt_sync_t_b_page_margins = 1,
        },
        custom_header = {
            enabled = true,
            preset = "wechat_reading",
            left = "chapter_title",
            center = "none",
            right = "none",
            divider_style = "none",
            divider_position = "auto",
            hide_on_chapter_start = true,
        },
        custom_footer = {
            enabled = true,
            preset = "wechat_reading",
            left = "none",
            center = "none",
            right = "page_progress",
            divider_style = "none",
            divider_position = "auto",
            hide_on_chapter_start = false,
        },
    },
    fanqie = {
        -- Calibrated from a Fanqie Novel screenshot: sans-serif, ~20 chars/line,
        -- 1.8x line pitch, one clear blank-line gap between paragraphs, 2em indent,
        -- bold flush-left chapter title with no rule, book title header and
        -- compact page count / clock+battery footer.
        order = 2,
        name = "Fanqie Novel Style",
        underline = "none",
        dash_pattern = "normal",
        tweaks = {
            paragraph_spacing = true,
            first_line_indent = true,
            header_border = true,
            chapter_pagebreak = true,
        },
        tweak_params = {
            paragraph_spacing = { gap = 1.00 },
            first_line_indent = { indent = "2em" },
            header_border = {
                border = "none",
                line_style = "solid",
                thickness = 1,
                centered = false,
                include_centered = true,
                bold = true,
                title_size = "1.1",
                title_spacing = "compact",
            },
            chapter_pagebreak = { include_centered = true },
        },
        koreader_settings = {
            copt_font_size = 25,
            copt_line_spacing = 180,
            copt_h_page_margins = { 35, 35 },
            copt_t_page_margin = 40,
            copt_b_page_margin = 40,
            copt_sync_t_b_page_margins = 1,
        },
        custom_header = {
            enabled = true,
            preset = "fanqie",
            left = "book_title",
            center = "none",
            right = "none",
            divider_style = "none",
            divider_position = "auto",
            hide_on_chapter_start = false,
        },
        custom_footer = {
            enabled = true,
            preset = "fanqie",
            left = "page_progress_compact",
            center = "none",
            right = "time_battery_icon",
            divider_style = "none",
            divider_position = "auto",
            hide_on_chapter_start = false,
        },
    },
    kobo = {
        order = 3,
        name = "Kobo Native Style",
        underline = "none",
        dash_pattern = "normal",
        tweaks = {
            first_line_indent = true,
            text_align = true,
            header_border = true,
        },
        tweak_params = {
            first_line_indent = { indent = "2em" },
            text_align = { align = "left" },
            header_border = {
                border = "none",
                line_style = "solid",
                thickness = 1,
                centered = true,
                include_centered = true,
                bold = true,
                title_size = "1.4",
                title_spacing = "airy",
            },
        },
        koreader_settings = {
            font_face = "Noto Serif CJK SC",
            copt_font_size = 21,
            copt_line_spacing = 140,
            copt_h_page_margins = { 30, 30 },
            copt_t_page_margin = 40,
            copt_b_page_margin = 40,
            copt_sync_t_b_page_margins = 1,
        },
        custom_header = {
            enabled = true,
            preset = "classic_folio",
            left = "none",
            center = "chapter_page_progress_cn",
            right = "none",
            divider_style = "none",
            divider_position = "auto",
            hide_on_chapter_start = false,
            page_number_title_line = false,
        },
        custom_footer = {
            enabled = true,
            preset = "classic_folio",
            left = "none",
            center = "book_title_page_progress_cn",
            right = "none",
            divider_style = "progress_bar",
            divider_position = "below",
            divider_thickness = 1,
            hide_on_chapter_start = false,
        },
    },
}

return CSSTemplates
