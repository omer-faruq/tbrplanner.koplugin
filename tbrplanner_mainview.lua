local Device = require("device")
local FocusManager = require("ui/widget/focusmanager")
local Geom = require("ui/geometry")
local TitleBar = require("ui/widget/titlebar")
local Button = require("ui/widget/button")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local VerticalGroup = require("ui/widget/verticalgroup")
local FrameContainer = require("ui/widget/container/framecontainer")
local ScrollableContainer = require("ui/widget/container/scrollablecontainer")
local TextWidget = require("ui/widget/textwidget")
local CenterContainer = require("ui/widget/container/centercontainer")
local InfoMessage = require("ui/widget/infomessage")
local Size = require("ui/size")
local Font = require("ui/font")
local UIManager = require("ui/uimanager")
local Blitbuffer = require("ffi/blitbuffer")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local CalendarView = require("tbrplanner_calendarview")
local DB = require("tbrplanner_db")
local LineWidget = require("ui/widget/linewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local GestureRange = require("ui/gesturerange")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local ItemDialog = require("tbrplanner_item_dialog")
local FileManager = require("apps/filemanager/filemanager")
local DocSettings = require("docsettings")
local InputDialog = require("ui/widget/inputdialog")
local TextBoxWidget = require("ui/widget/textboxwidget")
local util = require("util")
local _ = require("gettext")

if not HorizontalGroup.addWidget then
    function HorizontalGroup:addWidget(widget)
        table.insert(self, widget)
    end
end

if not VerticalGroup.addWidget then
    function VerticalGroup:addWidget(widget)
        table.insert(self, widget)
    end
end

local Screen = Device.screen

local session_state = {
    wishlist_sort_mode = nil,
    archive_sort_mode = nil,
}

local function parseTagsString(text)
    local tags = {}
    if not text or text == "" then
        return tags
    end
    for part in string.gmatch(text, "([^,]+)") do
        local trimmed = part:gsub("^%s+", ""):gsub("%s+$", "")
        if trimmed ~= "" then
            table.insert(tags, trimmed)
        end
    end
    return tags
end

local function normalizeDateString(value)
    if not value then
        return ""
    end
    local trimmed = value:match("^%s*(.-)%s*$")
    if trimmed == "" then
        return ""
    end
    local y, m, d = trimmed:match("^(%d%d%d%d)%D+(%d%d)%D+(%d%d)$")
    if not y or not m or not d then
        return nil
    end
    return string.format("%s-%s-%s", y, m, d)
end

local ListRow = InputContainer:extend{
    width = nil,
    height = nil,
    item = nil,
    on_activate = nil,
}

function ListRow:init()
    local content = self.content
    self.content = nil
    if content then
        self[1] = content
    end
    local content_size = self[1]:getSize()
    local w = self.width or content_size.w
    local h = self.height or content_size.h
    self.dimen = Geom:new{
        w = w,
        h = h,
    }
    self.ges_events = {
        Tap = {
            GestureRange:new{
                ges = "tap",
                range = self.dimen,
            },
        },
    }
end

function ListRow:onTap()
    if self.on_activate then
        self.on_activate(self.item)
        return true
    end
    return false
end

local MainView = FocusManager:extend{
    width = nil,
    height = nil,
    active_tab = "planned",
    wishlist_filters = nil,
    planned_filters = nil,
    archive_filters = nil,
}

function MainView:init()
    self.dimen = Geom:new{
        w = self.width or Screen:getWidth(),
        h = self.height or Screen:getHeight(),
    }

    self.wishlist_filters = self.wishlist_filters or {}
    self.planned_filters = self.planned_filters or {}
    self.archive_filters = self.archive_filters or {}

    if self.wishlist_filters.sort_mode == nil and session_state.wishlist_sort_mode ~= nil then
        self.wishlist_filters.sort_mode = session_state.wishlist_sort_mode
    end

    if self.archive_filters.sort_mode == nil and session_state.archive_sort_mode ~= nil then
        self.archive_filters.sort_mode = session_state.archive_sort_mode
    end

    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
    end

    self.title_bar = TitleBar:new{
        fullscreen = true,
        width = self.dimen.w,
        align = "left",
        title = _("TBR Planner"),
        close_callback = function()
            self:onClose()
        end,
        show_parent = self,
    }

    self.tabs_row = HorizontalGroup:new{}

    self.wishlist_button = Button:new{
        text = _("Wishlist"),
        bordersize = 0,
        callback = function()
            self:switchTab("wishlist")
        end,
        show_parent = self,
    }

    self.planned_button = Button:new{
        text = _("Planned"),
        bordersize = 0,
        callback = function()
            self:switchTab("planned")
        end,
        show_parent = self,
    }

    self.calendar_button = Button:new{
        text = _("Calendar"),
        bordersize = 0,
        callback = function()
            UIManager:show(CalendarView:new{
                filters = self.planned_filters,
            })
        end,
        show_parent = self,
    }

    self.archive_button = Button:new{
        text = _("Archive"),
        bordersize = 0,
        callback = function()
            self:switchTab("archive")
        end,
        show_parent = self,
    }

    local tabs_font = Font:getFace("smallinfofont")

    self.tabs_row:addWidget(self.wishlist_button)
    self.tabs_row:addWidget(HorizontalSpan:new{ width = Size.padding.tiny })
    self.tabs_row:addWidget(TextWidget:new{
        text = "|",
        face = tabs_font,
    })
    self.tabs_row:addWidget(HorizontalSpan:new{ width = Size.padding.tiny })
    self.tabs_row:addWidget(self.planned_button)
    self.tabs_row:addWidget(HorizontalSpan:new{ width = Size.padding.tiny })
    self.tabs_row:addWidget(TextWidget:new{
        text = "|",
        face = tabs_font,
    })
    self.tabs_row:addWidget(HorizontalSpan:new{ width = Size.padding.tiny })
    self.tabs_row:addWidget(self.calendar_button)
    self.tabs_row:addWidget(HorizontalSpan:new{ width = Size.padding.tiny })
    self.tabs_row:addWidget(TextWidget:new{
        text = "|",
        face = tabs_font,
    })
    self.tabs_row:addWidget(HorizontalSpan:new{ width = Size.padding.tiny })
    self.tabs_row:addWidget(self.archive_button)

    local tabs_size = self.tabs_row:getSize()
    self.tabs_container = CenterContainer:new{
        dimen = Geom:new{
            w = self.dimen.w,
            h = tabs_size.h,
        },
        self.tabs_row,
    }

    local tabs_separator = LineWidget:new{
        dimen = Geom:new{
            w = self.dimen.w,
            h = Size.line.thin,
        },
        background = Blitbuffer.COLOR_GRAY,
    }

    self.header_button = Button:new{
        text = self:_getHeaderText(),
        bordersize = 0,
        callback = function()
            self:_showHeaderMenu()
        end,
        show_parent = self,
    }

    self.add_button = Button:new{
        text = "+ ".._("New"),
        bordersize = 0,
        callback = function()
            self:onAddItemFromList()
        end,
        show_parent = self,
    }

    self.header_sep_widget = TextWidget:new{
        text = "|",
        face = Font:getFace("smallinfofont"),
        fgcolor = Blitbuffer.COLOR_GRAY,
    }

    local header_row = HorizontalGroup:new{
        HorizontalSpan:new{ width = Size.padding.large },
        self.add_button,
        HorizontalSpan:new{ width = Size.padding.tiny },
        self.header_sep_widget,
        HorizontalSpan:new{ width = Size.padding.tiny },
        self.header_button,
    }

    local header_separator = LineWidget:new{
        dimen = Geom:new{
            w = self.dimen.w,
            h = Size.line.thin,
        },
        background = Blitbuffer.COLOR_GRAY,
    }

    local available_height = self.dimen.h - self.title_bar:getHeight() - self.tabs_container:getSize().h - tabs_separator.dimen.h - header_row:getSize().h - header_separator.dimen.h - 3 * Size.padding.default

    self.list_group = VerticalGroup:new{
        align = "left",
    }

    self.list_scroll = ScrollableContainer:new{
        dimen = Geom:new{
            w = self.dimen.w,
            h = available_height,
        },
        show_parent = self,
        self.list_group,
    }

    local content = VerticalGroup:new{
        align = "left",
        self.title_bar,
        self.tabs_container,
        tabs_separator,
        header_row,
        header_separator,
        self.list_scroll,
    }

    self[1] = FrameContainer:new{
        width = self.dimen.w,
        height = self.dimen.h,
        padding = 0,
        margin = 0,
        bordersize = 0,
        background = Blitbuffer.COLOR_WHITE,
        content,
    }

    self:switchTab(self.active_tab or "planned")

    UIManager:setDirty(self, function()
        return "ui", self.dimen
    end)
end

function MainView:_getActiveFilters()
    if self.active_tab == "planned" then
        self.planned_filters = self.planned_filters or {}
        return self.planned_filters
    elseif self.active_tab == "archive" then
        self.archive_filters = self.archive_filters or {}
        return self.archive_filters
    else
        self.wishlist_filters = self.wishlist_filters or {}
        return self.wishlist_filters
    end
end

function MainView:switchTab(tab)
    if tab ~= "wishlist" and tab ~= "planned" and tab ~= "archive" then
        tab = "planned"
    end
    self.active_tab = tab

    self.wishlist_button:enableDisable(self.active_tab ~= "wishlist")
    self.planned_button:enableDisable(self.active_tab ~= "planned")
    self.calendar_button:enableDisable(true)
    self.archive_button:enableDisable(self.active_tab ~= "archive")

    if self.active_tab == "archive" then
        self.add_button:enableDisable(false)
        self.add_button:setText("")
        if self.header_sep_widget and self.header_sep_widget.setText then
            self.header_sep_widget:setText("")
        end
    else
        self.add_button:enableDisable(true)
        self.add_button:setText("+ " .. _("New"))
        if self.header_sep_widget and self.header_sep_widget.setText then
            self.header_sep_widget:setText("|")
        end
    end

    self.header_button:setText(self:_getHeaderText())
    self:_refreshList()
end

function MainView:_getHeaderText()
    local filters = self:_getActiveFilters()
    local parts = {}
    if self.active_tab == "planned" then
        table.insert(parts, _("Sort: Start date"))
    else
        local sort_mode = filters.sort_mode or "priority_desc"
        if sort_mode == "title_asc" then
            table.insert(parts, _("Sort: Title A-Z"))
        elseif sort_mode == "created_asc" then
            table.insert(parts, _("Sort: Added oldest"))
        elseif sort_mode == "created_desc" then
            table.insert(parts, _("Sort: Added newest"))
        else
            table.insert(parts, _("Sort: Priority"))
        end
    end
    if filters.text and filters.text ~= "" then
        table.insert(parts, string.format(_("Text: %s"), filters.text))
    end
    if filters.tags and #filters.tags > 0 then
        table.insert(parts, string.format(_("Tags: %s"), table.concat(filters.tags, ", ")))
    end
    if #parts == 0 then
        return _("Filters: (none)")
    end
    return table.concat(parts, "  \11 ")
end

function MainView:_showHeaderMenu()
    local dialog

    local rows = {}
    local filters = self:_getActiveFilters()

    if self.active_tab == "wishlist" or self.active_tab == "archive" then
        table.insert(rows, {
            {
                text = _("Sort: Priority (high first)"),
                callback = function()
                    filters.sort_mode = "priority_desc"
                    if self.active_tab == "wishlist" then
                        session_state.wishlist_sort_mode = filters.sort_mode
                    elseif self.active_tab == "archive" then
                        session_state.archive_sort_mode = filters.sort_mode
                    end
                    self.header_button:setText(self:_getHeaderText())
                    self:_refreshList()
                    if dialog then
                        UIManager:close(dialog)
                    end
                end,
            },
        })
        table.insert(rows, {
            {
                text = _("Sort: Title A-Z"),
                callback = function()
                    filters.sort_mode = "title_asc"
                    if self.active_tab == "wishlist" then
                        session_state.wishlist_sort_mode = filters.sort_mode
                    elseif self.active_tab == "archive" then
                        session_state.archive_sort_mode = filters.sort_mode
                    end
                    self.header_button:setText(self:_getHeaderText())
                    self:_refreshList()
                    if dialog then
                        UIManager:close(dialog)
                    end
                end,
            },
        })
        table.insert(rows, {
            {
                text = _("Sort: Added newest"),
                callback = function()
                    filters.sort_mode = "created_desc"
                    if self.active_tab == "wishlist" then
                        session_state.wishlist_sort_mode = filters.sort_mode
                    elseif self.active_tab == "archive" then
                        session_state.archive_sort_mode = filters.sort_mode
                    end
                    self.header_button:setText(self:_getHeaderText())
                    self:_refreshList()
                    if dialog then
                        UIManager:close(dialog)
                    end
                end,
            },
        })
        table.insert(rows, {
            {
                text = _("Sort: Added oldest"),
                callback = function()
                    filters.sort_mode = "created_asc"
                    if self.active_tab == "wishlist" then
                        session_state.wishlist_sort_mode = filters.sort_mode
                    elseif self.active_tab == "archive" then
                        session_state.archive_sort_mode = filters.sort_mode
                    end
                    self.header_button:setText(self:_getHeaderText())
                    self:_refreshList()
                    if dialog then
                        UIManager:close(dialog)
                    end
                end,
            },
        })
    end

    table.insert(rows, {
        {
            text = _("Filter by text"),
            callback = function()
                if dialog then
                    UIManager:close(dialog)
                end
                self:_promptTextFilter()
            end,
        },
    })

    table.insert(rows, {
        {
            text = _("Filter by tags"),
            callback = function()
                if dialog then
                    UIManager:close(dialog)
                end
                self:_promptTagsFilter()
            end,
        },
    })

    table.insert(rows, {
        {
            text = _("Close"),
            callback = function()
                if dialog then
                    UIManager:close(dialog)
                end
            end,
        },
    })

    dialog = ButtonDialog:new{
        title = _("Options"),
        buttons = rows,
    }
    UIManager:show(dialog)
end

function MainView:_showWishlistMoveDialog(item)
    if not item or not item.id then
        return
    end

    local dialog
    dialog = ButtonDialog:new{
        title = _("Move"),
        buttons = {
            {
                {
                    text = _("Plan"),
                    callback = function()
                        if dialog then
                            UIManager:close(dialog)
                        end
                        self:_promptPlanWishlistItem(item)
                    end,
                },
            },
            {
                {
                    text = _("Mark as abandoned (DNF)"),
                    callback = function()
                        DB.updateItem(item.id, { status = "abandoned" })
                        item.status = "abandoned"
                        self:_refreshList({ preserve_scroll = true })
                        if dialog then
                            UIManager:close(dialog)
                        end
                    end,
                },
            },
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        if dialog then
                            UIManager:close(dialog)
                        end
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

function MainView:_promptTextFilter()
    local filters = self:_getActiveFilters()
    local initial = filters.text or ""

    local dialog
    dialog = MultiInputDialog:new{
        title = _("Filter by text"),
        fields = {
            {
                text = initial,
                hint = _("Title/Author/Note"),
            },
        },
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = _("Clear"),
                    callback = function()
                        filters.text = nil
                        UIManager:close(dialog)
                        self.header_button:setText(self:_getHeaderText())
                        self:_refreshList()
                    end,
                },
                {
                    text = _("Apply"),
                    is_enter_default = true,
                    callback = function()
                        local values = dialog:getFields()
                        local text = values[1] or ""
                        if text == "" then
                            filters.text = nil
                        else
                            filters.text = text
                        end
                        UIManager:close(dialog)
                        self.header_button:setText(self:_getHeaderText())
                        self:_refreshList()
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function MainView:_promptTagsFilter()
    local filters = self:_getActiveFilters()
    local initial = ""
    if filters.tags and #filters.tags > 0 then
        initial = table.concat(filters.tags, ", ")
    end

    local dialog
    dialog = MultiInputDialog:new{
        title = _("Filter by tags"),
        fields = {
            {
                text = initial,
                hint = _("Tags (comma-separated)"),
            },
        },
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = _("Clear"),
                    callback = function()
                        filters.tags = nil
                        UIManager:close(dialog)
                        self.header_button:setText(self:_getHeaderText())
                        self:_refreshList()
                    end,
                },
                {
                    text = _("Apply"),
                    is_enter_default = true,
                    callback = function()
                        local values = dialog:getFields()
                        local tags_text = values[1] or ""
                        local tags = parseTagsString(tags_text)
                        if #tags == 0 then
                            filters.tags = nil
                        else
                            filters.tags = tags
                        end
                        UIManager:close(dialog)
                        self.header_button:setText(self:_getHeaderText())
                        self:_refreshList()
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function MainView:onAddItemFromList()
    local is_planned = self.active_tab == "planned"
    local dialog_title
    local fields
    if is_planned then
        local today_s = os.date("%Y-%m-%d", os.time())
        dialog_title = _("New planned item")
        fields = {
            {
                text = "",
                hint = _("Title"),
            },
            {
                text = "",
                hint = _("Author"),
            },
            {
                text = today_s,
                hint = "YYYY-MM-DD",
                description = _("Start date (YYYY-MM-DD)"),
            },
            {
                text = "",
                hint = "YYYY-MM-DD",
                description = _("End date (YYYY-MM-DD)"),
            },
            {
                text = "",
                hint = _("Priority (number)"),
            },
            {
                text = "",
                hint = _("Tags (comma-separated)"),
            },
        }
    else
        dialog_title = _("New wishlist item")
        fields = {
            {
                text = "",
                hint = _("Title"),
            },
            {
                text = "",
                hint = _("Author"),
            },
            {
                text = "",
                hint = _("Priority (number)"),
            },
            {
                text = "",
                hint = _("Tags (comma-separated)"),
            },
        }
    end

    local dialog
    dialog = MultiInputDialog:new{
        title = dialog_title,
        fields = fields,
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = _("Add"),
                    is_enter_default = true,
                    callback = function()
                        local values = dialog:getFields()
                        local title = values[1] or ""
                        local author = values[2] or ""
                        if title == "" then
                            UIManager:show(InfoMessage:new{
                                text = _("Title is required."),
                            })
                            return
                        end

                        local opts = {
                            title = title,
                            author = author,
                        }

                        local tags = {}

                        if is_planned then
                            local start_s = values[3] or ""
                            local end_s = values[4] or ""
                            local prio_s = values[5] or ""
                            local tags_text = values[6] or ""
                            if end_s == "" then
                                UIManager:show(InfoMessage:new{
                                    text = _("End date is required for planned items (YYYY-MM-DD)."),
                                })
                                return
                            end
                            local norm_start = normalizeDateString(start_s)
                            local norm_end = normalizeDateString(end_s)

                            if start_s ~= "" and not norm_start then
                                UIManager:show(InfoMessage:new{
                                    text = _("Start date must be in YYYY-MM-DD format."),
                                })
                                return
                            end
                            if not norm_end then
                                UIManager:show(InfoMessage:new{
                                    text = _("End date must be in YYYY-MM-DD format."),
                                })
                                return
                            end
                            if norm_start ~= "" and norm_start > norm_end then
                                UIManager:show(InfoMessage:new{
                                    text = _("End date cannot be earlier than start date."),
                                })
                                return
                            end

                            local priority = tonumber(prio_s) or 0
                            opts.priority = priority
                            opts.status = "planned"
                            opts.planned_start_date = norm_start ~= "" and norm_start or nil
                            opts.planned_end_date = norm_end
                            tags = parseTagsString(tags_text)
                        else
                            local prio_s = values[3] or ""
                            local tags_text = values[4] or ""
                            local priority = tonumber(prio_s) or 0
                            opts.priority = priority
                            opts.status = "wishlist"
                            tags = parseTagsString(tags_text)
                        end

                        UIManager:close(dialog)
                        local id = DB.insertItem(opts)
                        if id and tags and #tags > 0 then
                            DB.setItemTags(id, tags)
                        end
                        self:_refreshList()
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function MainView:_refreshList(opts)
    opts = opts or {}
    local preserve_scroll = opts.preserve_scroll
    local previous_scroll_offset
    if preserve_scroll and self.list_scroll and self.list_scroll.getScrolledOffset then
        previous_scroll_offset = self.list_scroll:getScrolledOffset()
    end

    self.list_group:clear()

    local filters = self:_getActiveFilters()
    local items
    if self.active_tab == "wishlist" then
        items = DB.getWishlistItems and DB.getWishlistItems(filters) or {}
    elseif self.active_tab == "archive" then
        items = DB.getArchiveItems and DB.getArchiveItems(filters) or {}
    else
        items = DB.getPlannedItems and DB.getPlannedItems(filters) or {}
    end

    if not items or #items == 0 then
        local text
        if self.active_tab == "wishlist" then
            text = _("No wishlist items yet.")
        elseif self.active_tab == "archive" then
            text = _("No archived items yet.")
        else
            text = _("No planned items yet.")
        end
        self.list_group:addWidget(TextWidget:new{
            text = text,
            face = Font:getFace("smallinfofont"),
        })
    else
        local is_planned_tab = self.active_tab == "planned"
        local is_archive_tab = self.active_tab == "archive"
        local today_s
        if is_planned_tab then
            today_s = os.date("%Y-%m-%d", os.time())
        end
        local scrollbar_space = ScrollableContainer:getScrollbarWidth()
        local row_width = self.dimen.w - scrollbar_space
        local content_padding_left = Size.padding.large
        local content_padding_right = Size.padding.default
        local inner_max_width = row_width - content_padding_left - content_padding_right
        for _, item in ipairs(items) do
            local title = item.title or ""
            local author = item.author or ""
            local status = item.status or ""
            local priority = tonumber(item.priority) or 0
            local start_s = item.planned_start_date or item.planned_end_date or ""

            local display_title = title
            local line1_color
            local line2_color
            local row_background = Blitbuffer.COLOR_WHITE

            if is_archive_tab then
                if status == "finished" then
                    if display_title ~= "" then
                        display_title = "✔ " .. display_title
                    else
                        display_title = "✔"
                    end
                elseif status == "abandoned" then
                    if display_title ~= "" then
                        display_title = "❌ " .. display_title
                    else
                        display_title = "❌"
                    end
                end
            end

            if is_planned_tab and today_s then
                local planned_start = item.planned_start_date
                local planned_end = item.planned_end_date
                local is_overdue = false
                local is_active_today = false

                if planned_end and planned_end < today_s then
                    is_overdue = true
                else
                    local range_start = planned_start or planned_end
                    local range_end = planned_end or planned_start
                    if range_start and range_end and range_start <= today_s and today_s <= range_end then
                        is_active_today = true
                    end
                end

                if is_overdue then
                    if display_title ~= "" then
                        display_title = "⚠ " .. display_title
                    else
                        display_title = "⚠"
                    end
                    line1_color = Blitbuffer.COLOR_GRAY
                    line2_color = Blitbuffer.COLOR_GRAY
                elseif is_active_today then
                    row_background = Blitbuffer.COLOR_GRAY_E
                end
            end

            local line1 = TextWidget:new{
                text = display_title,
                face = Font:getFace("smallinfofont"),
                bold = true,
                max_width = inner_max_width,
                fgcolor = line1_color,
            }

            local info_text
            if is_planned_tab then
                if author ~= "" and start_s ~= "" then
                    info_text = string.format("%s / %s / P%d", author, start_s, priority)
                elseif author ~= "" then
                    info_text = string.format("%s / P%d", author, priority)
                elseif start_s ~= "" then
                    info_text = string.format("%s / P%d", start_s, priority)
                else
                    info_text = string.format("P%d", priority)
                end
            else
                local show_status = (status ~= "" and status ~= "wishlist")
                if author ~= "" then
                    if show_status then
                        info_text = string.format("%s / %s / P%d", author, status, priority)
                    else
                        info_text = string.format("%s / P%d", author, priority)
                    end
                else
                    if show_status then
                        info_text = string.format("%s / P%d", status, priority)
                    else
                        info_text = string.format("P%d", priority)
                    end
                end
            end

            local tags_part = ""
            if item.tags and #item.tags > 0 then
                local tagged = {}
                for _, tag in ipairs(item.tags) do
                    if tag and tag ~= "" then
                        table.insert(tagged, "#" .. tag)
                    end
                end
                if #tagged > 0 then
                    tags_part = table.concat(tagged, " ")
                end
            end
            if tags_part ~= "" then
                if info_text ~= "" then
                    info_text = info_text .. "  " .. tags_part
                else
                    info_text = tags_part
                end
            end

            local line2 = TextWidget:new{
                text = info_text,
                face = Font:getFace("xx_smallinfofont"),
                max_width = inner_max_width,
                fgcolor = line2_color,
            }

            local row_group = VerticalGroup:new{
                align = "left",
                line1,
                line2,
            }

            local row_frame = FrameContainer:new{
                padding_top = Size.padding.small,
                padding_bottom = Size.padding.small,
                padding_left = content_padding_left,
                padding_right = content_padding_right,
                bordersize = 0,
                margin = 0,
                width = row_width,
                background = row_background,
                row_group,
            }

            self.list_group:addWidget(ListRow:new{
                content = row_frame,
                width = row_width,
                item = item,
                on_activate = function(selected_item)
                    self:_showItemActions(selected_item)
                end,
            })

            self.list_group:addWidget(LineWidget:new{
                dimen = Geom:new{
                    w = row_width,
                    h = Size.line.thin,
                },
                background = Blitbuffer.COLOR_GRAY,
            })
        end
    end

    if self.list_scroll and self.list_scroll.reset then
        self.list_scroll:reset()
        if preserve_scroll and previous_scroll_offset and self.list_scroll.setScrolledOffset then
            self.list_scroll:setScrolledOffset(previous_scroll_offset)
            if self.list_scroll.initState then
                self.list_scroll:initState()
            end
            if self.list_scroll._scrollBy then
                self.list_scroll:_scrollBy(0, 0)
            end
        end
    end

    UIManager:setDirty(self, function()
        return "ui", self.dimen
    end)
end

function MainView:_showItemDetails(item)
    local dialog = ItemDialog:new()
    dialog:show{
        item = item,
    }
end

function MainView:_promptPlanWishlistItem(item)
    if not item or not item.id then
        return
    end

    local today_s = os.date("%Y-%m-%d", os.time())

    local total_pages
    local percent_finished = 0
    local doc_path = item.doc_path
    if doc_path and doc_path ~= "" then
        local ok_doc, doc_settings = pcall(DocSettings.open, DocSettings, doc_path)
        if ok_doc and doc_settings then
            local pages = doc_settings:readSetting("doc_pages")
            if pages == nil then
                local stats_settings = doc_settings:readSetting("stats")
                if stats_settings and stats_settings.pages and stats_settings.pages ~= 0 then
                    pages = stats_settings.pages
                end
            end
            if pages then
                total_pages = tonumber(pages)
            end
            local pf = doc_settings:readSetting("percent_finished")
            if pf then
                percent_finished = tonumber(pf) or 0
            end
        end
    end
    local can_calc = total_pages and total_pages > 0

    local fields = {
        {
            text = item.title or "",
            hint = _("Title"),
        },
        {
            text = item.author or "",
            hint = _("Author"),
        },
        {
            text = today_s,
            hint = "YYYY-MM-DD",
            description = _("Start date (YYYY-MM-DD)"),
        },
        {
            text = "",
            hint = "YYYY-MM-DD",
            description = _("End date (YYYY-MM-DD)"),
        },
        {
            text = tostring(item.priority or 0),
            hint = _("Priority (number)"),
        },
        {
            text = (item.tags and #item.tags > 0) and table.concat(item.tags, ", ") or "",
            hint = _("Tags (comma-separated)"),
        },
    }

    if can_calc then
        table.insert(fields, {
            text = "",
            hint = _("Daily pages (number)"),
        })
    end

    local dialog
    local button_row = {
        {
            text = _("Cancel"),
            id = "close",
            callback = function()
                UIManager:close(dialog)
            end,
        },
        {
            text = _("Save"),
            is_enter_default = true,
            callback = function()
                local values = dialog:getFields()
                local title = values[1] or ""
                local author = values[2] or ""
                if title == "" then
                    UIManager:show(InfoMessage:new{
                        text = _("Title is required."),
                    })
                    return
                end

                local start_s = values[3] or ""
                local end_s = values[4] or ""
                local prio_s = values[5] or ""
                local tags_text = values[6] or ""
                if end_s == "" then
                    UIManager:show(InfoMessage:new{
                        text = _("End date is required for planned items (YYYY-MM-DD)."),
                    })
                    return
                end
                local norm_start = normalizeDateString(start_s)
                local norm_end = normalizeDateString(end_s)

                if start_s ~= "" and not norm_start then
                    UIManager:show(InfoMessage:new{
                        text = _("Start date must be in YYYY-MM-DD format."),
                    })
                    return
                end
                if not norm_end then
                    UIManager:show(InfoMessage:new{
                        text = _("End date must be in YYYY-MM-DD format."),
                    })
                    return
                end
                if norm_start ~= "" and norm_start > norm_end then
                    UIManager:show(InfoMessage:new{
                        text = _("End date cannot be earlier than start date."),
                    })
                    return
                end

                UIManager:close(dialog)
                local priority = tonumber(prio_s) or 0
                local tags = parseTagsString(tags_text)

                DB.updateItem(item.id, {
                    title = title,
                    author = author,
                    status = "planned",
                    planned_start_date = norm_start ~= "" and norm_start or nil,
                    planned_end_date = norm_end,
                    priority = priority,
                })
                DB.setItemTags(item.id, tags)
                self:_refreshList()
            end,
        },
    }

    if can_calc then
        table.insert(button_row, {
            text = _("Calc. end date"),
            callback = function()
                local values = dialog:getFields()
                local start_val = util.trim(values[3] or "") or ""
                local daily_pages_s = util.trim(values[7] or "") or ""

                if start_val == "" or daily_pages_s == "" then
                    local msg
                    if start_val == "" and daily_pages_s == "" then
                        msg = _("Start date and daily pages are required to calculate end date.")
                    elseif start_val == "" then
                        msg = _("Start date is required to calculate end date.")
                    else
                        msg = _("Daily pages is required to calculate end date.")
                    end
                    UIManager:show(InfoMessage:new{
                        text = msg,
                    })
                    return
                end

                if not start_val:match("^%d%d%d%d%D+%d%d%D+%d%d$") then
                    UIManager:show(InfoMessage:new{
                        text = _("Start date must be in YYYY-MM-DD format."),
                    })
                    return
                end

                local daily_pages = tonumber(daily_pages_s)
                if not daily_pages or daily_pages <= 0 then
                    UIManager:show(InfoMessage:new{
                        text = _("Daily pages must be a positive number."),
                    })
                    return
                end

                if not total_pages or total_pages <= 0 then
                    UIManager:show(InfoMessage:new{
                        text = _("Cannot determine book page count. Please open the book at least once in KOReader."),
                    })
                    return
                end

                local remaining_fraction = 1 - (percent_finished or 0)
                if remaining_fraction < 0 then
                    remaining_fraction = 0
                elseif remaining_fraction > 1 then
                    remaining_fraction = 1
                end
                local remaining_pages = math.floor(total_pages * remaining_fraction + 0.5)
                if remaining_pages <= 0 then
                    remaining_pages = total_pages
                end

                local y, m, d = start_val:match("^(%d%d%d%d)%D+(%d%d)%D+(%d%d)$")
                y, m, d = tonumber(y), tonumber(m), tonumber(d)
                if not (y and m and d) then
                    UIManager:show(InfoMessage:new{
                        text = _("Start date must be in YYYY-MM-DD format."),
                    })
                    return
                end

                local start_ts = os.time{ year = y, month = m, day = d, hour = 12 }
                local days_needed = math.ceil(remaining_pages / daily_pages)
                if days_needed <= 0 then
                    days_needed = 1
                end
                local end_ts = start_ts + (days_needed - 1) * 86400
                local end_str = os.date("%Y-%m-%d", end_ts)
                if dialog.input_fields and dialog.input_fields[4] then
                    dialog.input_fields[4]:setText(end_str)
                end
            end,
        })
    end

    dialog = MultiInputDialog:new{
        title = _("Plan item"),
        fields = fields,
        buttons = {
            button_row,
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function MainView:_promptEditItem(item)
    if not item or not item.id then
        return
    end

    local is_planned = item.status == "planned" or item.status == "started" or item.status == "paused"
    local include_dates = is_planned or item.status == "finished" or item.status == "abandoned"

    local fields = {
        {
            text = item.title or "",
            hint = _("Title"),
        },
        {
            text = item.author or "",
            hint = _("Author"),
        },
    }

    if include_dates then
        table.insert(fields, {
            text = item.planned_start_date or "",
            hint = "YYYY-MM-DD",
            description = _("Start date (YYYY-MM-DD)"),
        })
        table.insert(fields, {
            text = item.planned_end_date or "",
            hint = "YYYY-MM-DD",
            description = _("End date (YYYY-MM-DD)"),
        })
        table.insert(fields, {
            text = tostring(item.priority or 0),
            hint = _("Priority (number)"),
        })
        table.insert(fields, {
            text = (item.tags and #item.tags > 0) and table.concat(item.tags, ", ") or "",
            hint = _("Tags (comma-separated)"),
        })
    else
        table.insert(fields, {
            text = tostring(item.priority or 0),
            hint = _("Priority (number)"),
        })
        table.insert(fields, {
            text = (item.tags and #item.tags > 0) and table.concat(item.tags, ", ") or "",
            hint = _("Tags (comma-separated)"),
        })
    end

    local dialog
    local buttons = {
        {
            {
                text = _("Cancel"),
                id = "close",
                callback = function()
                    UIManager:close(dialog)
                end,
            },
            {
                text = _("Save"),
                is_enter_default = true,
                callback = function()
                    local values = dialog:getFields()
                    local title = values[1] or ""
                    local author = values[2] or ""
                    if title == "" then
                        UIManager:show(InfoMessage:new{
                            text = _("Title is required."),
                        })
                        return
                    end

                    local planned_start_date = item.planned_start_date
                    local planned_end_date = item.planned_end_date
                    local priority = tonumber(item.priority) or 0
                    local tags_text = ""

                    if include_dates then
                        local start_s = values[3] or ""
                        local end_s = values[4] or ""
                        local prio_s = values[5] or ""
                        tags_text = values[6] or ""

                        if is_planned and end_s == "" then
                            UIManager:show(InfoMessage:new{
                                text = _("End date is required for planned items (YYYY-MM-DD)."),
                            })
                            return
                        end
                        local norm_start = normalizeDateString(start_s)
                        local norm_end = normalizeDateString(end_s)

                        if start_s ~= "" and not norm_start then
                            UIManager:show(InfoMessage:new{
                                text = _("Start date must be in YYYY-MM-DD format."),
                            })
                            return
                        end
                        if end_s ~= "" and not norm_end then
                            UIManager:show(InfoMessage:new{
                                text = _("End date must be in YYYY-MM-DD format."),
                            })
                            return
                        end
                        if norm_start ~= "" and norm_end and norm_end ~= "" and norm_start > norm_end then
                            UIManager:show(InfoMessage:new{
                                text = _("End date cannot be earlier than start date."),
                            })
                            return
                        end
                        planned_start_date = norm_start ~= "" and norm_start or nil
                        planned_end_date = (norm_end and norm_end ~= "") and norm_end or nil
                        priority = tonumber(prio_s) or 0
                    else
                        local prio_s = values[3] or ""
                        tags_text = values[4] or ""
                        priority = tonumber(prio_s) or 0
                    end

                    local tags = parseTagsString(tags_text)

                    UIManager:close(dialog)
                    DB.updateItem(item.id, {
                        title = title,
                        author = author,
                        planned_start_date = planned_start_date,
                        planned_end_date = planned_end_date,
                        priority = priority,
                    })
                    DB.setItemTags(item.id, tags)
                    self:_refreshList({ preserve_scroll = true })
                end,
            },
        },
    }

    if include_dates then
        table.insert(buttons[1], {
            text = _("Keep duration"),
            callback = function()
                local original_start = item.planned_start_date
                local original_end = item.planned_end_date
                if not original_start or not original_end then
                    UIManager:show(InfoMessage:new{
                        text = _("Cannot keep the time: original start or end date is missing."),
                    })
                    return
                end

                local y1, m1, d1 = original_start:match("^(%d%d%d%d)%D+(%d%d)%D+(%d%d)$")
                local y2, m2, d2 = original_end:match("^(%d%d%d%d)%D+(%d%d)%D+(%d%d)$")
                if not y1 or not m1 or not d1 or not y2 or not m2 or not d2 then
                    UIManager:show(InfoMessage:new{
                        text = _("Cannot keep the time: original dates are invalid."),
                    })
                    return
                end

                local values = dialog:getFields()
                local start_s = values[3] or ""
                if start_s == "" then
                    UIManager:show(InfoMessage:new{
                        text = _("Start date is required to keep the time."),
                    })
                    return
                end
                local normalized_start = normalizeDateString(start_s)
                if not normalized_start then
                    UIManager:show(InfoMessage:new{
                        text = _("Start date must be in YYYY-MM-DD format."),
                    })
                    return
                end

                local ny, nm, nd = normalized_start:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
                if not ny or not nm or not nd then
                    UIManager:show(InfoMessage:new{
                        text = _("Start date must be in YYYY-MM-DD format."),
                    })
                    return
                end

                local y1n, m1n, d1n = tonumber(y1), tonumber(m1), tonumber(d1)
                local y2n, m2n, d2n = tonumber(y2), tonumber(m2), tonumber(d2)
                local nyn, nmn, ndn = tonumber(ny), tonumber(nm), tonumber(nd)
                if not y1n or not m1n or not d1n or not y2n or not m2n or not d2n or not nyn or not nmn or not ndn then
                    UIManager:show(InfoMessage:new{
                        text = _("Cannot keep the time: dates are invalid."),
                    })
                    return
                end

                local original_start_ts = os.time({ year = y1n, month = m1n, day = d1n, hour = 0, min = 0, sec = 0 })
                local original_end_ts = os.time({ year = y2n, month = m2n, day = d2n, hour = 0, min = 0, sec = 0 })
                local delta = original_end_ts - original_start_ts
                if delta < 0 then
                    UIManager:show(InfoMessage:new{
                        text = _("Cannot keep the time: original end date is earlier than start date."),
                    })
                    return
                end

                local new_start_ts = os.time({ year = nyn, month = nmn, day = ndn, hour = 0, min = 0, sec = 0 })
                local new_end_ts = new_start_ts + delta
                local new_end_s = os.date("%Y-%m-%d", new_end_ts)

                if dialog and dialog.input_fields and dialog.input_fields[4] and dialog.input_fields[4].setText then
                    dialog.input_fields[4]:setText(new_end_s)
                end
            end,
        })
    end

    dialog = MultiInputDialog:new{
        title = _("Edit item"),
        fields = fields,
        buttons = buttons,
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function MainView:_confirmDeleteItem(item)
    if not item or not item.id then
        return
    end

    local message
    if item.title and item.title ~= "" then
        message = string.format(_("Delete '%s'?"), item.title)
    else
        message = _("Delete this item?")
    end

    UIManager:show(ConfirmBox:new{
        text = message,
        ok_text = _("Delete"),
        ok_callback = function()
            DB.deleteItem(item.id)
            self:_refreshList()
        end,
    })
end

function MainView:_editItemNote(item)
    if not item or not item.id then
        return
    end

    local input_dialog
    input_dialog = InputDialog:new{
        title = _("Note"),
        input = item.note or "",
        fullscreen = true,
        condensed = true,
        allow_newline = true,
        add_nav_bar = true,
        save_callback = function(content)
            DB.updateItem(item.id, { note = content })
            item.note = content
            self:_refreshList({ preserve_scroll = true })
            return true
        end,
    }

    UIManager:show(input_dialog)
    input_dialog:onShowKeyboard()
end

function MainView:_showItemNoteDialog(item)
    if not item or not item.id then
        return
    end

    local dialog
    local dialog_width = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9)
    local note_text = item.note or ""
    if note_text == "" then
        note_text = _("(empty)")
    end

    dialog = ButtonDialog:new{
        title = item.title or _("Note"),
        width = dialog_width,
        buttons = {
            {
                {
                    text = _("Edit"),
                    callback = function()
                        if dialog then
                            UIManager:close(dialog)
                        end
                        self:_editItemNote(item)
                    end,
                },
                {
                    text = _("Clear"),
                    callback = function()
                        UIManager:show(ConfirmBox:new{
                            text = _("Clear note?"),
                            ok_text = _("Clear"),
                            ok_callback = function()
                                DB.updateItem(item.id, { note = "" })
                                item.note = ""
                                self:_refreshList({ preserve_scroll = true })
                                if dialog then
                                    UIManager:close(dialog)
                                end
                            end,
                        })
                    end,
                },
                {
                    text = _("Close"),
                    callback = function()
                        if dialog then
                            UIManager:close(dialog)
                        end
                    end,
                },
            },
        },
    }

    dialog:addWidget(LineWidget:new{
        dimen = Geom:new{ w = dialog_width, h = Size.line.thick },
        background = Blitbuffer.COLOR_DARK_GRAY,
    })

    local note_container_width = dialog_width - 2 * Size.padding.large
    local scrollbar_pad = 0
    if ScrollableContainer and ScrollableContainer.getScrollbarWidth then
        scrollbar_pad = ScrollableContainer:getScrollbarWidth()
    end
    local note_width = math.max(10, note_container_width - scrollbar_pad)
    local note_widget = TextBoxWidget:new{
        text = note_text,
        face = Font:getFace("smallinfofont"),
        width = note_width,
    }
    local note_max_height = math.floor(Screen:getHeight() * 0.55)
    local note_scroll = ScrollableContainer:new{
        dimen = Geom:new{ w = note_container_width, h = note_max_height },
        show_parent = dialog,
        note_widget,
    }
    dialog:addWidget(note_scroll)

    UIManager:show(dialog)
end

function MainView:_showPlannedMoveDialog(item)
    if not item or not item.id then
        return
    end

    local dialog
    dialog = ButtonDialog:new{
        title = _("Move"),
        buttons = {
            {
                {
                    text = _("Move to wishlist"),
                    callback = function()
                        DB.moveItemToWishlist(item.id)
                        self:_refreshList()
                        if dialog then
                            UIManager:close(dialog)
                        end
                    end,
                },
            },
            {
                {
                    text = _("Mark as finished"),
                    callback = function()
                        DB.updateItem(item.id, { status = "finished" })
                        item.status = "finished"
                        self:_refreshList()
                        if dialog then
                            UIManager:close(dialog)
                        end
                    end,
                },
            },
            {
                {
                    text = _("Mark as abandoned (DNF)"),
                    callback = function()
                        DB.updateItem(item.id, { status = "abandoned" })
                        item.status = "abandoned"
                        self:_refreshList()
                        if dialog then
                            UIManager:close(dialog)
                        end
                    end,
                },
            },
            {
                {
                    text = ((tonumber(item.is_hidden) or 0) == 1) and _("Show on calendar") or _("Hide from calendar"),
                    callback = function()
                        local currently_hidden = (tonumber(item.is_hidden) or 0) == 1
                        DB.updateItem(item.id, { is_hidden = not currently_hidden })
                        item.is_hidden = currently_hidden and 0 or 1
                        self:_refreshList({ preserve_scroll = true })
                        if dialog then
                            UIManager:close(dialog)
                        end
                    end,
                },
            },
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        if dialog then
                            UIManager:close(dialog)
                        end
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

function MainView:_showArchiveMoveDialog(item)
    if not item or not item.id then
        return
    end

    local dialog
    dialog = ButtonDialog:new{
        title = _("Move"),
        buttons = {
            {
                {
                    text = _("Move to wishlist"),
                    callback = function()
                        DB.moveItemToWishlist(item.id)
                        self:_refreshList()
                        if dialog then
                            UIManager:close(dialog)
                        end
                    end,
                },
            },
            {
                {
                    text = _("Plan"),
                    callback = function()
                        if dialog then
                            UIManager:close(dialog)
                        end
                        self:_promptPlanWishlistItem(item)
                    end,
                },
            },
            {
                {
                    text = ((tonumber(item.is_hidden) or 0) == 1) and _("Show on calendar") or _("Hide from calendar"),
                    callback = function()
                        local currently_hidden = (tonumber(item.is_hidden) or 0) == 1
                        DB.updateItem(item.id, { is_hidden = not currently_hidden })
                        item.is_hidden = currently_hidden and 0 or 1
                        self:_refreshList({ preserve_scroll = true })
                        if dialog then
                            UIManager:close(dialog)
                        end
                    end,
                },
            },
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        if dialog then
                            UIManager:close(dialog)
                        end
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

function MainView:_showItemActions(item)
    if not item then
        return
    end

    local is_planned_like = item.status == "planned" or item.status == "started" or item.status == "paused"
    local is_wishlist = item.status == "wishlist"
    local is_archive_tab = self.active_tab == "archive"
    local is_archive_item = item.status == "finished" or item.status == "abandoned"

    local dialog
    local first_row = {}

    if item.doc_path and item.doc_path ~= "" then
        table.insert(first_row, {
            text = _("Open"),
            callback = function()
                if dialog then
                    UIManager:close(dialog)
                end
                FileManager:openFile(item.doc_path)
            end,
        })
    end

    table.insert(first_row, {
        text = _("Edit"),
        callback = function()
            if dialog then
                UIManager:close(dialog)
            end
            self:_promptEditItem(item)
        end,
    })

    table.insert(first_row, {
        text = _("Delete"),
        callback = function()
            if dialog then
                UIManager:close(dialog)
            end
            self:_confirmDeleteItem(item)
        end,
    })

    local buttons
    if is_planned_like then
        buttons = {
            first_row,
            {
                {
                    text = _("Note"),
                    callback = function()
                        if dialog then
                            UIManager:close(dialog)
                        end
                        self:_showItemNoteDialog(item)
                    end,
                },
                {
                    text = _("Move"),
                    callback = function()
                        if dialog then
                            UIManager:close(dialog)
                        end
                        self:_showPlannedMoveDialog(item)
                    end,
                },
                {
                    text = _("Close"),
                    callback = function()
                        if dialog then
                            UIManager:close(dialog)
                        end
                    end,
                },
            },
        }
    elseif is_wishlist then
        buttons = {
            first_row,
            {
                {
                    text = _("Note"),
                    callback = function()
                        if dialog then
                            UIManager:close(dialog)
                        end
                        self:_showItemNoteDialog(item)
                    end,
                },
                {
                    text = _("Move"),
                    callback = function()
                        if dialog then
                            UIManager:close(dialog)
                        end
                        self:_showWishlistMoveDialog(item)
                    end,
                },
                {
                    text = _("Close"),
                    callback = function()
                        if dialog then
                            UIManager:close(dialog)
                        end
                    end,
                },
            },
        }
    else
        if is_archive_tab and is_archive_item then
            buttons = {
                first_row,
                {
                    {
                        text = _("Note"),
                        callback = function()
                            if dialog then
                                UIManager:close(dialog)
                            end
                            self:_showItemNoteDialog(item)
                        end,
                    },
                    {
                        text = _("Move"),
                        callback = function()
                            if dialog then
                                UIManager:close(dialog)
                            end
                            self:_showArchiveMoveDialog(item)
                        end,
                    },
                    {
                        text = _("Close"),
                        callback = function()
                            if dialog then
                                UIManager:close(dialog)
                            end
                        end,
                    },
                },
            }
        else
            buttons = {
                first_row,
                {
                    {
                        text = _("Note"),
                        callback = function()
                            if dialog then
                                UIManager:close(dialog)
                            end
                            self:_showItemNoteDialog(item)
                        end,
                    },
                    {
                        text = _("Close"),
                        callback = function()
                            if dialog then
                                UIManager:close(dialog)
                            end
                        end,
                    },
                },
            }
        end
    end

    dialog = ButtonDialog:new{
        title = item.title or "",
        buttons = buttons,
    }
    UIManager:show(dialog)
end

function MainView:onClose()
    UIManager:close(self)
    UIManager:setDirty(nil, "full")
    return true
end

return MainView
