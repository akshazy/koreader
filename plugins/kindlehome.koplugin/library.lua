--[[--
Collects the books shown on the Kindle-style home screen: scans the home
folder, classifies files (Books / Docs / Periodicals), reads reading progress
from the sidecar files, and sorts them.

Everything here uses long-standing KOReader APIs (lfs, DocSettings,
ReadHistory, ReadCollection, DocumentRegistry), so it keeps working on
older KOReader releases too.
]]

local DocSettings = require("docsettings")
local DocumentRegistry = require("document/documentregistry")
local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")

local Library = {}

local MAX_DEPTH = 5
local MAX_FILES = 3000

local BOOK_EXT = {
    epub = true, mobi = true, azw = true, azw3 = true, prc = true, pdb = true,
    fb2 = true, fb3 = true, kepub = true,
}
local PERIODICAL_EXT = {
    cbz = true, cbr = true, cb7 = true, cbt = true,
}
-- Folder names that hold periodicals (News downloader saves to "news").
local PERIODICAL_DIRS = { "periodical", "magazine", "newspaper", "news" }

-- Book metadata (title/authors) from the Cover browser database, if available.
local BookInfoManager
local function getBookInfoManager()
    if BookInfoManager == nil then
        local ok, bim = pcall(require, "bookinfomanager")
        BookInfoManager = ok and bim or false
        if not ok then
            logger.info("KindleHome: Cover browser plugin not available, using file names and plain covers")
        end
    end
    return BookInfoManager or nil
end
Library.getBookInfoManager = getBookInfoManager

local function prettifyName(filename)
    local name = filename:gsub("%.[^%.]+$", "")
    name = name:gsub("%.kepub$", "")
    name = name:gsub("[_]+", " ")
    return name
end

function Library.getCategory(path, ext)
    local lower = path:lower()
    for _, d in ipairs(PERIODICAL_DIRS) do
        if lower:find("/" .. d, 1, true) then
            return "periodical"
        end
    end
    if PERIODICAL_EXT[ext] then return "periodical" end
    if BOOK_EXT[ext] then return "book" end
    return "doc"
end

local function scanDir(dir, depth, out)
    if depth > MAX_DEPTH or #out >= MAX_FILES then return end
    local ok, iter, dir_obj = pcall(lfs.dir, dir)
    if not ok then return end
    for name in iter, dir_obj do
        if name ~= "." and name ~= ".." and name:sub(1, 1) ~= "." then
            local path = dir .. "/" .. name
            local attr = lfs.attributes(path)
            if attr then
                if attr.mode == "directory" then
                    -- skip sidecar folders and Kindle's own system folders
                    if not name:match("%.sdr$") and not name:match("^dictionaries$") then
                        scanDir(path, depth + 1, out)
                    end
                elseif attr.mode == "file" then
                    if DocumentRegistry:hasProvider(path) then
                        local ext = util.getFileNameSuffix(name):lower()
                        table.insert(out, {
                            path = path,
                            filename = name,
                            ext = ext,
                            size = attr.size or 0,
                            mtime = attr.modification or 0,
                            category = Library.getCategory(path, ext),
                        })
                        if #out >= MAX_FILES then return end
                    end
                end
            end
        end
    end
end

--- Scans the root folder and returns a list of book entries.
function Library.scan(root)
    local out = {}
    if root then
        scanDir(root:gsub("/$", ""), 1, out)
    end
    -- reading history: last read time
    local ok, ReadHistory = pcall(require, "readhistory")
    local last_read = {}
    if ok and ReadHistory then
        if ReadHistory.reload then pcall(ReadHistory.reload, ReadHistory) end
        for _, item in ipairs(ReadHistory.hist or {}) do
            if item.file and not last_read[item.file] then
                last_read[item.file] = item.time
            end
        end
    end
    for _, b in ipairs(out) do
        b.last_read = last_read[b.path]
        b.recent = b.last_read or b.mtime
    end
    return out
end

--- Fills title/authors (cheap: one sqlite query, no cover).
function Library.fillMeta(book)
    if book.meta_done then return end
    book.meta_done = true
    book.title = prettifyName(book.filename)
    book.authors = ""
    local bim = getBookInfoManager()
    if bim then
        local ok, info = pcall(bim.getBookInfo, bim, book.path, false)
        if ok and info then
            if info.title and info.title ~= "" then book.title = info.title end
            if info.authors and info.authors ~= "" then
                book.authors = info.authors:gsub("\n", ", ")
            end
            book.pages = book.pages or info.pages
        end
    end
end

--- Fills reading progress from the book's sidecar (.sdr) file.
function Library.fillProgress(book)
    if book.progress_done then return end
    book.progress_done = true
    book.opened = false
    book.percent = 0
    book.status = nil
    local ok, has = pcall(DocSettings.hasSidecarFile, DocSettings, book.path)
    if not ok or not has then return end
    local ok2, ds = pcall(DocSettings.open, DocSettings, book.path)
    if not ok2 or not ds then return end
    book.opened = true
    book.percent = tonumber(ds:readSetting("percent_finished")) or 0
    local summary = ds:readSetting("summary")
    book.status = summary and summary.status or "reading"
    local pages = ds:readSetting("doc_pages")
    if not pages then
        local stats = ds:readSetting("stats")
        if stats and stats.pages and stats.pages ~= 0 then pages = stats.pages end
    end
    if pages then book.pages = pages end
    if ds.close then pcall(ds.close, ds) end
end

--- Progress label shown under covers: "4%", "Read", "New".
function Library.progressLabel(book)
    Library.fillProgress(book)
    if book.status == "complete" then return "Read", 100 end
    if not book.opened then return "New", 0 end
    local pct = math.floor(book.percent * 100 + 0.5)
    return pct .. "%", pct
end

function Library.formatSize(bytes)
    if bytes >= 1024 * 1024 then
        return string.format("%.1f MB", bytes / (1024 * 1024))
    end
    return string.format("%d KB", math.max(1, math.floor(bytes / 1024 + 0.5)))
end

--- Second line in the list view: "Page 35 of 845 · 1.2 MB".
function Library.metaLine(book, _)
    Library.fillProgress(book)
    local part
    if book.status == "complete" then
        part = _("Finished")
    elseif not book.opened then
        part = _("Not started")
    elseif book.pages and book.pages > 0 then
        local page = math.max(1, math.floor(book.percent * book.pages + 0.5))
        part = string.format(_("Page %d of %d"), page, book.pages)
    else
        part = string.format(_("%d%% read"), math.floor(book.percent * 100 + 0.5))
    end
    return part .. " · " .. Library.formatSize(book.size)
end

--- Collections: returns sorted list of { name, files = {path=true} }.
function Library.getCollections()
    local list = {}
    local ok, ReadCollection = pcall(require, "readcollection")
    if not ok or not ReadCollection then return list end
    if ReadCollection._read then pcall(ReadCollection._read, ReadCollection) end
    for name, coll in pairs(ReadCollection.coll or {}) do
        local files = {}
        local n = 0
        for key, item in pairs(coll) do
            local file = type(item) == "table" and item.file or key
            if type(file) == "string" and lfs.attributes(file, "mode") == "file" then
                files[file] = true
                n = n + 1
            end
        end
        table.insert(list, { name = name, files = files, count = n })
    end
    table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)
    return list
end

local function lessText(a, b)
    a, b = (a or ""):lower(), (b or ""):lower()
    return a < b
end

--- Sorts books in place. sort_by: "recent" | "title" | "author" | "collection".
function Library.sort(books, sort_by, collections)
    if sort_by == "title" or sort_by == "author" or sort_by == "collection" then
        for _, b in ipairs(books) do Library.fillMeta(b) end
    end
    if sort_by == "title" then
        table.sort(books, function(a, b) return lessText(a.title, b.title) end)
    elseif sort_by == "author" then
        table.sort(books, function(a, b)
            if (a.authors or "") == (b.authors or "") then return lessText(a.title, b.title) end
            if a.authors == "" then return false end
            if b.authors == "" then return true end
            return lessText(a.authors, b.authors)
        end)
    elseif sort_by == "collection" then
        local first = {}
        for _, c in ipairs(collections or {}) do
            for file in pairs(c.files) do
                if not first[file] then first[file] = c.name end
            end
        end
        table.sort(books, function(a, b)
            local ca, cb = first[a.path], first[b.path]
            if ca == cb then return lessText(a.title, b.title) end
            if not ca then return false end
            if not cb then return true end
            return lessText(ca, cb)
        end)
    else -- recent
        table.sort(books, function(a, b)
            if a.recent == b.recent then return a.filename < b.filename end
            return a.recent > b.recent
        end)
    end
    return books
end

--- Most recently read book that is not finished (for "Continue reading").
function Library.getContinueReading(books)
    local best
    for _, b in ipairs(books) do
        if b.last_read and (not best or b.last_read > best.last_read) then
            Library.fillProgress(b)
            if b.status ~= "complete" then
                best = b
            end
        end
    end
    -- also look at history entries outside the home folder
    if not best then
        local ok, ReadHistory = pcall(require, "readhistory")
        if ok and ReadHistory then
            for _, item in ipairs(ReadHistory.hist or {}) do
                if item.file and lfs.attributes(item.file, "mode") == "file" then
                    local attr = lfs.attributes(item.file)
                    local name = item.file:match("([^/]+)$")
                    local ext = util.getFileNameSuffix(name):lower()
                    local b = {
                        path = item.file, filename = name, ext = ext,
                        size = attr.size or 0, mtime = attr.modification or 0,
                        last_read = item.time, recent = item.time,
                        category = Library.getCategory(item.file, ext),
                    }
                    Library.fillProgress(b)
                    if b.status ~= "complete" then
                        best = b
                        break
                    end
                end
            end
        end
    end
    return best
end

return Library
