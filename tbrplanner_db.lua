local DataStorage = require("datastorage")
local SQ3 = require("lua-ljsqlite3/init")
local ffiUtil = require("ffi/util")
local util = require("util")
local logger = require("logger")

local DB = {}

local DB_SCHEMA_VERSION = 1
local DB_DIRECTORY = ffiUtil.joinPath(DataStorage:getDataDir(), "tbrplanner")
local DB_PATH = ffiUtil.joinPath(DB_DIRECTORY, "tbrplanner.sqlite3")

local SCHEMA_STATEMENTS = {
    [[CREATE TABLE IF NOT EXISTS tbr_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        author TEXT,
        doc_path TEXT,
        status TEXT NOT NULL,
        priority INTEGER NOT NULL DEFAULT 0,
        note TEXT,
        created_at INTEGER NOT NULL DEFAULT (strftime('%s','now')),
        updated_at INTEGER NOT NULL DEFAULT (strftime('%s','now')),
        planned_start_date TEXT,
        planned_end_date TEXT,
        actual_start_date TEXT,
        actual_end_date TEXT,
        source TEXT,
        snoozed_until_date TEXT,
        is_hidden INTEGER NOT NULL DEFAULT 0 CHECK(is_hidden IN (0,1)),
        CHECK (status IN ('wishlist','planned','started','paused','finished','abandoned'))
    )]],
    [[CREATE TABLE IF NOT EXISTS tbr_tags (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL UNIQUE
    )]],
    [[CREATE TABLE IF NOT EXISTS tbr_item_tags (
        item_id INTEGER NOT NULL REFERENCES tbr_items(id) ON DELETE CASCADE,
        tag_id INTEGER NOT NULL REFERENCES tbr_tags(id) ON DELETE CASCADE,
        PRIMARY KEY (item_id, tag_id)
    )]],
    [[CREATE TABLE IF NOT EXISTS tbr_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
    )]],
    [[CREATE INDEX IF NOT EXISTS idx_tbr_items_status ON tbr_items(status)]],
    [[CREATE INDEX IF NOT EXISTS idx_tbr_items_doc_path ON tbr_items(doc_path)]],
    [[CREATE INDEX IF NOT EXISTS idx_tbr_items_planned_start ON tbr_items(planned_start_date)]],
    [[CREATE INDEX IF NOT EXISTS idx_tbr_items_priority ON tbr_items(priority)]],
    [[CREATE INDEX IF NOT EXISTS idx_tbr_items_created_at ON tbr_items(created_at)]]
}

local initialized = false

local function fetchAll(conn, sql, params)
    if params == nil then
        params = {}
    elseif type(params) ~= "table" then
        params = { params }
    end
    local stmt = conn:prepare(sql)
    if #params > 0 then
        stmt:bind(table.unpack(params))
    end
    local result = {}
    local data = stmt:resultset("hik")
    stmt:close()
    if not data then
        return result
    end
    local headers = data[0]
    for row_index = 1, #data[1] do
        local record = {}
        for header_index, header in ipairs(headers) do
            local column_values = data[header_index]
            record[header] = column_values[row_index]
        end
        table.insert(result, record)
    end
    return result
end

local function fetchOne(conn, sql, params)
    local rows = fetchAll(conn, sql, params)
    return rows[1]
end

local function execStatements(conn, statements)
    for _, statement in ipairs(statements) do
        local trimmed = util.trim(statement)
        if trimmed ~= "" then
            local final_stmt = trimmed
            if not final_stmt:find(";%s*$") then
                final_stmt = final_stmt .. ";"
            end
            local ok, err = pcall(conn.exec, conn, final_stmt)
            if not ok then
                error(string.format("tbrplanner sqlite schema error: %s -- %s", final_stmt, err))
            end
        end
    end
end

local function ensureDirectory()
    local ok, err = util.makePath(DB_DIRECTORY)
    if not ok then
        logger.warn("tbrplanner: unable to create database directory", err)
    end
end

local function openConnection()
    local conn = SQ3.open(DB_PATH)
    conn:exec("PRAGMA foreign_keys = ON;")
    conn:exec("PRAGMA synchronous = NORMAL;")
    conn:exec("PRAGMA journal_mode = WAL;")
    return conn
end

local function withConnection(fn)
    local conn = openConnection()
    local ok, result, extra = pcall(fn, conn)
    conn:close()
    if not ok then
        error(result)
    end
    return result, extra
end

function DB.init()
    if initialized then
        return
    end
    ensureDirectory()
    local conn = openConnection()
    local current_version = tonumber(conn:rowexec("PRAGMA user_version;")) or 0
    if current_version == 0 then
        execStatements(conn, SCHEMA_STATEMENTS)
        conn:exec("PRAGMA user_version = " .. DB_SCHEMA_VERSION .. ";")
    elseif current_version < DB_SCHEMA_VERSION then
        execStatements(conn, SCHEMA_STATEMENTS)
        conn:exec("PRAGMA user_version = " .. DB_SCHEMA_VERSION .. ";")
    else
        execStatements(conn, SCHEMA_STATEMENTS)
    end
    conn:close()
    initialized = true
end

local function parseDate(date_s)
    if not date_s or date_s == "" then
        return nil
    end
    local y, m, d = date_s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if not y or not m or not d then
        return nil
    end
    return os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 0, min = 0, sec = 0 })
end

function DB.getSetting(key, default)
    DB.init()
    if not key or key == "" then
        return default
    end
    return withConnection(function(conn)
        local row = fetchOne(conn, [[SELECT value FROM tbr_settings WHERE key = ?;]], { key })
        if not row or row.value == nil then
            return default
        end
        return row.value
    end)
end

function DB.setItemTags(id, tags)
    DB.init()
    local item_id = tonumber(id)
    if not item_id then
        return
    end

    tags = tags or {}

    withConnection(function(conn)
        local tag_ids = {}

        for _, name in ipairs(tags) do
            if name and name ~= "" then
                local trimmed = util.trim(name)
                if trimmed ~= "" then
                    local row = fetchOne(conn, [[SELECT id FROM tbr_tags WHERE name = ?;]], { trimmed })
                    local tag_id
                    if row and row.id then
                        tag_id = tonumber(row.id)
                    else
                        local stmt = conn:prepare([[INSERT INTO tbr_tags (name) VALUES (?);]])
                        stmt:bind(trimmed)
                        stmt:step()
                        stmt:close()
                        local id_row = fetchOne(conn, [[SELECT last_insert_rowid() AS id;]])
                        tag_id = id_row and tonumber(id_row.id) or nil
                    end
                    if tag_id then
                        table.insert(tag_ids, tag_id)
                    end
                end
            end
        end

        local del_stmt = conn:prepare([[DELETE FROM tbr_item_tags WHERE item_id = ?;]])
        del_stmt:bind(item_id)
        del_stmt:step()
        del_stmt:close()

        if #tag_ids == 0 then
            return
        end

        local ins_stmt = conn:prepare([[INSERT OR IGNORE INTO tbr_item_tags (item_id, tag_id) VALUES (?, ?);]])
        for _, tag_id in ipairs(tag_ids) do
            ins_stmt:bind(item_id, tag_id)
            ins_stmt:step()
            ins_stmt:reset()
        end
        ins_stmt:close()
    end)
end

function DB.setSetting(key, value)
    DB.init()
    if not key or key == "" then
        return
    end
    withConnection(function(conn)
        local stmt = conn:prepare([[INSERT OR REPLACE INTO tbr_settings (key, value) VALUES (?, ?);]])
        stmt:bind(key, tostring(value))
        stmt:step()
        stmt:close()
    end)
end

function DB.insertItem(opts)
    DB.init()
    opts = opts or {}

    local title = opts.title or ""
    if title == "" then
        return nil
    end

    local status = opts.status or "wishlist"
    local priority = tonumber(opts.priority) or 0
    local author = opts.author or ""
    local doc_path = opts.doc_path or ""
    local note = opts.note or ""
    local planned_start_date = opts.planned_start_date
    local planned_end_date = opts.planned_end_date
    local actual_start_date = nil
    local actual_end_date = nil
    local source = opts.source or ""
    local snoozed_until_date = opts.snoozed_until_date
    local is_hidden = opts.is_hidden and 1 or 0

    return withConnection(function(conn)
        local stmt = conn:prepare([[INSERT INTO tbr_items (
                title, author, doc_path, status, priority, note,
                planned_start_date, planned_end_date,
                actual_start_date, actual_end_date,
                source, snoozed_until_date, is_hidden
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);]])
        stmt:bind(
            title, author, doc_path, status, priority, note,
            planned_start_date, planned_end_date,
            actual_start_date, actual_end_date,
            source, snoozed_until_date, is_hidden
        )
        stmt:step()
        stmt:close()

        local row = fetchOne(conn, [[SELECT last_insert_rowid() AS id;]])
        return row and tonumber(row.id) or nil
    end)
end

function DB.updateItem(id, fields)
    DB.init()
    local item_id = tonumber(id)
    if not item_id then
        return
    end

    fields = fields or {}

    local columns = {}
    local bindings = {}

    local function add_column(name, value)
        if value ~= nil then
            table.insert(columns, name .. " = ?")
            table.insert(bindings, value)
        end
    end

    add_column("title", fields.title)
    add_column("author", fields.author)
    add_column("doc_path", fields.doc_path)
    add_column("status", fields.status)
    add_column("priority", fields.priority)
    add_column("note", fields.note)
    add_column("planned_start_date", fields.planned_start_date)
    add_column("planned_end_date", fields.planned_end_date)
    add_column("actual_start_date", fields.actual_start_date)
    add_column("actual_end_date", fields.actual_end_date)
    add_column("source", fields.source)
    add_column("snoozed_until_date", fields.snoozed_until_date)

    if fields.is_hidden ~= nil then
        add_column("is_hidden", fields.is_hidden and 1 or 0)
    end

    if #columns == 0 then
        return
    end

    local sql = "UPDATE tbr_items SET " .. table.concat(columns, ", ") .. ", updated_at = strftime('%s','now') WHERE id = ?;"
    table.insert(bindings, item_id)

    withConnection(function(conn)
        local stmt = conn:prepare(sql)
        stmt:bind(table.unpack(bindings))
        stmt:step()
        stmt:close()
    end)
end

function DB.deleteItem(id)
    DB.init()
    local item_id = tonumber(id)
    if not item_id then
        return
    end

    withConnection(function(conn)
        local stmt = conn:prepare([[DELETE FROM tbr_items WHERE id = ?;]])
        stmt:bind(item_id)
        stmt:step()
        stmt:close()
    end)
end

function DB.moveItemToWishlist(id)
    DB.init()
    local item_id = tonumber(id)
    if not item_id then
        return
    end

    withConnection(function(conn)
        local stmt = conn:prepare([[UPDATE tbr_items
            SET status = 'wishlist',
                planned_start_date = NULL,
                planned_end_date = NULL,
                updated_at = strftime('%s','now')
            WHERE id = ?;]])
        stmt:bind(item_id)
        stmt:step()
        stmt:close()
    end)
end

function DB.getItemsByDocPath(doc_path)
    DB.init()
    if not doc_path or doc_path == "" then
        return {}
    end

    return withConnection(function(conn)
        local base_sql = [[SELECT id, title, author, status, priority, doc_path, note,
                                  created_at, planned_start_date, planned_end_date,
                                  actual_start_date, actual_end_date, source,
                                  snoozed_until_date, is_hidden
                           FROM tbr_items
                           WHERE doc_path = ?]]

        local rows = fetchAll(conn, base_sql, { doc_path })
        if #rows == 0 then
            return {}
        end

        local item_ids = {}
        for _, row in ipairs(rows) do
            local item_id = tonumber(row.id)
            if item_id then
                table.insert(item_ids, item_id)
            end
        end

        local tags_by_item_id = {}
        if #item_ids > 0 then
            local tag_ph = {}
            for _ = 1, #item_ids do
                table.insert(tag_ph, "?")
            end
            local tag_rows = fetchAll(conn,
                "SELECT it.item_id, t.name FROM tbr_item_tags it JOIN tbr_tags t ON t.id = it.tag_id WHERE it.item_id IN (" .. table.concat(tag_ph, ",") .. ");",
                item_ids
            )
            for _, row in ipairs(tag_rows) do
                local item_id = tonumber(row.item_id)
                if item_id then
                    local list = tags_by_item_id[item_id]
                    if not list then
                        list = {}
                        tags_by_item_id[item_id] = list
                    end
                    table.insert(list, row.name)
                end
            end
        end

        local items = {}
        for _, row in ipairs(rows) do
            local item_id = tonumber(row.id)
            table.insert(items, {
                id = item_id,
                title = row.title,
                author = row.author,
                status = row.status,
                priority = tonumber(row.priority) or 0,
                doc_path = row.doc_path,
                note = row.note,
                created_at = tonumber(row.created_at) or 0,
                planned_start_date = row.planned_start_date,
                planned_end_date = row.planned_end_date,
                actual_start_date = row.actual_start_date,
                actual_end_date = row.actual_end_date,
                source = row.source,
                snoozed_until_date = row.snoozed_until_date,
                is_hidden = tonumber(row.is_hidden) or 0,
                tags = tags_by_item_id[item_id] or {},
            })
        end

        return items
    end)
end

local function buildListItems(conn, base_sql, base_bindings, filters)
    local sql = base_sql
    local bindings = {}
    if base_bindings then
        for _, v in ipairs(base_bindings) do
            table.insert(bindings, v)
        end
    end

    if not filters.include_abandoned then
        sql = sql .. " AND status != 'abandoned'"
    end
    if not filters.include_hidden then
        sql = sql .. " AND is_hidden = 0"
    end

    if filters.text and filters.text ~= "" then
        sql = sql .. " AND (LOWER(title) LIKE '%' || ? || '%' OR LOWER(author) LIKE '%' || ? || '%' OR LOWER(note) LIKE '%' || ? || '%')"
        local pattern = string.lower(filters.text)
        table.insert(bindings, pattern)
        table.insert(bindings, pattern)
        table.insert(bindings, pattern)
    end

    if filters.min_priority ~= nil then
        sql = sql .. " AND priority >= ?"
        table.insert(bindings, filters.min_priority)
    end
    if filters.max_priority ~= nil then
        sql = sql .. " AND priority <= ?"
        table.insert(bindings, filters.max_priority)
    end

    if filters.tags and #filters.tags > 0 then
        local placeholders = {}
        for _ = 1, #filters.tags do
            table.insert(placeholders, "?")
        end
        local tag_rows = fetchAll(conn,
            "SELECT id FROM tbr_tags WHERE name IN (" .. table.concat(placeholders, ",") .. ");",
            filters.tags
        )
        local tag_ids = {}
        for _, row in ipairs(tag_rows) do
            local id = tonumber(row.id)
            if id then
                table.insert(tag_ids, id)
            end
        end
        if #tag_ids == 0 then
            return {}
        end
        local ph2 = {}
        for _ = 1, #tag_ids do
            table.insert(ph2, "?")
        end
        sql = sql .. " AND id IN (SELECT DISTINCT item_id FROM tbr_item_tags WHERE tag_id IN (" .. table.concat(ph2, ",") .. "))"
        for _, id in ipairs(tag_ids) do
            table.insert(bindings, id)
        end
    end

    local sort_mode = filters.sort_mode or "priority_desc"
    if sort_mode == "title_asc" then
        sql = sql .. " ORDER BY title COLLATE NOCASE ASC"
    elseif sort_mode == "created_asc" then
        sql = sql .. " ORDER BY created_at ASC"
    elseif sort_mode == "created_desc" then
        sql = sql .. " ORDER BY created_at DESC"
    elseif sort_mode == "start_date_asc" then
        sql = sql .. " ORDER BY COALESCE(planned_start_date, planned_end_date, '9999-12-31') ASC, priority DESC, created_at ASC, title COLLATE NOCASE ASC"
    else
        sql = sql .. " ORDER BY priority DESC, created_at ASC, title COLLATE NOCASE ASC"
    end

    local rows = fetchAll(conn, sql, bindings)
    if #rows == 0 then
        return {}
    end

    local item_ids = {}
    local item_ids_set = {}
    for _, row in ipairs(rows) do
        local item_id = tonumber(row.id)
        if item_id and not item_ids_set[item_id] then
            table.insert(item_ids, item_id)
            item_ids_set[item_id] = true
        end
    end

    local tags_by_item_id = {}
    if #item_ids > 0 then
        local tag_ph = {}
        for _ = 1, #item_ids do
            table.insert(tag_ph, "?")
        end
        local tag_rows = fetchAll(conn,
            "SELECT it.item_id, t.name FROM tbr_item_tags it JOIN tbr_tags t ON t.id = it.tag_id WHERE it.item_id IN (" .. table.concat(tag_ph, ",") .. ");",
            item_ids
        )
        for _, row in ipairs(tag_rows) do
            local item_id = tonumber(row.item_id)
            if item_id then
                local list = tags_by_item_id[item_id]
                if not list then
                    list = {}
                    tags_by_item_id[item_id] = list
                end
                table.insert(list, row.name)
            end
        end
    end

    local items = {}
    for _, row in ipairs(rows) do
        local item_id = tonumber(row.id)
        table.insert(items, {
            id = item_id,
            title = row.title,
            author = row.author,
            status = row.status,
            priority = tonumber(row.priority) or 0,
            doc_path = row.doc_path,
            note = row.note,
            created_at = tonumber(row.created_at) or 0,
            planned_start_date = row.planned_start_date,
            planned_end_date = row.planned_end_date,
            actual_start_date = row.actual_start_date,
            actual_end_date = row.actual_end_date,
            source = row.source,
            snoozed_until_date = row.snoozed_until_date,
            is_hidden = tonumber(row.is_hidden) or 0,
            tags = tags_by_item_id[item_id] or {},
        })
    end

    return items
end

function DB.getWishlistItems(filters)
    DB.init()
    filters = filters or {}
    return withConnection(function(conn)
        local base_sql = [[SELECT id, title, author, status, priority, doc_path, note,
                                  created_at, planned_start_date, planned_end_date,
                                  actual_start_date, actual_end_date, source,
                                  snoozed_until_date, is_hidden
                           FROM tbr_items
                           WHERE planned_start_date IS NULL AND planned_end_date IS NULL
                             AND status IN ('wishlist','paused')]]
        return buildListItems(conn, base_sql, nil, filters)
    end)
end

function DB.getArchiveItems(filters)
    DB.init()
    local base_filters = filters or {}
    local effective_filters = {}
    for k, v in pairs(base_filters) do
        effective_filters[k] = v
    end
    effective_filters.include_abandoned = true
    effective_filters.include_hidden = true
    return withConnection(function(conn)
        local base_sql = [[SELECT id, title, author, status, priority, doc_path, note,
                                  created_at, planned_start_date, planned_end_date,
                                  actual_start_date, actual_end_date, source,
                                  snoozed_until_date, is_hidden
                           FROM tbr_items
                           WHERE status IN ('finished','abandoned')]]
        return buildListItems(conn, base_sql, nil, effective_filters)
    end)
end

function DB.getPlannedItems(filters)
    DB.init()
    local base_filters = filters or {}
    local effective_filters = {}
    for k, v in pairs(base_filters) do
        effective_filters[k] = v
    end
    effective_filters.sort_mode = "start_date_asc"
    effective_filters.include_hidden = true
    return withConnection(function(conn)
        local base_sql = [[SELECT id, title, author, status, priority, doc_path, note,
                                  created_at, planned_start_date, planned_end_date,
                                  actual_start_date, actual_end_date, source,
                                  snoozed_until_date, is_hidden
                           FROM tbr_items
                           WHERE (planned_start_date IS NOT NULL OR planned_end_date IS NOT NULL)
                             AND status IN ('planned','started','paused')]]
        return buildListItems(conn, base_sql, nil, effective_filters)
    end)
end

function DB.getPlannedItemsStartingOn(date_s, filters)
    DB.init()
    if not date_s or date_s == "" then
        return {}
    end
    filters = filters or {}
    local effective_filters = {}
    for k, v in pairs(filters) do
        effective_filters[k] = v
    end
    effective_filters.sort_mode = effective_filters.sort_mode or "priority_desc"

    return withConnection(function(conn)
        local base_sql = [[SELECT id, title, author, status, priority, doc_path, note,
                                  created_at, planned_start_date, planned_end_date,
                                  actual_start_date, actual_end_date, source,
                                  snoozed_until_date, is_hidden
                           FROM tbr_items
                           WHERE planned_start_date = ?
                             AND status = 'planned']]
        return buildListItems(conn, base_sql, { date_s }, effective_filters)
    end)
end

function DB.getPlannedItemsByMonth(month, filters)
    DB.init()
    filters = filters or {}

    if not month or month == "" then
        return {}
    end

    local y, m = month:match("^(%d%d%d%d)%-(%d%d)$")
    if not y or not m then
        return {}
    end
    y = tonumber(y)
    m = tonumber(m)

    local month_start_ts = os.time({ year = y, month = m, day = 1, hour = 0, min = 0, sec = 0 })
    local next_month_ts = os.time({ year = m == 12 and (y + 1) or y, month = m == 12 and 1 or (m + 1), day = 1, hour = 0, min = 0, sec = 0 })
    local month_end_ts = next_month_ts - 86400

    local function tsToDate(ts)
        return os.date("%Y-%m-%d", ts)
    end

    local month_start_s = tsToDate(month_start_ts)
    local month_end_s = tsToDate(month_end_ts)

    local items_by_day = {}

    withConnection(function(conn)
        local sql = [[SELECT id, title, author, status, priority, doc_path, note, planned_start_date, planned_end_date
                      FROM tbr_items
                      WHERE (planned_start_date IS NOT NULL OR planned_end_date IS NOT NULL)]]
        local bindings = {}

        sql = sql .. " AND COALESCE(planned_start_date, '0000-01-01') <= ? AND COALESCE(planned_end_date, '9999-12-31') >= ?"
        table.insert(bindings, month_end_s)
        table.insert(bindings, month_start_s)

        if not filters.include_abandoned then
            sql = sql .. " AND status != 'abandoned'"
        end
        if not filters.include_hidden then
            sql = sql .. " AND is_hidden = 0"
        end

        if filters.text and filters.text ~= "" then
            sql = sql .. " AND (LOWER(title) LIKE '%' || ? || '%' OR LOWER(author) LIKE '%' || ? || '%' OR LOWER(note) LIKE '%' || ? || '%')"
            local pattern = string.lower(filters.text)
            table.insert(bindings, pattern)
            table.insert(bindings, pattern)
            table.insert(bindings, pattern)
        end

        if filters.min_priority ~= nil then
            sql = sql .. " AND priority >= ?"
            table.insert(bindings, filters.min_priority)
        end
        if filters.max_priority ~= nil then
            sql = sql .. " AND priority <= ?"
            table.insert(bindings, filters.max_priority)
        end

        if filters.tags and #filters.tags > 0 then
            local placeholders = {}
            for _ = 1, #filters.tags do
                table.insert(placeholders, "?")
            end
            local tag_rows = fetchAll(conn,
                "SELECT id FROM tbr_tags WHERE name IN (" .. table.concat(placeholders, ",") .. ");",
                filters.tags
            )
            local tag_ids = {}
            for _, row in ipairs(tag_rows) do
                local id = tonumber(row.id)
                if id then
                    table.insert(tag_ids, id)
                end
            end
            if #tag_ids == 0 then
                return
            end
            local ph2 = {}
            for _ = 1, #tag_ids do
                table.insert(ph2, "?")
            end
            sql = sql .. " AND id IN (SELECT DISTINCT item_id FROM tbr_item_tags WHERE tag_id IN (" .. table.concat(ph2, ",") .. "))"
            for _, id in ipairs(tag_ids) do
                table.insert(bindings, id)
            end
        end

        sql = sql .. " ORDER BY planned_start_date ASC, priority DESC, title COLLATE NOCASE ASC"

        local rows = fetchAll(conn, sql, bindings)
        if #rows == 0 then
            return
        end

        local item_ids = {}
        local item_ids_set = {}
        for _, row in ipairs(rows) do
            local item_id = tonumber(row.id)
            if item_id and not item_ids_set[item_id] then
                table.insert(item_ids, item_id)
                item_ids_set[item_id] = true
            end
        end

        local tags_by_item_id = {}
        if #item_ids > 0 then
            local tag_ph = {}
            for _ = 1, #item_ids do
                table.insert(tag_ph, "?")
            end
            local tag_rows = fetchAll(conn,
                "SELECT it.item_id, t.name FROM tbr_item_tags it JOIN tbr_tags t ON t.id = it.tag_id WHERE it.item_id IN (" .. table.concat(tag_ph, ",") .. ");",
                item_ids
            )
            for _, row in ipairs(tag_rows) do
                local item_id = tonumber(row.item_id)
                if item_id then
                    local list = tags_by_item_id[item_id]
                    if not list then
                        list = {}
                        tags_by_item_id[item_id] = list
                    end
                    table.insert(list, row.name)
                end
            end
        end

        local function clampDate(date_s)
            local ts = parseDate(date_s)
            if not ts then
                return month_start_ts, month_start_s
            end
            if ts < month_start_ts then
                return month_start_ts, month_start_s
            end
            if ts > month_end_ts then
                return month_end_ts, month_end_s
            end
            return ts, tsToDate(ts)
        end

        for _, row in ipairs(rows) do
            local item_id = tonumber(row.id)
            local start_s = row.planned_start_date or month_start_s
            local end_s = row.planned_end_date or month_end_s

            local start_ts, _ = clampDate(start_s)
            local end_ts, _ = clampDate(end_s)

            if start_ts and end_ts and start_ts <= end_ts then
                local ts = start_ts
                while ts <= end_ts do
                    local day_s = tsToDate(ts)
                    local list = items_by_day[day_s]
                    if not list then
                        list = {}
                        items_by_day[day_s] = list
                    end
                    table.insert(list, {
                        id = item_id,
                        title = row.title,
                        author = row.author,
                        status = row.status,
                        priority = tonumber(row.priority) or 0,
                        doc_path = row.doc_path,
                        note = row.note,
                        tags = tags_by_item_id[item_id] or {},
                        start_date = row.planned_start_date,
                        end_date = row.planned_end_date,
                    })
                    ts = ts + 86400
                end
            end
        end
    end)

    return items_by_day
end

function DB.getDatabasePath()
    DB.init()
    return DB_PATH
end

return DB
