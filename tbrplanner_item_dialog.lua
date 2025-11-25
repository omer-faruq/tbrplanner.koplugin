local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")
local VerticalGroup = require("ui/widget/verticalgroup")
local TextWidget = require("ui/widget/textwidget")
local Size = require("ui/size")
local Font = require("ui/font")
local Screen = require("device").screen
local FileManager = require("apps/filemanager/filemanager")
local _ = require("gettext")

local ItemDialog = {}
ItemDialog.__index = ItemDialog

function ItemDialog:show(opts)
    local item = opts.item or {}

    local lines = {}
    if opts.selected_date and opts.selected_date ~= "" then
        table.insert(lines, opts.selected_date)
    end
    if item.title and item.title ~= "" then
        table.insert(lines, item.title)
    end
    if item.author and item.author ~= "" then
        table.insert(lines, item.author)
    end
    if item.status and item.status ~= "" then
        table.insert(lines, string.format("%s: %s", _("Status"), item.status))
    end
    if item.priority ~= nil then
        table.insert(lines, string.format("%s: %d", _("Priority"), tonumber(item.priority) or 0))
    end
    if item.planned_start_date or item.planned_end_date then
        local date_text
        if item.planned_start_date and item.planned_end_date then
            date_text = string.format("%s - %s", item.planned_start_date, item.planned_end_date)
        else
            date_text = item.planned_start_date or item.planned_end_date
        end
        table.insert(lines, date_text)
    end
    if item.doc_path and item.doc_path ~= "" then
        table.insert(lines, item.doc_path)
    end

    local title_widget = TextWidget:new{
        text = table.concat(lines, "\n"),
        face = Font:getFace("smallinfofont"),
    }

    local rows = {}

    if item.doc_path and item.doc_path ~= "" then
        table.insert(rows, {
            {
                text = _("Open"),
                callback = function()
                    UIManager:close(self.dialog)
                    FileManager:openFile(item.doc_path)
                end,
            },
        })
    end

    table.insert(rows, {
        {
            text = _("Close"),
            callback = function()
                UIManager:close(self.dialog)
            end,
        },
    })

    local content = VerticalGroup:new{
        title_widget,
    }

    self.dialog = ButtonDialog:new{
        title = _("Book"),
        body = content,
        buttons = rows,
        width = Screen:getWidth() * 0.8,
    }

    UIManager:show(self.dialog)
end

function ItemDialog:new(o)
    o = o or {}
    setmetatable(o, self)
    return o
end

return ItemDialog
