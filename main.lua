local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local InfoMessage = require("ui/widget/infomessage")
local _ = require("gettext")
local MainView = require("tbrplanner_mainview")
local DB = require("tbrplanner_db")
local logger = require("logger")
local util = require("util")
local DocSettings = require("docsettings")

local TbrPlanner = InputContainer:new{
    name = "tbrplanner",
    is_doc_only = false,
}

function TbrPlanner:init()
    if self.ui and self.ui.menu and self.ui.menu.registerToMainMenu then
        self.ui.menu:registerToMainMenu(self)
    end
    DB.init()

    -- Register FileManager integrations with a few delays to ensure FileManager is ready
    UIManager:scheduleIn(0.5, function()
        self:addFileDialogButtons()
    end)
    UIManager:scheduleIn(2, function()
        self:addFileDialogButtons()
    end)
    UIManager:scheduleIn(5, function()
        self:addFileDialogButtons()
    end)

    self:patchFileManagerForMultiSelect()

    UIManager:scheduleIn(3, function()
        self:checkTodayPlannedPrompt()
    end)
end

function TbrPlanner:addToMainMenu(menu_items)
    menu_items.tbrplanner = {
        sorting_hint = "tools",
        text = _("TBR Planner"),
        callback = function()
            UIManager:show(MainView:new{
                active_tab = "planned",
                filters = {},
            })
        end,
    }
end

-- Parse tags from a comma-separated string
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

local function isDocumentFile(file)
    local ok, DocumentRegistry = pcall(require, "document/documentregistry")
    if not ok or not DocumentRegistry then
        return false
    end
    return DocumentRegistry:hasProvider(file)
end

local function getBookMetadata(file, book_props)
    local title = book_props and book_props.title or file:match("([^/]+)$") or ""
    local authors = book_props and book_props.authors or ""
    if title ~= "" then
        title = title:gsub("%.%w+$", "")
    end
    return title, authors
end

function TbrPlanner:checkTodayPlannedPrompt()
    local today_s = os.date("%Y-%m-%d", os.time())
    local last_prompt_date = DB.getSetting("today_prompt_last_date", "")
    if last_prompt_date == today_s then
        return
    end

    local items = DB.getPlannedItemsStartingOn and DB.getPlannedItemsStartingOn(today_s, {}) or {}
    if not items or #items == 0 then
        return
    end

    DB.setSetting("today_prompt_last_date", today_s)

    local lines = {}
    for _, item in ipairs(items) do
        local label = item.title or ""
        if item.author and item.author ~= "" then
            if label ~= "" then
                label = label .. " — " .. item.author
            else
                label = item.author
            end
        end
        if label ~= "" then
            table.insert(lines, "➤ "..label)
        end
    end

    if #lines == 0 then
        return
    end

    local message = _("Books planned to start today:") .. "\n\n" .. table.concat(lines, "\n")
    UIManager:show(InfoMessage:new{
        text = message,
    })
end

-- Single-file FileManager integration (long-press menu)
function TbrPlanner:generateFileDialogButtons(file, is_file, book_props)
    if not (is_file and isDocumentFile(file)) then
        return nil
    end

    local title, authors = getBookMetadata(file, book_props)

    local buttons = {
        {
            text = _("TBR Planner"),
            callback = function()
                local current_dialog = UIManager:getTopmostVisibleWidget()
                if current_dialog and current_dialog.close then
                    UIManager:close(current_dialog)
                end
                self:showPlannerActionsForFile(file, title, authors)
            end,
        },
    }

    return buttons
end

function TbrPlanner:addFileDialogButtons()
    if self.file_dialog_buttons_added then
        return true
    end

    local ok, FileManager = pcall(require, "apps/filemanager/filemanager")
    if not ok or not FileManager then
        logger.warn("tbrplanner: FileManager not available for file dialog buttons")
        return false
    end

    local single_file_generator = function(file, is_file, book_props)
        return self:generateFileDialogButtons(file, is_file, book_props)
    end

    local success_count = 0

    if FileManager.instance and FileManager.instance.addFileDialogButtons then
        local ok_instance = pcall(function()
            FileManager.instance:addFileDialogButtons("zzz_tbrplanner_file_actions", single_file_generator)
        end)
        if ok_instance then
            success_count = success_count + 1
        end
    end

    local widgets_to_register = {}
    pcall(function()
        widgets_to_register.history = require("apps/filemanager/filemanagerhistory")
    end)
    pcall(function()
        widgets_to_register.collections = require("apps/filemanager/filemanagercollection")
    end)
    pcall(function()
        widgets_to_register.filesearcher = require("apps/filemanager/filemanagerfilesearcher")
    end)

    if FileManager.addFileDialogButtons then
        for name, widget_class in pairs(widgets_to_register) do
            if widget_class then
                local ok_class, err = pcall(function()
                    FileManager.addFileDialogButtons(widget_class, "zzz_tbrplanner_file_actions", single_file_generator)
                end)
                if ok_class then
                    success_count = success_count + 1
                else
                    logger.warn("tbrplanner: failed to register file dialog buttons on " .. name .. ": " .. tostring(err))
                end
            end
        end
    end

    if success_count > 0 then
        self.file_dialog_buttons_added = true
        return true
    end

    return false
end

-- Multi-select plus menu integration
function TbrPlanner:genMultipleTbrPlannerButton(selected_files, button_disabled)
    return {
        {
            text = _("Add to TBR wishlist"),
            enabled = not button_disabled,
            callback = function()
                local files = selected_files
                if not files or not next(files) then
                    UIManager:show(InfoMessage:new{
                        text = _("No files selected"),
                    })
                    return
                end

                local files_copy = {}
                for path, v in pairs(files) do
                    files_copy[path] = v
                end

                local top = UIManager:getTopmostVisibleWidget()
                if top and top.close then
                    UIManager:close(top)
                end

                UIManager:scheduleIn(0.1, function()
                    self:addMultipleFilesToWishlist(files_copy)
                end)
            end,
        },
    }
end

function TbrPlanner:patchFileManagerForMultiSelect()
    local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
    local ok_bd, ButtonDialog = pcall(require, "ui/widget/buttondialog")
    if not ok_fm or not ok_bd or not FileManager or not ButtonDialog then
        logger.warn("tbrplanner: could not load modules for multi-select patch")
        return
    end

    if not ButtonDialog._orig_new_tbrplanner then
        ButtonDialog._orig_new_tbrplanner = ButtonDialog.new

        local planner = self

        ButtonDialog.new = function(self_dialog, o)
            if o and o.buttons and o.title and type(o.title) == "string"
                and (o.title:find("file.*selected") or o.title:find("No files selected"))
                and FileManager.instance and FileManager.instance.selected_files then

                local fm = FileManager.instance
                local select_count = util.tableSize(fm.selected_files)
                local actions_enabled = select_count > 0

                if actions_enabled then
                    local planner_row = planner:genMultipleTbrPlannerButton(fm.selected_files, not actions_enabled)
                    if planner_row then
                        table.insert(o.buttons, planner_row)
                    end
                end
            end

            return ButtonDialog._orig_new_tbrplanner(self_dialog, o)
        end

        logger.info("tbrplanner: patched ButtonDialog.new for multi-select support")
    end
end

function TbrPlanner:addMultipleFilesToWishlist(selected_files)
    local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")

    local added = 0
    local skipped_existing = 0

    for file, _ in pairs(selected_files) do
        if isDocumentFile(file) then
            -- Check if there is already a wishlist-style or planned-style item for this doc_path
            local existing_items = DB.getItemsByDocPath(file)
            local has_wishlist = false
            local has_planned = false
            for _, item in ipairs(existing_items) do
                if (item.status == "wishlist" or item.status == "paused")
                    and not item.planned_start_date and not item.planned_end_date then
                    has_wishlist = true
                end
                if (item.status == "planned" or item.status == "started" or item.status == "paused") then
                    has_planned = true
                end
            end

            if has_wishlist or has_planned then
                skipped_existing = skipped_existing + 1
            else
                local title = nil
                local authors = ""

                if ok_bim and BookInfoManager then
                    local info = BookInfoManager:getBookInfo(file)
                    if info then
                        title = info.title
                        authors = info.authors or ""
                    end
                end

                if not title or title == "" then
                    title, authors = getBookMetadata(file, nil)
                end

                if title and title ~= "" then
                    DB.insertItem({
                        title = title,
                        author = authors,
                        doc_path = file,
                        status = "wishlist",
                        priority = 0,
                    })
                    added = added + 1
                end
            end
        end
    end

    local message_text
    if added > 0 and skipped_existing > 0 then
        message_text = string.format(_("Added %d books to TBR wishlist (%d already in wishlist and skipped)"), added, skipped_existing)
    elseif added > 0 then
        message_text = string.format(_("Added %d books to TBR wishlist"), added)
    elseif skipped_existing > 0 then
        message_text = _("All selected books were already in the TBR wishlist")
    else
        message_text = _("No valid books to add to TBR wishlist")
    end

    UIManager:show(InfoMessage:new{
        text = message_text,
    })
end

function TbrPlanner:showPlannerActionsForFile(file, title, authors)
    local items = DB.getItemsByDocPath(file)
    local existing_wishlist
    local existing_planned

    for _, item in ipairs(items) do
        if not existing_wishlist and (item.status == "wishlist" or item.status == "paused") and not item.planned_start_date and not item.planned_end_date then
            existing_wishlist = item
        end
        if not existing_planned and (item.status == "planned" or item.status == "started" or item.status == "paused") then
            existing_planned = item
        end
    end

    local rows = {}

    table.insert(rows, {
        {
            text = existing_wishlist and _("Edit TBR wishlist item") or _("Add to TBR wishlist"),
            callback = function()
                UIManager:close(UIManager:getTopmostVisibleWidget())
                if existing_wishlist then
                    -- Edit existing wishlist entry
                    self:showWishlistDialogForFile(file, title, authors, existing_wishlist)
                elseif existing_planned then
                    -- Do not allow creating a wishlist item when a planned item already exists
                    UIManager:show(InfoMessage:new{
                        text = _("This book already has a planned item in TBR Planner and cannot be added to the wishlist."),
                    })
                else
                    -- No existing entries: allow creating a new wishlist item
                    self:showWishlistDialogForFile(file, title, authors, nil)
                end
            end,
        },
    })

    table.insert(rows, {
        {
            text = existing_planned and _("Edit TBR planned item") or _("Add to TBR planned"),
            callback = function()
                UIManager:close(UIManager:getTopmostVisibleWidget())
                if existing_planned then
                    -- Edit existing planned entry
                    self:showPlannedDialogForFile(file, title, authors, existing_planned)
                elseif existing_wishlist then
                    -- Do not allow creating a planned item when a wishlist item already exists
                    UIManager:show(InfoMessage:new{
                        text = _("This book is already in the TBR wishlist and cannot be added as a planned item."),
                    })
                else
                    -- No existing entries: allow creating a new planned item
                    self:showPlannedDialogForFile(file, title, authors, nil)
                end
            end,
        },
    })

    table.insert(rows, {
        {
            text = _("Close"),
            callback = function()
                UIManager:close(UIManager:getTopmostVisibleWidget())
            end,
        },
    })

    local dialog = ButtonDialog:new{
        title = _("TBR Planner"),
        buttons = rows,
    }
    UIManager:show(dialog)
end

function TbrPlanner:showWishlistDialogForFile(file, title, authors, existing_item)
    local tags_text = ""
    local priority = 0
    local current_title = title or ""
    local current_author = authors or ""

    if existing_item then
        current_title = existing_item.title or current_title
        current_author = existing_item.author or current_author
        priority = tonumber(existing_item.priority) or 0
        if existing_item.tags and #existing_item.tags > 0 then
            tags_text = table.concat(existing_item.tags, ", ")
        end
    end

    local fields = {
        {
            text = current_title,
            hint = _("Title"),
        },
        {
            text = current_author,
            hint = _("Author"),
        },
        {
            text = tostring(priority),
            hint = _("Priority (number)"),
        },
        {
            text = tags_text,
            hint = _("Tags (comma-separated)"),
        },
    }

    local dialog
    dialog = MultiInputDialog:new{
        title = existing_item and _("Edit wishlist item") or _("Add wishlist item"),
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
                    text = _("Save"),
                    is_enter_default = true,
                    callback = function()
                        local values = dialog:getFields()
                        local new_title = values[1] or ""
                        local new_author = values[2] or ""
                        local prio_s = values[3] or ""
                        local tags_str = values[4] or ""

                        if new_title == "" then
                            UIManager:show(InfoMessage:new{
                                text = _("Title is required."),
                            })
                            return
                        end

                        local prio = tonumber(prio_s) or 0
                        local tags = parseTagsString(tags_str)

                        UIManager:close(dialog)

                        if existing_item and existing_item.id then
                            DB.updateItem(existing_item.id, {
                                title = new_title,
                                author = new_author,
                                doc_path = file,
                                status = "wishlist",
                                planned_start_date = nil,
                                planned_end_date = nil,
                                priority = prio,
                            })
                            DB.setItemTags(existing_item.id, tags)
                        else
                            local id = DB.insertItem({
                                title = new_title,
                                author = new_author,
                                doc_path = file,
                                status = "wishlist",
                                priority = prio,
                            })
                            if id and #tags > 0 then
                                DB.setItemTags(id, tags)
                            end
                        end
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function TbrPlanner:showPlannedDialogForFile(file, title, authors, existing_item)
    local today_s = os.date("%Y-%m-%d", os.time())

    local start_s = today_s
    local end_s = ""
    local tags_text = ""
    local priority = 0
    local current_title = title or ""
    local current_author = authors or ""

    if existing_item then
        current_title = existing_item.title or current_title
        current_author = existing_item.author or current_author
        start_s = existing_item.planned_start_date or start_s
        end_s = existing_item.planned_end_date or end_s
        priority = tonumber(existing_item.priority) or 0
        if existing_item.tags and #existing_item.tags > 0 then
            tags_text = table.concat(existing_item.tags, ", ")
        end
    end

    local total_pages
    local percent_finished = 0
    local ok_doc, doc_settings = pcall(DocSettings.open, DocSettings, file)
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
    local can_calc = total_pages and total_pages > 0

    local fields = {
        {
            text = current_title,
            hint = _("Title"),
        },
        {
            text = current_author,
            hint = _("Author"),
        },
        {
            text = start_s,
            hint = "YYYY-MM-DD",
            description = _("Start date (YYYY-MM-DD)"),
        },
        {
            text = end_s,
            hint = "YYYY-MM-DD",
            description = _("End date (YYYY-MM-DD)"),
        },
        {
            text = tostring(priority),
            hint = _("Priority (number)"),
        },
        {
            text = tags_text,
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
                local new_title = util.trim(values[1] or "") or ""
                local new_author = util.trim(values[2] or "") or ""
                local start_val = util.trim(values[3] or "") or ""
                local end_val = util.trim(values[4] or "") or ""
                local prio_s = util.trim(values[5] or "") or ""
                local tags_str = util.trim(values[6] or "") or ""

                if new_title == "" then
                    UIManager:show(InfoMessage:new{
                        text = _("Title is required."),
                    })
                    return
                end

                if end_val == "" then
                    UIManager:show(InfoMessage:new{
                        text = _("End date is required for planned items (YYYY-MM-DD)."),
                    })
                    return
                end
                local norm_start = normalizeDateString(start_val)
                local norm_end = normalizeDateString(end_val)

                if start_val ~= "" and not norm_start then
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

                local prio = tonumber(prio_s) or 0
                local tags = parseTagsString(tags_str)

                UIManager:close(dialog)

                if existing_item and existing_item.id then
                    DB.updateItem(existing_item.id, {
                        title = new_title,
                        author = new_author,
                        doc_path = file,
                        status = "planned",
                        planned_start_date = norm_start ~= "" and norm_start or nil,
                        planned_end_date = norm_end,
                        priority = prio,
                    })
                    DB.setItemTags(existing_item.id, tags)
                else
                    local id = DB.insertItem({
                        title = new_title,
                        author = new_author,
                        doc_path = file,
                        status = "planned",
                        planned_start_date = norm_start ~= "" and norm_start or nil,
                        planned_end_date = norm_end,
                        priority = prio,
                    })
                    if id and #tags > 0 then
                        DB.setItemTags(id, tags)
                    end
                end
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
        title = existing_item and _("Edit planned item") or _("Add planned item"),
        fields = fields,
        buttons = {
            button_row,
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

return TbrPlanner
