local WidgetContainer = require("ui/widget/container/widgetcontainer")
local InputDialog = require("ui/widget/inputdialog")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local ButtonDialog = require("ui/widget/buttondialog")
local mime = require("mime")

local CONFIG_PATH = "plugins/grimmory_shelf_sync_config.lua"
local MAP_PATH = "plugins/grimmory_shelf_sync_map.lua"

local function detect_default_base_dir()
    local settings = rawget(_G, "G_reader_settings")
    if settings and type(settings) == "table" and type(settings.readSetting) == "function" then
        local ok, home_dir = pcall(function() return settings:readSetting("home_dir") end)
        if ok and type(home_dir) == "string" and home_dir ~= "" then
            return home_dir
        end
    end
    return "/mnt/onboard/GrimmorySync"
end

local DEFAULT_CONFIG = {
    opds_url = "https://your.grimmory.host/opds/shelves/my-device",
    base_dir = detect_default_base_dir(),
    delete_missing = false,
    auth_username = "",
    auth_password = "",
}

local function log(...)
    local print_fn = rawget(_G, "print")
    if type(print_fn) == "function" then
        local ok, err = pcall(print_fn, "GrimmoryShelfSync:", ...)
        if not ok then
            -- Silently fail if print doesn't work
        end
    end
end

log("Initializing GrimmoryShelfSync")
log("default base_dir =", DEFAULT_CONFIG.base_dir)

local GrimmoryShelfSync = WidgetContainer:extend{
    name = "grimmory_shelf_sync",
    is_doc_only = false,
    CONFIG_PATH = CONFIG_PATH,
    MAP_PATH = MAP_PATH,
}

-- Filesystem helpers --------------------------------------------------------
local function mkdir_p(path)
    if not path or path == "" then
        return false
    end
    local escaped = path:gsub('"', '\\"')
    local ok = os.execute('mkdir -p "' .. escaped .. '"')
    return ok == true or ok == 0
end

local function read_file(path, mode)
    local file, err = io.open(path, mode or "rb")
    if not file then
        return nil, err
    end
    local content = file:read("*a")
    file:close()
    return content
end

local function write_file(path, data, mode)
    local dir = path:match("^(.*)/[^/]+$")
    if dir and dir ~= "" then
        mkdir_p(dir)
    end
    local file, err = io.open(path, mode or "wb")
    if not file then
        return false, err
    end
    file:write(data)
    file:close()
    return true
end

local function file_exists(path)
    local file = io.open(path, "rb")
    if file then
        file:close()
        return true
    end
    return false
end

local function join_path(base, child)
    if base:sub(-1) == "/" then
        return base .. child
    end
    return base .. "/" .. child
end

-- URL helpers ----------------------------------------------------------------
local function resolve_url(base_url, relative_url)
    if not relative_url or relative_url == "" then
        return nil
    end

    -- If already absolute (starts with http:// or https://), return as-is
    if relative_url:match("^https?://") then
        return relative_url
    end

    -- Extract base URL (protocol + host) from base_url
    -- e.g., "https://grimmory.sagarpandya.com/api/v1/opds/catalog?shelfId=4"
    -- becomes "https://grimmory.sagarpandya.com"
    local protocol, host = base_url:match("^(https?://)([^/]+)")
    if not protocol or not host then
        log("WARNING: Could not parse base URL:", base_url)
        return relative_url
    end

    -- If relative_url starts with /, it's an absolute path on the same host
    if relative_url:match("^/") then
        return protocol .. host .. relative_url
    end

    -- Otherwise, it's a relative path - combine with base URL's path
    -- Extract path from base_url (everything after host, before query string)
    local base_path = base_url:match("^https?://[^/]+(/[^?]*)")
    if base_path then
        -- Remove filename from path if present
        base_path = base_path:match("^(.*/)[^/]*$") or base_path
        return protocol .. host .. base_path .. relative_url
    end

    return protocol .. host .. "/" .. relative_url
end

local function trim(str)
    return (str and str:match("^%s*(.-)%s*$")) or str
end

local function is_valid_rel_path(path)
    if type(path) ~= "string" or path == "" then
        return nil
    end
    if path:match("^/") or path:match("^[A-Za-z]:") or path:match("\\") then
        return nil
    end
    for segment in path:gmatch("[^/]+") do
        if segment == ".." then
            return nil
        end
    end
    return path
end

-- Lua serialization ---------------------------------------------------------
local function serialize_lua(value, level)
    level = level or 0
    local indent = string.rep("  ", level)
    local value_type = type(value)

    if value_type == "table" then
        local parts = {"{"}
        local keys = {}
        for key in pairs(value) do
            table.insert(keys, key)
        end
        table.sort(keys, function(a, b)
            local ta, tb = type(a), type(b)
            if ta == tb and ta == "string" then
                return a < b
            end
            return tostring(a) < tostring(b)
        end)

        for _, key in ipairs(keys) do
            local entry_value = value[key]
            local key_repr
            if type(key) == "string" then
                key_repr = string.format("[%q]", key)
            else
                key_repr = "[" .. tostring(key) .. "]"
            end
            local serialized = serialize_lua(entry_value, level + 1)
            table.insert(parts, string.rep("  ", level + 1) .. key_repr .. " = " .. serialized .. ",")
        end

        table.insert(parts, indent .. "}")
        return table.concat(parts, "\n")
    elseif value_type == "string" then
        return string.format("%q", value)
    elseif value_type == "number" or value_type == "boolean" then
        return tostring(value)
    end
    return "nil"
end

local function serialize_table(tbl)
    return "return " .. serialize_lua(tbl, 0) .. "\n"
end

-- Config + map handling -----------------------------------------------------
function GrimmoryShelfSync:load_config()
    log("loading config:", CONFIG_PATH)
    local loaded = {}
    local ok, result = pcall(dofile, CONFIG_PATH)
    if ok and type(result) == "table" then
        log("config loaded successfully")
        loaded = result
    else
        log("config missing or invalid, recreating defaults")
    end

    local config = {}
    local needs_write = not ok or type(result) ~= "table"
    for key, value in pairs(DEFAULT_CONFIG) do
        if loaded[key] == nil then
            needs_write = true
        end
        config[key] = loaded[key] ~= nil and loaded[key] or value
    end

    if needs_write then
        log("writing default config")
        self:save_config(config)
    end

    log("effective config base_dir =", config.base_dir)
    return config
end

function GrimmoryShelfSync:save_config(config)
    local data = serialize_table(config)
    local ok, err = write_file(CONFIG_PATH, data, "wb")
    if not ok then
        log("failed to write config:", err or "unknown error")
    end
end

function GrimmoryShelfSync:load_map()
    log("loading map:", MAP_PATH)
    local ok, result = pcall(dofile, MAP_PATH)
    if ok and type(result) == "table" then
        local count = 0
        for _ in pairs(result) do
            count = count + 1
        end
        log("map loaded with", count, "entries")
        return result
    end
    log("map missing or invalid, starting fresh")
    return {}
end

function GrimmoryShelfSync:save_map(map)
    local data = serialize_table(map)
    local ok, err = write_file(MAP_PATH, data, "wb")
    if not ok then
        log("failed to save map:", err or "unknown error")
    end
end

-- OPDS parsing --------------------------------------------------------------
local function parse_attributes(tag)
    local attributes = {}
    for key, value in tag:gmatch('([%w:_%-]+)%s*=%s*"([^"]-)"') do
        attributes[key] = value
    end
    for key, value in tag:gmatch("([%w:_%-]+)%s*=%s*'([^']-)'") do
        attributes[key] = value
    end
    return attributes
end

local function parse_opds_feed(xml)
    if type(xml) ~= "string" then
        log("ERROR: parse_opds_feed received non-string input")
        return {}
    end

    local sanitized = xml:gsub("\r", " "):gsub("\n", " ")
    local entries = {}

    for entry in sanitized:gmatch("<entry[^>]*>.-</entry>") do
        local id = trim(entry:match("<id>([^<]*)</id>"))
        if id and id ~= "" then
            local title = trim(entry:match("<title>([^<]*)</title>")) or id
            local download_url
            local download_type

            -- Find all link tags in the entry (handles both self-closing and regular tags)
            -- Pattern matches: <link ... /> or <link ...></link> or <link ...>
            -- Match everything from <link up to and including the closing > or />
            for link_tag in entry:gmatch("<link[^>]*>") do
                local attrs = parse_attributes(link_tag)
                -- Check for acquisition link; match "acquisition" anywhere in rel
                if attrs.rel and attrs.href then
                    if attrs.rel:find("opds%-spec%.org/acquisition") or
                       attrs.rel:find("acquisition") then
                        download_url = attrs.href
                        download_type = attrs.type  -- Capture the MIME type
                        log("Found acquisition link:", download_url, "rel:", attrs.rel, "type:", download_type)
                        break
                    end
                end
            end

            table.insert(entries, {
                id = id,
                title = title ~= "" and title or id,
                download_url = download_url,
                download_type = download_type,
            })
        end
    end

    if #entries == 0 then
        log("WARNING: No entries parsed from OPDS feed (XML length:", #xml, ")")
    end
    return entries
end

-- Download helpers ----------------------------------------------------------
local function qualify_filename_part(text)
    local cleaned = text or ""
    cleaned = cleaned:gsub("[%c/\\:*?\"<>|]", "_")
    cleaned = cleaned:gsub("%s+", "_")
    cleaned = cleaned:gsub("_+", "_")
    cleaned = cleaned:gsub("^_+", "")
    cleaned = cleaned:gsub("_+$", "")
    if cleaned == "" then
        cleaned = "book"
    end
    return cleaned
end

local function mime_type_to_extension(mime_type)
    if not mime_type or mime_type == "" then
        return ".bin"
    end

    -- Common MIME type to extension mappings
    local mime_map = {
        ["application/epub+zip"] = ".epub",
        ["application/epub"] = ".epub",
        ["application/x-epub+zip"] = ".epub",
        ["application/pdf"] = ".pdf",
        ["application/x-mobipocket-ebook"] = ".mobi",
        ["application/x-mobi8-ebook"] = ".azw3",
        ["text/html"] = ".html",
        ["text/plain"] = ".txt",
    }

    -- Check exact match first
    if mime_map[mime_type] then
        return mime_map[mime_type]
    end

    -- Check if it contains epub
    if mime_type:find("epub") then
        return ".epub"
    end

    -- Default fallback
    return ".bin"
end

local function guess_extension(url)
    if type(url) ~= "string" then
        return ".bin"
    end
    local last_segment = url:match("([^/?#]+)$")
    if not last_segment then
        return ".bin"
    end
    local ext = last_segment:match("(%.%w+)$")
    if not ext then
        return ".bin"
    end
    return ext
end

function GrimmoryShelfSync:reserve_filename(entry, used_paths)
    local base = qualify_filename_part(entry.title or entry.id or "book")
    -- Prefer MIME type from OPDS, fallback to URL extension
    local ext = entry.download_type and mime_type_to_extension(entry.download_type) or guess_extension(entry.download_url)
    log("Determined extension:", ext, "from type:", entry.download_type or "none", "url:", entry.download_url or "none")
    local candidate = base .. ext
    local counter = 1
    while used_paths[candidate] do
        counter = counter + 1
        candidate = string.format("%s_%d%s", base, counter, ext)
    end
    used_paths[candidate] = true
    return candidate
end

local function ensure_parent_dir(path)
    local dir = path:match("^(.*)/[^/]+$")
    if dir and dir ~= "" then
        mkdir_p(dir)
    end
end

-- Authentication helpers -----------------------------------------------------
local function build_auth_header(username, password)
    if username and username ~= "" and password and password ~= "" then
        local credentials = username .. ":" .. password
        local encoded = mime.b64(credentials)
        return "Basic " .. encoded
    end
    return nil
end

local function download_to_path(url, path, username, password)
    local http_ok, http = pcall(require, "socket.http")
    if not http_ok then
        return false, "socket.http unavailable"
    end
    local ltn12_ok, ltn12 = pcall(require, "ltn12")
    if not ltn12_ok then
        return false, "ltn12 unavailable"
    end

    ensure_parent_dir(path)
    local file, err = io.open(path, "wb")
    if not file then
        return false, err or "unable to open file"
    end

    local sink = ltn12.sink.file(file)
    local request_params = {
        url = url,
        sink = sink,
    }

    -- Add authentication header if credentials provided
    local auth_header = build_auth_header(username, password)
    if auth_header then
        request_params.headers = {
            ["Authorization"] = auth_header,
        }
    end

    local ok, status_code, _, status_line = http.request(request_params)
    if not ok then
        file:close()
        os.remove(path)
        return false, status_line or status_code or "download failed"
    end
    if tonumber(status_code) ~= 200 then
        file:close()
        os.remove(path)
        return false, "HTTP " .. tostring(status_code)
    end
    return true
end

-- HTTP fetch ----------------------------------------------------------------
function GrimmoryShelfSync:fetch_opds(url, username, password)
    local http_ok, http = pcall(require, "socket.http")
    if not http_ok then
        return nil, "socket.http unavailable"
    end
    local ltn12_ok, ltn12 = pcall(require, "ltn12")
    if not ltn12_ok then
        return nil, "ltn12 unavailable"
    end

    log("fetching OPDS feed:", url)

    local response_body = {}
    local request_params = {
        url = url,
        sink = ltn12.sink.table(response_body),
    }

    -- Add authentication header if credentials provided
    local auth_header = build_auth_header(username, password)
    if auth_header then
        request_params.headers = {
            ["Authorization"] = auth_header,
        }
    end

    local ok, status_code, response_headers, status_line = http.request(request_params)
    if not ok then
        log("HTTP request failed:", status_line or status_code or "unknown error")
        return nil, status_line or status_code or "request failed"
    end

    local body = table.concat(response_body)
    log("HTTP response status:", status_code, "body length:", #body)

    if tonumber(status_code) ~= 200 then
        log("HTTP error:", status_code, "body preview:", body:sub(1, 200))
        return nil, "HTTP " .. tostring(status_code)
    end

    if type(body) ~= "string" then
        log("ERROR: fetch_opds returned non-string body, type:", type(body))
        return nil, "Invalid response format"
    end

    return body
end

-- Core sync -----------------------------------------------------------------
function GrimmoryShelfSync:sync()
    log("starting sync")

    -- Show "Syncing, please wait..." dialog
    local wait_dialog = InfoMessage:new{
        text = "Syncing, please wait...",
        timeout = nil, -- Don't auto-dismiss
    }
    UIManager:show(wait_dialog)
    UIManager:forceRePaint()

    local function close_wait_dialog()
        UIManager:close(wait_dialog)
    end

    local config = self:load_config()
    if not config.opds_url or config.opds_url == "" then
        log("opds_url not configured")
        close_wait_dialog()
        return false
    end
    if not config.base_dir or config.base_dir == "" then
        log("base_dir not configured")
        close_wait_dialog()
        return false
    end
    if not mkdir_p(config.base_dir) then
        log("unable to create base_dir:", config.base_dir)
        close_wait_dialog()
        return false
    end

    local map = self:load_map()
    local feed, fetch_err = self:fetch_opds(config.opds_url, config.auth_username, config.auth_password)
    if not feed then
        log("failed to fetch OPDS feed:", fetch_err or "unknown error")
        close_wait_dialog()
        UIManager:show(InfoMessage:new{
            text = "Sync failed: " .. (fetch_err or "unknown error"),
            timeout = 3,
        })
        return false
    end

    local entries = parse_opds_feed(feed)
    if not entries then
        log("failed to parse OPDS feed")
        close_wait_dialog()
        UIManager:show(InfoMessage:new{
            text = "Sync failed: Could not parse OPDS feed",
            timeout = 3,
        })
        return false
    end
    log("parsed", #entries, "OPDS entries")

    -- Empty feed is valid - treat as empty list (will delete all if delete_missing is enabled)

    local desired = {}
    local used_paths = {}
    for id, record in pairs(map) do
        if type(record) == "table" then
            local rel_path = is_valid_rel_path(record.path)
            if rel_path then
                record.path = rel_path
            else
                map[id] = nil
            end
        else
            map[id] = nil
        end
    end

    local download_queue = {}
    for _, entry in ipairs(entries) do
        desired[entry.id] = entry
        local record = map[entry.id]
        local rel_path = record and is_valid_rel_path(record.path)
        local full_path = rel_path and join_path(config.base_dir, rel_path)
        if rel_path and full_path and file_exists(full_path) and entry.download_url then
            used_paths[rel_path] = true
        else
            table.insert(download_queue, {
                entry = entry,
                rel_path = rel_path,
            })
        end
    end

    local downloaded = 0
    for _, item in ipairs(download_queue) do
        local entry = item.entry
        if not entry.download_url then
            log("entry missing download URL, skipping:", entry.id)
        else
            local rel_path = item.rel_path
            if not rel_path or used_paths[rel_path] then
                rel_path = self:reserve_filename(entry, used_paths)
            else
                used_paths[rel_path] = true
            end
            local full_path = join_path(config.base_dir, rel_path)
            -- Resolve relative download URLs to absolute URLs
            local absolute_download_url = resolve_url(config.opds_url, entry.download_url)
            log("Downloading from:", absolute_download_url or entry.download_url)
            local ok, err = download_to_path(absolute_download_url, full_path, config.auth_username, config.auth_password)
            if ok then
                map[entry.id] = { path = rel_path }
                downloaded = downloaded + 1
                log("downloaded", entry.title or entry.id, "->", rel_path)
            else
                log("failed to download", entry.id, "-", err or "unknown error")
            end
        end
    end

    local deleted = 0
    if config.delete_missing then
        for id, record in pairs(map) do
            if not desired[id] then
                local rel_path = record and is_valid_rel_path(record.path)
                if rel_path then
                    local full_path = join_path(config.base_dir, rel_path)
                    os.remove(full_path)
                end
                map[id] = nil
                deleted = deleted + 1
            end
        end
    end

    self:save_map(map)
    log(string.format("sync complete (%d downloaded, %d deleted)", downloaded, deleted))

    -- Close wait dialog
    close_wait_dialog()

    -- Show summary dialog
    local summary_text
    if downloaded == 0 and deleted == 0 then
        summary_text = "No changes.\n\nAll books are up to date."
    else
        local added_text = string.format("%d book%s added", downloaded, downloaded == 1 and "" or "s")
        local removed_text = string.format("%d book%s removed", deleted, deleted == 1 and "" or "s")
        summary_text = string.format("%s\n%s\n\nNote: You may need to refresh the file browser to see changes.", added_text, removed_text)
    end

    -- Refresh file browser to show new/deleted files
    -- Note: KOReader's file browser doesn't automatically refresh, so we try multiple methods
    -- If none work, the user may need to manually refresh (swipe down or navigate away/back)
    local function try_refresh_fm(fm)
        if not fm then return false end
        if type(fm.onRefresh) == "function" then
            pcall(function() fm:onRefresh() end)
            return true
        elseif type(fm.refresh) == "function" then
            pcall(function() fm:refresh() end)
            return true
        elseif type(fm.reload) == "function" then
            pcall(function() fm:reload() end)
            return true
        end
        return false
    end

    UIManager:scheduleIn(0.2, function()
        -- Try to find and refresh the file manager
        -- Note: KOReader's file browser doesn't automatically refresh, so we try multiple methods
        -- If none work, the user may need to manually refresh (swipe down or navigate away/back)
        local reader_ui = rawget(_G, "ReaderUI") or rawget(_G, "reader_ui")
        local refreshed = try_refresh_fm(reader_ui and reader_ui.filemanager)
            or try_refresh_fm(self.ui and self.ui.filemanager)

        -- Method 3: Try navigating to the sync directory to trigger refresh
        if not refreshed and config.base_dir then
            UIManager:broadcastEvent("ChangeDirectory", config.base_dir)
        end

        -- Method 4: Send generic refresh events
        UIManager:broadcastEvent("Refresh")
        UIManager:broadcastEvent("FileManagerRefresh")
    end)

    -- Store dialog reference in self to ensure callback can access it
    self._summary_dialog = ButtonDialog:new{
        title = summary_text,
        buttons = {
            {
                {
                    text = "OK",
                    callback = function()
                        UIManager:close(self._summary_dialog)
                        self._summary_dialog = nil
                    end,
                },
            },
        },
    }
    UIManager:show(self._summary_dialog)

    return true
end

-- Configuration UI ---------------------------------------------------------
local function build_config_update(config, overrides)
    local base = {
        opds_url = config.opds_url or "",
        base_dir = config.base_dir or DEFAULT_CONFIG.base_dir,
        delete_missing = config.delete_missing ~= nil and config.delete_missing or DEFAULT_CONFIG.delete_missing,
        auth_username = config.auth_username or "",
        auth_password = config.auth_password or "",
    }
    for k, v in pairs(overrides) do
        base[k] = v
    end
    return base
end

function GrimmoryShelfSync:set_opds_url()
    local config = self:load_config()
    local input_dialog
    input_dialog = InputDialog:new{
        title = "Set OPDS URL",
        input = config.opds_url or "",
        input_hint = "OPDS feed URL",
        buttons = {
            {
                {
                    text = "Cancel",
                    id = "close",
                    callback = function()
                        UIManager:close(input_dialog)
                    end,
                },
                {
                    text = "OK",
                    is_enter_default = true,
                    callback = function()
                        local value = (input_dialog:getInputText() or ""):match("^%s*(.-)%s*$")
                        if value and value ~= "" then
                            self:save_config(build_config_update(config, { opds_url = value }))
                            UIManager:close(input_dialog)
                            UIManager:show(InfoMessage:new{
                                text = "OPDS URL saved",
                                timeout = 2,
                            })
                        else
                            UIManager:show(InfoMessage:new{
                                text = "OPDS URL cannot be empty",
                                timeout = 2,
                            })
                        end
                    end,
                },
            }
        },
    }
    UIManager:show(input_dialog)
    input_dialog:onShowKeyboard()
end

function GrimmoryShelfSync:set_username()
    local config = self:load_config()
    local input_dialog
    input_dialog = InputDialog:new{
        title = "Set Username",
        input = config.auth_username or "",
        input_hint = "Authentication username (optional)",
        buttons = {
            {
                {
                    text = "Cancel",
                    id = "close",
                    callback = function()
                        UIManager:close(input_dialog)
                    end,
                },
                {
                    text = "OK",
                    is_enter_default = true,
                    callback = function()
                        local value = input_dialog:getInputText() or ""
                        self:save_config(build_config_update(config, { auth_username = value }))
                        UIManager:close(input_dialog)
                        UIManager:show(InfoMessage:new{
                            text = "Username saved",
                            timeout = 2,
                        })
                    end,
                },
            }
        },
    }
    UIManager:show(input_dialog)
    input_dialog:onShowKeyboard()
end

function GrimmoryShelfSync:set_password()
    local config = self:load_config()
    local input_dialog
    input_dialog = InputDialog:new{
        title = "Set Password",
        input = config.auth_password or "",
        input_hint = "Authentication password (optional)",
        text_type = "password",
        buttons = {
            {
                {
                    text = "Cancel",
                    id = "close",
                    callback = function()
                        UIManager:close(input_dialog)
                    end,
                },
                {
                    text = "OK",
                    is_enter_default = true,
                    callback = function()
                        local value = input_dialog:getInputText() or ""
                        self:save_config(build_config_update(config, { auth_password = value }))
                        UIManager:close(input_dialog)
                        UIManager:show(InfoMessage:new{
                            text = "Password saved",
                            timeout = 2,
                        })
                    end,
                },
            }
        },
    }
    UIManager:show(input_dialog)
    input_dialog:onShowKeyboard()
end

function GrimmoryShelfSync:toggle_delete_missing()
    local config = self:load_config()
    local new_delete_missing = not (config.delete_missing ~= nil and config.delete_missing or DEFAULT_CONFIG.delete_missing)
    self:save_config(build_config_update(config, { delete_missing = new_delete_missing }))
    UIManager:show(InfoMessage:new{
        text = string.format("Delete missing: %s", new_delete_missing and "enabled" or "disabled"),
        timeout = 2,
    })
end

-- KOReader menu integration -------------------------------------------------
function GrimmoryShelfSync:init()
    self.ui.menu:registerToMainMenu(self)
end

function GrimmoryShelfSync:addToMainMenu(menu_items)
    -- Menu items are inserted via insert_menu.lua after cloud_storage
    -- These are the actual menu item definitions that will be placed by insert_menu.lua
    menu_items.grimmory_shelf_sync = {
        text = "Grimmory Shelf Sync",
        callback = function()
            self:sync()
        end,
    }

    menu_items.grimmory_shelf_sync_configure = {
        text = "Grimmory Configuration",
        sub_item_table = {
            {
                text = "Set URL",
                callback = function()
                    self:set_opds_url()
                end,
            },
            {
                text = "Set Username",
                callback = function()
                    self:set_username()
                end,
            },
            {
                text = "Set Password",
                callback = function()
                    self:set_password()
                end,
            },
            {
                text_func = function()
                    local config = self:load_config()
                    local delete_missing_enabled = config.delete_missing ~= nil and config.delete_missing or DEFAULT_CONFIG.delete_missing
                    return (delete_missing_enabled and "☑ " or "☐ ") .. "Delete missing"
                end,
                callback = function(touchmenu_instance)
                    self:toggle_delete_missing()
                    -- Refresh menu to show updated checkbox state
                    if touchmenu_instance then
                        touchmenu_instance:updateItems()
                    end
                end,
            },
        },
    }
end

-- Load insert_menu.lua to modify menu order (must be after addToMainMenu definition)
require("insert_menu")

return GrimmoryShelfSync

