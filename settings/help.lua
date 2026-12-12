-- SPDX-FileCopyrightText: Copyright (C) 2026 THE-XSX
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Typefolio (文笺) - KOReader plugin
-- Released under the GNU Affero General Public License v3.0 or later.
-- See the LICENSE file in the project root for the full license text.

-- settings/help.lua
-- TypeFolio user guide and help submenu builder
local HelpSettings = {}

function HelpSettings.subItems(ctx)
    local tr = ctx.tr
    local showInfo = ctx.showInfo

    return {
        {
            text = tr("Overview & Rendering"),
            keep_menu_open = true,
            callback = function()
                local help_lines = {
                    tr("HELP_TITLE"),
                    "",
                    tr("HELP_RENDERING"),
                    "",
                    tr("HELP_SKIP_HEADINGS"),
                    "",
                    tr("HELP_DIALOGUE"),
                    "",
                    tr("HELP_CHAPTER_PAGEBREAK"),
                }
                showInfo(table.concat(help_lines, "\n"))
            end,
        },
        {
            text = tr("Gestures & Presets"),
            keep_menu_open = true,
            callback = function()
                local help_lines = {
                    tr("HELP_GESTURE"),
                    "",
                    tr("HELP_PRESETS"),
                }
                showInfo(table.concat(help_lines, "\n"))
            end,
        },
    }
end

return HelpSettings
