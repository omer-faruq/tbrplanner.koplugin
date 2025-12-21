local BD = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local FocusManager = require("ui/widget/focusmanager")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local CenterContainer = require("ui/widget/container/centercontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local Device = require("device")
local datetime = require("datetime")
local GestureRange = require("ui/gesturerange")
local InfoMessage = require("ui/widget/infomessage")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local DB = require("tbrplanner_db")
local ItemDialog = require("tbrplanner_item_dialog")
local FileManager = require("apps/filemanager/filemanager")
local _ = require("gettext")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local InputDialog = require("ui/widget/inputdialog")
local TextBoxWidget = require("ui/widget/textboxwidget")
local ScrollableContainer = require("ui/widget/container/scrollablecontainer")
local LineWidget = require("ui/widget/linewidget")

local Screen = Device.screen
local Input = Device.input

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

local function formatStatusTitle(status, title)
    local t = title or ""
    if status == "finished" then
        return t ~= "" and ("✔ " .. t) or "✔"
    elseif status == "abandoned" then
        return t ~= "" and ("❌ " .. t) or "❌"
    end
    return t
end

local CalendarDay = InputContainer:extend{
    daynum = nil,
    items = nil,
    filler = false,
    width = nil,
    height = nil,
    border = 0,
    is_today = false,
    is_past = false,
    font_face = "xx_smallinfofont",
    font_size = nil,
}

function CalendarDay:init()
    self.dimen = Geom:new{ w = self.width, h = self.height }
    self.items = self.items or {}

    if self.filler then
        local empty = VerticalGroup:new{}
        self[1] = FrameContainer:new{
            padding = 0,
            bordersize = 0,
            width = self.width,
            height = self.height,
            empty,
        }
        return
    end

    self.ges_events.Tap = {
        GestureRange:new{
            ges = "tap",
            range = self.dimen,
        },
    }

    local face = Font:getFace(self.font_face, self.font_size)
    local day_text = TextWidget:new{
        text = tostring(self.daynum or ""),
        face = face,
        fgcolor = self.is_past and Blitbuffer.COLOR_GRAY or Blitbuffer.COLOR_BLACK,
        padding = 0,
        bold = true,
    }

    local inner = VerticalGroup:new{}

    inner:addWidget(day_text)

    local border_color = Blitbuffer.COLOR_BLACK
    if self.is_today then
        border_color = Blitbuffer.COLOR_GRAY_7
    end

    self[1] = FrameContainer:new{
        padding = 0,
        bordersize = self.border or 0,
        color = border_color,
        width = self.width,
        height = self.height,
        inner,
    }
end

function CalendarDay:onTap()
    if self.callback then
        self.callback(self)
    end
    return true
end

-- Set of { font color, background color } used for item spans
local SPAN_COLORS_RGB = {
    { Blitbuffer.COLOR_BLACK, Blitbuffer.colorFromName("red") },
    { Blitbuffer.COLOR_BLACK, Blitbuffer.colorFromName("orange") },
    { Blitbuffer.COLOR_BLACK, Blitbuffer.colorFromName("yellow") },
    { Blitbuffer.COLOR_BLACK, Blitbuffer.colorFromName("green") },
    { Blitbuffer.COLOR_BLACK, Blitbuffer.colorFromName("olive") },
    { Blitbuffer.COLOR_BLACK, Blitbuffer.colorFromName("cyan") },
    { Blitbuffer.COLOR_BLACK, Blitbuffer.colorFromName("blue") },
    { Blitbuffer.COLOR_BLACK, Blitbuffer.colorFromName("purple") },
}

local CalendarWeek = InputContainer:extend{
    width = nil,
    height = nil,
    day_width = 0,
    day_padding = 0,
    day_border = 0,
    nb_item_spans = 3,
    span_height = nil,
    font_face = "xx_smallinfofont",
    font_size = 0,
}

function CalendarWeek:init()
    self.calday_widgets = {}
    self.days_items = {}
    self.extra_by_day = {}
end

function CalendarWeek:addDay(calday_widget)
    table.insert(self.calday_widgets, calday_widget)

    local prev_day_index = #self.days_items
    local prev_day_items = prev_day_index > 0 and self.days_items[prev_day_index] or nil
    local this_day_index = prev_day_index + 1
    local this_day_items = {}
    self.days_items[this_day_index] = this_day_items

    calday_widget.items = calday_widget.items or {}
    local nb_items = #calday_widget.items

    if calday_widget.filler then
        self.extra_by_day[this_day_index] = 0
        for i = 1, self.nb_item_spans do
            this_day_items[i] = false
        end
        return
    end

    if nb_items > self.nb_item_spans then
        self.extra_by_day[this_day_index] = nb_items - self.nb_item_spans
    else
        self.extra_by_day[this_day_index] = 0
    end

    for i = 1, self.nb_item_spans do
        local item = calday_widget.items[i]
        if item then
            this_day_items[i] = {
                id = item.id,
                status = item.status,
                title = formatStatusTitle(item.status, item.title),
                author = item.author or "",
                span_days = 1,
                start_day = this_day_index,
            }
        else
            this_day_items[i] = false
        end
    end

    if prev_day_items then
        -- Merge continuation from previous day when the same item id appears
        for prev_slot = 1, #prev_day_items do
            local prev_item = prev_day_items[prev_slot]
            if prev_item then
                for this_slot = 1, #this_day_items do
                    local this_item = this_day_items[this_slot]
                    if this_item and this_item.id == prev_item.id then
                        this_item.start_day = prev_item.start_day
                        this_item.span_days = prev_item.span_days + 1
                        -- Update span_days in all previous days for this item
                        for back = 1, prev_item.span_days do
                            local day_items_back = self.days_items[this_day_index - back]
                            if day_items_back and day_items_back[prev_slot] then
                                day_items_back[prev_slot].span_days = this_item.span_days
                            end
                        end
                        if this_slot ~= prev_slot then
                            this_day_items[this_slot], this_day_items[prev_slot] = this_day_items[prev_slot], this_day_items[this_slot]
                        end
                        break
                    end
                end
            end
        end
    end
end

function CalendarWeek:update()
    self.dimen = Geom:new{ w = self.width, h = self.height }

    local day_container = HorizontalGroup:new{
        dimen = self.dimen:copy(),
    }
    for idx, calday in ipairs(self.calday_widgets) do
        day_container:addWidget(calday)
        if idx < #self.calday_widgets then
            day_container:addWidget(HorizontalSpan:new{ width = self.day_padding })
        end
    end

    local overlaps = OverlapGroup:new{
        dimen = self.dimen:copy(),
    }
    table.insert(overlaps, day_container)

    local bspan_margin_h = Size.margin.tiny + self.day_border
    local bspan_margin_v = Size.margin.tiny
    local bspan_padding_h = Size.padding.tiny
    local bspan_border = Size.border.thin

    local inner_font_face = Font:getFace(self.font_face, self.font_size)

    -- Position spans so that we have one row for day number and nb_item_spans rows for items,
    -- with bars starting from near the bottom of the cell (as before).
    local offset_y_fixup = self.height - self.span_height * (self.nb_item_spans + 1) - bspan_margin_v

    for col, day_items in ipairs(self.days_items) do
        for row, item in ipairs(day_items) do
            if item and item.start_day == col then
                local colors = SPAN_COLORS_RGB
                local idx = ((item.id or 0) % #colors) + 1
                local fgcolor, bgcolor = unpack(colors[idx])

                if item.status == "finished" or item.status == "abandoned" then
                    fgcolor = Blitbuffer.COLOR_DARK_GRAY
                    bgcolor = Blitbuffer.COLOR_WHITE
                end

                local offset_x = (col - 1) * (self.day_width + self.day_padding)
                local offset_y = row * self.span_height + offset_y_fixup
                local width = item.span_days * self.day_width + self.day_padding * (item.span_days - 1)

                local label = item.title or ""
                if item.author and item.author ~= "" then
                    if label ~= "" then
                        label = label .. " — " .. item.author
                    else
                        label = item.author
                    end
                end

                local span_w = FrameContainer:new{
                    width = width,
                    height = self.span_height,
                    margin = 0,
                    bordersize = 0,
                    padding_top = bspan_margin_v,
                    padding_bottom = bspan_margin_v,
                    padding_left = bspan_margin_h,
                    padding_right = bspan_margin_h,
                    overlap_offset = { offset_x, offset_y },
                    FrameContainer:new{
                        width = width - 2 * bspan_margin_h,
                        height = self.span_height - 2 * bspan_margin_v,
                        margin = 0,
                        padding = 0,
                        bordersize = bspan_border,
                        background = bgcolor,
                        CenterContainer:new{
                            dimen = Geom:new{
                                w = width - 2 * (bspan_margin_h + bspan_border),
                                h = self.span_height - 2 * (bspan_margin_v + bspan_border),
                            },
                            TextWidget:new{
                                text = BD.auto(label),
                                max_width = width - 2 * (bspan_margin_h + bspan_border + bspan_padding_h),
                                face = inner_font_face,
                                padding = 0,
                                fgcolor = fgcolor,
                            },
                        },
                    },
                }
                table.insert(overlaps, span_w)
            end
        end
    end

    -- Extra "+N" label for days with more than nb_item_spans items
    for col, extra in ipairs(self.extra_by_day) do
        if extra and extra > 0 then
            local extra_text = TextWidget:new{
                text = string.format("+%d", extra),
                face = Font:getFace(self.font_face, self.font_size),
                fgcolor = Blitbuffer.COLOR_BLACK,
                padding = 0,
                bold = true,
            }
            local label_size = extra_text:getSize()
            local box_padding = Size.padding.tiny
            local box_border = Size.border.thin
            local box_full_w = label_size.w + 2 * (box_padding + box_border)
            -- Place +N box in the top-right corner of the day cell, next to the day number.
            local offset_x = (col - 1) * (self.day_width + self.day_padding)
                              + self.day_width - box_full_w - Size.padding.tiny
            local offset_y = Size.padding.tiny

            local extra_frame = FrameContainer:new{
                padding = box_padding,
                bordersize = box_border,
                background = Blitbuffer.COLOR_GRAY_E,
                overlap_offset = { offset_x, offset_y },
                extra_text,
            }
            table.insert(overlaps, extra_frame)
        end
    end

    self[1] = overlaps
end

local CalendarView = FocusManager:extend{
    start_day_of_week = 2,
    title = _("TBR Planner"),
    width = nil,
    height = nil,
    cur_month = nil,
    weekdays = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" },
    filters = nil,
}

function CalendarView:init()
    self.dimen = Geom:new{
        w = self.width or Screen:getWidth(),
        h = self.height or Screen:getHeight(),
    }

    self.filters = self.filters or {}
    self.filters.include_abandoned = true

    if Device:hasKeys() then
        self.key_events.Close = { { Input.group.Back } }
        self.key_events.NextMonth = { { Input.group.PgFwd } }
        self.key_events.PrevMonth = { { Input.group.PgBack } }
    end

    if Device:isTouchDevice() then
        self.ges_events.Swipe = {
            GestureRange:new{
                ges = "swipe",
                range = self.dimen,
            },
        }
    end

    self.outer_padding = Size.padding.large
    self.inner_padding = Size.padding.small

    if not self.cur_month then
        self.cur_month = tostring(os.date("%Y-%m", os.time()))
    end

    self.content_width = self.dimen.w - 2 * self.outer_padding
    self.day_width = math.floor((self.content_width - 6 * self.inner_padding) * (1 / 7))
    self.outer_padding = math.floor((self.dimen.w - 7 * self.day_width - 6 * self.inner_padding) * 0.5)

    local chevron_left = "chevron.left"
    local chevron_right = "chevron.right"
    if BD.mirroredUILayout() then
        chevron_left, chevron_right = chevron_right, chevron_left
    end

    self.page_info_left = Button:new{
        icon = chevron_left,
        callback = function() self:prevMonth() end,
        bordersize = 0,
        show_parent = self,
    }
    self.page_info_right = Button:new{
        icon = chevron_right,
        callback = function() self:nextMonth() end,
        bordersize = 0,
        show_parent = self,
    }

    self.page_info_text = TextWidget:new{
        text = "",
        face = Font:getFace("smalltfont"),
        bold = true,
    }

    self.page_info = HorizontalGroup:new{
        self.page_info_left,
        HorizontalSpan:new{ width = Size.padding.default },
        self.page_info_text,
        HorizontalSpan:new{ width = Size.padding.default },
        self.page_info_right,
    }

    self.title_bar = TitleBar:new{
        fullscreen = true,
        width = self.dimen.w,
        align = "left",
        title = self.title,
        title_h_padding = self.outer_padding,
        close_callback = function() self:onClose() end,
        show_parent = self,
    }

    self.day_names = HorizontalGroup:new{}
    self.day_names:addWidget(HorizontalSpan:new{ width = self.outer_padding })
    for i = 0, 6 do
        local dayname = TextWidget:new{
            text = datetime.shortDayOfWeekTranslation[self.weekdays[(self.start_day_of_week - 1 + i) % 7 + 1]],
            face = Font:getFace("xx_smallinfofont"),
            bold = true,
        }
        self.day_names:addWidget(FrameContainer:new{
            padding = 0,
            bordersize = 0,
            CenterContainer:new{
                dimen = Geom:new{ w = self.day_width, h = dayname:getSize().h },
                dayname,
            },
        })
        if i < 6 then
            self.day_names:addWidget(HorizontalSpan:new{ width = self.inner_padding })
        end
    end

    local available_height = self.dimen.h - self.title_bar:getHeight() - self.page_info:getSize().h - self.day_names:getSize().h
    self.week_height = math.floor((available_height - 7 * self.inner_padding) * (1 / 6))

    self.nb_item_spans = 3
    self.day_border = Size.border.default
    self.span_height = math.floor((self.week_height - 2 * self.day_border) * (1 / (self.nb_item_spans + 1)))
    self.span_font_size = 14

    self.main_content = VerticalGroup:new{}

    self:_populateItems()

    local content = VerticalGroup:new{
        align = "left",
        self.title_bar,
        HorizontalGroup:new{
            HorizontalSpan:new{ width = self.outer_padding },
            self.page_info,
        },
        self.day_names,
        HorizontalGroup:new{
            HorizontalSpan:new{ width = self.outer_padding },
            self.main_content,
        },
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

    UIManager:setDirty(self, function()
        return "ui", self.dimen
    end)
end

function CalendarView:_getMonthBounds()
    local cur_month = tostring(self.cur_month or "")
    local y, m = cur_month:match("^(%d%d%d%d)%-(%d%d)$")
    if not y or not m then
        local now = os.time()
        y = tostring(os.date("%Y", now))
        m = tostring(os.date("%m", now))
    end
    y = tonumber(tostring(y))
    m = tonumber(tostring(m))
    if not y or not m then
        local now = os.time()
        y = tonumber(tostring(os.date("%Y", now)))
        m = tonumber(tostring(os.date("%m", now)))
    end
    if not y or not m then
        return os.time(), os.time()
    end

    local month_start_ts = os.time({ year = y, month = m, day = 1, hour = 0, min = 0, sec = 0 })
    local next_year = (m == 12) and (y + 1) or y
    local next_month = (m == 12) and 1 or (m + 1)
    local next_month_ts = os.time({ year = next_year, month = next_month, day = 1, hour = 0, min = 0, sec = 0 })
    local month_end_ts = next_month_ts - 86400
    return month_start_ts, month_end_ts
end

function CalendarView:_populateItems()
    self.main_content:clear()

    local month_start_ts, _ = self:_getMonthBounds()
    local month_start_date = os.date("*t", month_start_ts)

    local month_text = datetime.longMonthTranslation[tostring(os.date("%B", month_start_ts))] .. tostring(os.date(" %Y", month_start_ts))
    self.page_info_text:setText(month_text)
    self.page_info:resetLayout()

    local items_by_day = DB.getPlannedItemsByMonth(self.cur_month, self.filters or {})

    self.main_content:addWidget(VerticalSpan:new{ width = self.inner_padding })

    local today_s = os.date("%Y-%m-%d", os.time())

    local cur_ts = month_start_ts
    local cur_date = month_start_date
    local this_month = cur_date.month
    local current_week
    self.weeks = {}

    while true do
        cur_date = os.date("*t", cur_ts)
        if cur_date.month ~= this_month then
            break
        end

        if not current_week or cur_date.wday == self.start_day_of_week then
            if current_week then
                self.main_content:addWidget(VerticalSpan:new{ width = self.inner_padding })
            end
            current_week = CalendarWeek:new{
                height = self.week_height,
                width = self.content_width,
                day_width = self.day_width,
                day_padding = self.inner_padding,
                day_border = self.day_border,
                nb_item_spans = self.nb_item_spans,
                span_height = self.span_height,
                font_face = "xx_smallinfofont",
                font_size = self.span_font_size,
            }
            table.insert(self.weeks, current_week)
            self.main_content:addWidget(current_week)

            if cur_date.wday ~= self.start_day_of_week then
                local day = self.start_day_of_week
                while day ~= cur_date.wday do
                    local filler_day = CalendarDay:new{
                        filler = true,
                        daynum = "",
                        items = {},
                        width = self.day_width,
                        height = self.week_height,
                        border = self.day_border,
                        is_past = false,
                        is_today = false,
                        font_face = "xx_smallinfofont",
                        font_size = self.span_font_size,
                    }
                    current_week:addDay(filler_day)
                    if day == 7 then
                        day = 1
                    else
                        day = day + 1
                    end
                end
            end
        end

        local day_s = os.date("%Y-%m-%d", cur_ts)
        local is_today = day_s == today_s
        local is_past = day_s < today_s
        local day_items = items_by_day[day_s] or {}

        local calendar_day = CalendarDay:new{
            daynum = cur_date.day,
            items = day_items,
            width = self.day_width,
            height = self.week_height,
            border = self.day_border,
            is_past = is_past,
            is_today = is_today,
            font_face = "xx_smallinfofont",
            font_size = self.span_font_size,
        }

        calendar_day.callback = function()
            self:_showDayItems(day_s, day_items)
        end

        current_week:addDay(calendar_day)

        cur_ts = cur_ts + 86400
    end

    if self.weeks then
        for _, week in ipairs(self.weeks) do
            week:update()
        end
    end

    UIManager:setDirty(self, function()
        return "ui", self.dimen
    end)
end

function CalendarView:_promptAddItemForDay(day_s)
    local dialog
    dialog = MultiInputDialog:new{
        title = _("New planned item"),
        fields = {
            {
                text = "",
                hint = _("Title"),
                description = _("Title"),
            },
            {
                text = "",
                hint = _("Author"),
                description = _("Author"),
            },
            {
                text = day_s,
                hint = "YYYY-MM-DD",
                description = _("Start date (YYYY-MM-DD)"),
            },
            {
                text = "",
                hint = "YYYY-MM-DD",
                description = _("End date (YYYY-MM-DD)"),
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

                        local start_s = values[3] or ""
                        local end_s = values[4] or ""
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

                        local opts = {
                            title = title,
                            author = author,
                            priority = 0,
                            status = "planned",
                        }
                        opts.planned_start_date = norm_start ~= "" and norm_start or nil
                        opts.planned_end_date = norm_end

                        UIManager:close(dialog)
                        DB.insertItem(opts)
                        self:_populateItems()
                        UIManager:setDirty(self, "full")
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function CalendarView:_showDayItems(day_s, items)
    items = items or {}

    local rows = {}

    table.insert(rows, {
        {
            text ="+ ".._("New"),
            callback = function()
                self:_promptAddItemForDay(day_s)
            end,
        },
    })

    for _, item in ipairs(items) do
        local label = formatStatusTitle(item.status, item.title)
        if item.author and item.author ~= "" then
            label = string.format("%s (%s)", label, item.author)
        end
        local is_archived = item.status == "finished" or item.status == "abandoned"
        table.insert(rows, {
            {
                text = label,
                enabled = not is_archived,
                allow_tap_when_disabled = is_archived,
                callback = function()
                    self:_showSingleItem(day_s, item)
                end,
            },
        })
    end

    UIManager:show(ButtonDialog:new{
        title = day_s,
        buttons = rows,
    })
end

function CalendarView:_showSingleItem(day_s, item)
    if not item then
        return
    end

    local is_planned_like = item.status == "planned" or item.status == "started" or item.status == "paused"

    local dialog_title = formatStatusTitle(item.status, item.title)

    local function show_details()
        local d = ItemDialog:new()
        d:show{
            item = item,
            selected_date = day_s,
        }
    end

    local function prompt_edit()
        if not item.id then
            return
        end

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

        if is_planned_like then
            table.insert(fields, {
                text = item.start_date or "",
                hint = "YYYY-MM-DD",
                description = _("Start date (YYYY-MM-DD)"),
            })
            table.insert(fields, {
                text = item.end_date or "",
                hint = "YYYY-MM-DD",
                description = _("End date (YYYY-MM-DD)"),
            })
        end

        local edit_dialog
        local buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(edit_dialog)
                    end,
                },
                {
                    text = _("Save"),
                    is_enter_default = true,
                    callback = function()
                        local values = edit_dialog:getFields()
                        local title = values[1] or ""
                        local author = values[2] or ""
                        if title == "" then
                            UIManager:show(InfoMessage:new{
                                text = _("Title is required."),
                            })
                            return
                        end

                        local planned_start_date = item.start_date
                        local planned_end_date = item.end_date

                        if is_planned_like then
                            local start_s = values[3] or ""
                            local end_s = values[4] or ""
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
                            planned_start_date = norm_start ~= "" and norm_start or nil
                            planned_end_date = norm_end
                        end

                        UIManager:close(edit_dialog)
                        DB.updateItem(item.id, {
                            title = title,
                            author = author,
                            planned_start_date = planned_start_date,
                            planned_end_date = planned_end_date,
                        })
                        self:_populateItems()
                        UIManager:setDirty(self, "full")
                    end,
                },
            },
        }

        if is_planned_like then
            table.insert(buttons[1], {
                text = _("Keep duration"),
                callback = function()
                    local original_start = item.start_date
                    local original_end = item.end_date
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

                    local values = edit_dialog:getFields()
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

                    if edit_dialog and edit_dialog.input_fields and edit_dialog.input_fields[4] and edit_dialog.input_fields[4].setText then
                        edit_dialog.input_fields[4]:setText(new_end_s)
                    end
                end,
            })
        end

        edit_dialog = MultiInputDialog:new{
            title = _("Edit item"),
            fields = fields,
            buttons = buttons,
        }
        UIManager:show(edit_dialog)
        edit_dialog:onShowKeyboard()
    end

    local function edit_note()
        if not item.id then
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
                self:_populateItems()
                UIManager:setDirty(self, "full")
                return true
            end,
        }

        UIManager:show(input_dialog)
        input_dialog:onShowKeyboard()
    end

    local function show_note()
        if not item.id then
            return
        end

        local dialog
        local dialog_width = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9)
        local note_text = item.note or ""
        if note_text == "" then
            note_text = _("(empty)")
        end

        dialog = ButtonDialog:new{
            title = dialog_title ~= "" and dialog_title or _("Note"),
            width = dialog_width,
            buttons = {
                {
                    {
                        text = _("Edit"),
                        callback = function()
                            if dialog then
                                UIManager:close(dialog)
                            end
                            edit_note()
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
                                    self:_populateItems()
                                    UIManager:setDirty(self, "full")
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

    local function confirm_delete()
        if not item.id then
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
                self:_populateItems()
                UIManager:setDirty(self, "full")
            end,
        })
    end

    local function move_to_wishlist()
        if not item.id then
            return
        end
        DB.moveItemToWishlist(item.id)
        self:_populateItems()
        UIManager:setDirty(self, "full")
    end

    local function mark_complete()
        if not item.id then
            return
        end
        DB.updateItem(item.id, { status = "finished" })
        item.status = "finished"
        self:_populateItems()
        UIManager:setDirty(self, "full")
    end

    local function mark_dnf()
        if not item.id then
            return
        end
        DB.updateItem(item.id, { status = "abandoned" })
        item.status = "abandoned"
        self:_populateItems()
        UIManager:setDirty(self, "full")
    end

    local function show_move_dialog()
        local d
        d = ButtonDialog:new{
            title = _("Move"),
            buttons = {
                {
                    {
                        text = _("Move to wishlist"),
                        callback = function()
                            UIManager:close(d)
                            move_to_wishlist()
                        end,
                    },
                },
                {
                    {
                        text = _("Mark as finished"),
                        callback = function()
                            UIManager:close(d)
                            mark_complete()
                        end,
                    },
                },
                {
                    {
                        text = _("Mark as abandoned (DNF)"),
                        callback = function()
                            UIManager:close(d)
                            mark_dnf()
                        end,
                    },
                },
                {
                    {
                        text = ((tonumber(item.is_hidden) or 0) == 1) and _("Show on calendar") or _("Hide from calendar"),
                        callback = function()
                            local currently_hidden = (tonumber(item.is_hidden) or 0) == 1
                            UIManager:close(d)
                            DB.updateItem(item.id, { is_hidden = not currently_hidden })
                            item.is_hidden = currently_hidden and 0 or 1
                            self:_populateItems()
                            UIManager:setDirty(self, "full")
                        end,
                    },
                },
                {
                    {
                        text = _("Cancel"),
                        callback = function()
                            UIManager:close(d)
                        end,
                    },
                },
            },
        }
        UIManager:show(d)
    end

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
            prompt_edit()
        end,
    })

    table.insert(first_row, {
        text = _("Delete"),
        callback = function()
            if dialog then
                UIManager:close(dialog)
            end
            confirm_delete()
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
                        show_note()
                    end,
                },
                {
                    text = _("Move"),
                    callback = function()
                        if dialog then
                            UIManager:close(dialog)
                        end
                        show_move_dialog()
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
                        show_note()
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

    dialog = ButtonDialog:new{
        title = dialog_title ~= "" and dialog_title or day_s,
        buttons = buttons,
    }
    UIManager:show(dialog)
end

function CalendarView:nextMonth()
    local y, m = tostring(self.cur_month or ""):match("^(%d%d%d%d)%-(%d%d)$")
    if not y or not m then
        return
    end
    y = tonumber(tostring(y))
    m = tonumber(tostring(m))
    if not y or not m then
        return
    end
    m = m + 1
    if m > 12 then
        m = 1
        y = y + 1
    end
    self.cur_month = string.format("%04d-%02d", y, m)
    self:_populateItems()
    UIManager:setDirty(self, "full")
end

function CalendarView:prevMonth()
    local y, m = tostring(self.cur_month or ""):match("^(%d%d%d%d)%-(%d%d)$")
    if not y or not m then
        return
    end
    y = tonumber(tostring(y))
    m = tonumber(tostring(m))
    if not y or not m then
        return
    end
    m = m - 1
    if m < 1 then
        m = 12
        y = y - 1
    end
    self.cur_month = string.format("%04d-%02d", y, m)
    self:_populateItems()
    UIManager:setDirty(self, "full")
end

function CalendarView:onNextMonth()
    self:nextMonth()
    return true
end

function CalendarView:onPrevMonth()
    self:prevMonth()
    return true
end

function CalendarView:onSwipe(_, ges_ev)
    local direction = BD.flipDirectionIfMirroredUILayout(ges_ev.direction)
    if direction == "west" then
        self:nextMonth()
        return true
    elseif direction == "east" then
        self:prevMonth()
        return true
    elseif direction == "south" then
        self:onClose()
        return true
    end
    return false
end

function CalendarView:onClose()
    UIManager:close(self)
    UIManager:setDirty(nil, "full")
    return true
end

return CalendarView
