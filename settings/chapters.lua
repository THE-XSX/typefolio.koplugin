-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

-- settings/chapters.lua
-- Chapter-related settings: title decoration and chapter page breaks
local ChapterSettings = {}

function ChapterSettings.items(ctx)
    return ctx.tweakItems({
        { key = "header_border", text = "Chapter title" },
        { key = "chapter_pagebreak", text = "Chapter page break" },
        { key = "drop_caps", text = "Drop caps" },
    })
end

return ChapterSettings
