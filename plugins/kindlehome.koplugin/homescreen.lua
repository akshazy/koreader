--[[--
Kindle-style home screen, drawn to match the greyscale mockup
(758 x 1024, Kindle Paperwhite 1).

Layout, top to bottom:
  status bar  : device name, clock, Wi-Fi, battery
  icon bar    : Home, Back, Light, Store, Search, Menu
  type tabs   : All Items, Books, Docs, Periodicals, Collections
  sort row    : Recent, Title, Author, Collection + cover/list toggle
  cover view  : Continue reading card, "Your library", 4 x 2 cover grid
  list view   : 7 rows with cover, title, author, type, progress
  pager       : < 1 / 2 >

All sizes are the mockup's pixels, scaled by the screen width / 758, so the
screen is pixel-exact on the Paperwhite 1 and still fits other screens.
]]

local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local Device = require("device")
local Event = require("ui/event")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local IconWidget = require("ui/widget/iconwidget")
local ImageWidget = require("ui/widget/imagewidget")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local Library = require("library")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")
local Screen = Device.screen

local PLUGIN_DIR = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "plugins/kindlehome.koplugin")
local ICON_DIR = PLUGIN_DIR .. "/icons/"

-- Mockup design size (Kindle Paperwhite 1)
local DESIGN_W, DESIGN_H = 758, 1024

local SANS = "NotoSans-Regular.ttf"
local SANS_BOLD = "NotoSans-Bold.ttf"
local SERIF_BOLD = "NotoSerif-Bold.ttf"

local TABS = {
    { id = "all", label = _("All Items") },
    { id = "book", label = _("Books") },
    { id = "doc", label = _("Docs") },
    { id = "periodical", label = _("Periodicals") },
    { id = "collections", label = _("Collections") },
}
local SORTS = {
    { id = "recent", label = _("Recent") },
    { id = "title", label = _("Title") },
    { id = "author", label = _("Author") },
    { id = "collection", label = _("Collection") },
}
local CATEGORY_LABEL = {
    book = _("BOOK"),
    doc = _("DOC"),
    periodical = _("PERIODICAL"),
}

--- #rrggbb grey level (0..255) to a Blitbuffer colour
local function grey(v)
    return Blitbuffer.Color8(v)
end
local C = {
    white = grey(0xFF), black = grey(0x00), ink = grey(0x11), c22 = grey(0x22),
    c33 = grey(0x33), c44 = grey(0x44), c55 = grey(0x55), c88 = grey(0x88), c99 = grey(0x99),
    cbb = grey(0xBB), ccc = grey(0xCC), cdd = grey(0xDD), cee = grey(0xEE),
}

local HomeScreen = InputContainer:extend{
    name = "kindlehome_screen",
    covers_fullscreen = true, -- UIManager does not need to repaint what is below
    ui = nil, -- the FileManager
    plugin = nil,
}

function HomeScreen:init()
    self.W, self.H = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.W, h = self.H }
    self.S = math.min(self.W / DESIGN_W, self.H / DESIGN_H)
    -- Font:getFace() multiplies by Screen:scaleBySize(); undo that so we get real pixels
    self.font_unscale = 100 / Screen:scaleBySize(100)

    self.view = G_reader_settings:readSetting("kindlehome_view") or "grid"
    self.sort_by = G_reader_settings:readSetting("kindlehome_sort") or "recent"
    self.tab = G_reader_settings:readSetting("kindlehome_tab") or "all"
    self.page = 1
    self.collection = nil

    self.faces = {}
    self.icons = {}
    self.covers = {}
    self.cover_tried = {}
    self.hits = {}

    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = self.dimen } },
        Hold = { GestureRange:new{ ges = "hold", range = self.dimen } },
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
    if Device:hasKeys() then
        self.key_events = {
            NextPageKey = { { Device.input.group.PgFwd } },
            PrevPageKey = { { Device.input.group.PgBack } },
        }
    end

    self:reload()
    self:scheduleClock()
end

-- ---------------------------------------------------------------- helpers

function HomeScreen:px(v)
    return math.floor(v * self.S + 0.5)
end

--- Line width that stays at least 1 px
function HomeScreen:lw(v)
    return math.max(1, math.floor(v * self.S + 0.5))
end

function HomeScreen:face(name, size_px)
    local key = name .. size_px
    if not self.faces[key] then
        local size = math.max(4, size_px * self.S * self.font_unscale)
        self.faces[key] = Font:getFace(name, size) or Font:getFace("cfont", size)
    end
    return self.faces[key]
end

function HomeScreen:icon(name, w, h)
    local key = name .. "_" .. w .. "x" .. (h or w)
    if not self.icons[key] then
        self.icons[key] = IconWidget:new{
            file = ICON_DIR .. name .. ".svg",
            width = self:px(w),
            height = self:px(h or w),
            alpha = true,
        }
    end
    return self.icons[key]
end

function HomeScreen:addHit(x, y, w, h, tap, hold)
    table.insert(self.hits, { x = x, y = y, w = w, h = h, tap = tap, hold = hold })
end

--- Draws text. opts: face, color, max_width, align ("left"|"center"|"right"),
--- x, y (top), or x and baseline (bl), box_w (for align), box_h (vertical centring)
--- Returns width, height of the drawn text.
function HomeScreen:text(bb, str, opts)
    local tw = TextWidget:new{
        text = str,
        face = opts.face,
        fgcolor = opts.color or C.ink,
        max_width = opts.max_width,
        padding = 0,
    }
    local size = tw:getSize()
    local x = opts.x
    if opts.align == "center" then
        x = x + math.floor(((opts.box_w or 0) - size.w) / 2)
    elseif opts.align == "right" then
        x = x + (opts.box_w or 0) - size.w
    end
    local y = opts.y
    if opts.bl then
        y = opts.bl - tw:getBaseline()
    elseif opts.box_h then
        y = y + math.floor((opts.box_h - size.h) / 2)
    end
    tw:paintTo(bb, x, y)
    tw:free()
    return size.w, size.h
end

function HomeScreen:measure(str, face)
    local tw = TextWidget:new{ text = str, face = face, padding = 0 }
    local size = tw:getSize()
    tw:free()
    return size.w, size.h
end

-- ------------------------------------------------------------------- data

function HomeScreen:getRoot()
    return G_reader_settings:readSetting("home_dir")
        or (self.ui and self.ui.file_chooser and self.ui.file_chooser.path)
        or require("apps/filemanager/filemanagerutil").getDefaultDir()
end

function HomeScreen:reload()
    self:freeCovers()
    self.cover_tried = {}
    self.root = self:getRoot()
    self.books = Library.scan(self.root)
    self.books_by_path = {}
    for _, b in ipairs(self.books) do self.books_by_path[b.path] = b end
    self.collections = Library.getCollections()
    self.continue_book = Library.getContinueReading(self.books)
    self:applyFilter()
end

function HomeScreen:entryForFile(path)
    if self.books_by_path[path] then return self.books_by_path[path] end
    local attr = lfs.attributes(path)
    if not attr then return end
    local name = path:match("([^/]+)$")
    local ext = require("util").getFileNameSuffix(name):lower()
    local b = {
        path = path, filename = name, ext = ext, size = attr.size or 0,
        mtime = attr.modification or 0, recent = attr.modification or 0,
        category = Library.getCategory(path, ext),
    }
    self.books_by_path[path] = b
    return b
end

function HomeScreen:applyFilter()
    local items = {}
    self.showing_collections = false
    if self.tab == "collections" and not self.collection then
        self.showing_collections = true
        for _, c in ipairs(self.collections) do
            table.insert(items, { is_collection = true, name = c.name, count = c.count, coll = c })
        end
    else
        if self.collection then
            for file in pairs(self.collection.files) do
                local b = self:entryForFile(file)
                if b then table.insert(items, b) end
            end
        else
            for _, b in ipairs(self.books) do
                if self.tab == "all" or b.category == self.tab then
                    table.insert(items, b)
                end
            end
        end
        Library.sort(items, self.sort_by, self.collections)
    end
    self.items = items
    -- Page 1 of the cover view holds fewer covers (card, "Discover" text, artwork)
    local _l1, first_count = self:computeLayout(1)
    local _l2, rest_count = self:computeLayout(2)
    self.first_count, self.rest_count = first_count, rest_count
    if #items <= first_count then
        self.pages = 1
    else
        self.pages = 1 + math.ceil((#items - first_count) / rest_count)
    end
    if self.page > self.pages then self.page = self.pages end
    if self.page < 1 then self.page = 1 end
    self:updateLayout()
end

function HomeScreen:updateLayout()
    self.L, self.per_page = self:computeLayout(self.page)
end

--- Index of the first item on a page
function HomeScreen:pageStart(page)
    if page <= 1 then return 1 end
    return self.first_count + (page - 2) * self.rest_count + 1
end

--- Page that shows the item at index i
function HomeScreen:pageOf(i)
    if i <= self.first_count then return 1 end
    return 2 + math.floor((i - self.first_count - 1) / self.rest_count)
end

-- ----------------------------------------------------------------- layout

function HomeScreen:computeLayout(page)
    local px = function(v) return self:px(v) end
    local L = {}
    -- Bands, in Paperwhite 1 pixels, matched to the stock Kindle home screen.
    L.status_h = px(44)
    L.toolbar_y = L.status_h
    L.toolbar_h = px(78)
    L.tabs_y = L.toolbar_y + L.toolbar_h
    L.tabs_h = px(60)
    L.sort_y = L.tabs_y + L.tabs_h
    L.sort_h = px(62)
    L.content_y = L.sort_y + L.sort_h
    L.pad = px(22)
    -- No bottom bar: the page number ("1/2") sits right under the last row.
    L.pagenum_h = px(40)
    L.bottom = self.H - px(6)
    L.pager_y = L.bottom -- bottom of the content area (used by the empty message)

    if self.view == "list" then
        L.list_y = L.content_y + self:lw(2)
        L.row_h = px(114)
        local rows = math.floor((L.bottom - L.pagenum_h - L.list_y) / L.row_h)
        return L, math.max(1, rows)
    else
        -- Page 1 is the "home" page, like the stock Kindle: Continue reading card, one row of
        -- covers, "Discover new titles online" and artwork. Later pages are all covers.
        local y = L.content_y
        L.col_gap = px(18)
        L.row_gap = px(14)
        L.below_h = px(6) + px(22)
        local browsing = not self.showing_collections and not self.collection
        L.showcase = page == 1 and browsing and self.H > self.W
        L.card = page == 1 and browsing and self.continue_book ~= nil
            and (self.tab == "all" or self.tab == self.continue_book.category)
        if L.card then
            L.card_y = y + px(8)
            L.card_h = px(150)
            y = L.card_y + L.card_h + px(6)
        end
        L.grid_y = y + px(10)
        local stock_w, stock_h = px(215), px(325)
        local rows, cover_h
        if L.showcase then
            rows = 1
            -- leave room for the "Discover" lines under the covers
            cover_h = math.min(stock_h, L.bottom - L.pagenum_h - px(150) - L.grid_y - L.below_h)
        else
            local avail = L.bottom - L.pagenum_h - L.grid_y
            rows = math.floor((avail + L.row_gap) / (stock_h + L.below_h + L.row_gap))
            rows = math.max(rows, (self.H > self.W) and 2 or 1)
            cover_h = math.min(stock_h, math.floor((avail + L.row_gap) / rows) - L.below_h - L.row_gap)
        end
        cover_h = math.max(px(60), cover_h)
        local cover_w = math.floor(cover_h * 215 / 325 + 0.5)
        local cols = math.max(1, math.floor((self.W - 2 * L.pad + L.col_gap) / (cover_w + L.col_gap)))
        L.cols = cols
        L.cell_w = math.floor((self.W - 2 * L.pad - (cols - 1) * L.col_gap) / cols)
        L.cover_w = math.min(cover_w, L.cell_w)
        L.cover_h = math.floor(L.cover_w * 325 / 215 + 0.5)
        L.rows = rows
        return L, cols * rows
    end
end

-- ------------------------------------------------------------------ paint

function HomeScreen:paintTo(bb, x, y)
    self.hits = {}
    self.need_covers = {}
    bb:paintRect(x, y, self.W, self.H, C.white)
    self:paintStatusBar(bb)
    self:paintToolbar(bb)
    self:paintTabs(bb)
    self:paintSortRow(bb)
    if #self.items == 0 then
        self:paintEmpty(bb)
    elseif self.view == "list" then
        self:paintList(bb)
    else
        if self.L.showcase then self:paintArt(bb) end
        if self.L.card then self:paintCard(bb) end
        self:paintGrid(bb)
    end
    self:paintPageNumber(bb)
    -- extract missing covers after this paint
    if next(self.need_covers) then
        UIManager:nextTick(function() self:extractCovers() end)
    end
end

function HomeScreen:paintStatusBar(bb)
    -- Black bar with white text, like the stock Kindle UI
    local L = self.L
    local h = L.status_h
    bb:paintRect(0, 0, self.W, h, C.black)
    local face = self:face(SANS_BOLD, 18)
    local pad = self:px(18)
    local name = G_reader_settings:readSetting("kindlehome_device_name") or _("My Kindle")
    self:text(bb, name, { face = face, color = C.white, x = pad, y = 0, box_h = h,
        max_width = math.floor(self.W / 2) - pad - self:px(60) })
    -- clock
    local twelve = G_reader_settings:isTrue("twelve_hour_clock")
    local clock
    local ok, datetime = pcall(require, "datetime")
    if ok and datetime.secondsToHour then
        clock = datetime.secondsToHour(os.time(), twelve)
    else
        clock = os.date(twelve and "%I:%M %p" or "%H:%M"):gsub("^0", "")
    end
    self:text(bb, clock, { face = face, color = C.white, x = 0, y = 0, box_w = self.W, box_h = h, align = "center" })
    -- battery
    local right = self.W - pad
    local powerd = Device.getPowerDevice and Device:getPowerDevice()
    local cap, charging
    if powerd and Device:hasBattery() then
        cap = powerd:getCapacity()
        charging = powerd:isCharging()
    end
    if cap then
        local body_w, bh = self:px(30), self:px(17)
        local nub_w = self:px(3)
        local bx, by = right - body_w - nub_w, math.floor((h - bh) / 2)
        local line = self:lw(2)
        bb:paintBorder(bx, by, body_w, bh, line, C.white)
        bb:paintRect(bx + body_w, by + self:px(5), nub_w, bh - 2 * self:px(5), C.white)
        local inset = line + self:lw(1.5)
        local inner = body_w - 2 * inset
        local fill = math.floor(inner * math.min(100, math.max(0, cap)) / 100 + 0.5)
        if fill > 0 then
            bb:paintRect(bx + inset, by + inset, fill, bh - 2 * inset, C.white)
        end
        if charging then
            -- black "+" over the white fill
            local cx, cy = bx + math.floor(body_w / 2), by + math.floor(bh / 2)
            local arm = self:px(4)
            local t = self:lw(2)
            bb:paintRect(cx - arm, cy - math.floor(t / 2), 2 * arm, t, C.black)
            bb:paintRect(cx - math.floor(t / 2), cy - arm, t, 2 * arm, C.black)
        end
        local label = cap .. "%"
        local tw = self:measure(label, face)
        right = bx - self:px(8) - tw
        self:text(bb, label, { face = face, color = C.white, x = right, y = 0, box_h = h })
        right = right - self:px(18)
    end
    -- wifi
    local NetworkMgr = require("ui/network/manager")
    local wifi_on = NetworkMgr.isWifiOn and NetworkMgr:isWifiOn()
    if wifi_on then
        local connected = NetworkMgr.isConnected and NetworkMgr:isConnected()
        local icon = self:icon(connected and "wifi" or "wifi_off", 25, 20)
        local isz = icon:getSize()
        icon:paintTo(bb, right - isz.w, math.floor((h - isz.h) / 2))
    end
end

function HomeScreen:paintToolbar(bb)
    -- Bold filled icons, no captions; each button is a full sixth of the width
    local L = self.L
    local y0, h = L.toolbar_y, L.toolbar_h
    local buttons = {
        { icon = "home", cb = function() self:onHomeButton() end },
        { icon = "back", cb = function() self:onBackButton() end },
        { icon = "light", cb = function() self:onLightButton() end },
        { icon = "store", cb = function() self:onStoreButton() end },
        { icon = "search", cb = function() self:onSearchButton() end },
        { icon = "menu", cb = function() self:onMenuButton() end },
    }
    local bw = self.W / #buttons
    local icon_sz = self:px(42)
    local line = self:lw(3)
    for i, b in ipairs(buttons) do
        local bx = math.floor((i - 1) * bw)
        local w = math.floor(i * bw) - bx
        local icon = self:icon(b.icon, 42)
        icon:paintTo(bb, bx + math.floor((w - icon_sz) / 2), y0 + math.floor((h - line - icon_sz) / 2))
        self:addHit(bx, y0, w, h, b.cb)
    end
    bb:paintRect(0, y0 + h - line, self.W, line, C.black)
end

function HomeScreen:paintTabs(bb)
    -- Stock Kindle style: large black text, the current one in bold, "|" between
    local L = self.L
    local y0, h = L.tabs_y, L.tabs_h
    local pad = self:px(18)
    local face_on, face_off = self:face(SANS_BOLD, 24), self:face(SANS, 24)
    local widths, total = {}, 0
    for i, t in ipairs(TABS) do
        -- measure in bold so the row does not jump when the current tab changes
        widths[i] = self:measure(t.label, face_on)
        total = total + widths[i]
    end
    local gap = math.max(self:px(12), (self.W - 2 * pad - total) / (#TABS - 1))
    local x = pad
    for i, t in ipairs(TABS) do
        local active = t.id == self.tab
        local bx = math.floor(x)
        self:text(bb, t.label, {
            face = active and face_on or face_off, color = C.black,
            x = bx, y = y0, box_w = widths[i], box_h = h, align = "center",
            max_width = widths[i],
        })
        if i < #TABS then
            self:text(bb, "|", { face = face_off, color = C.c55, x = math.floor(x + widths[i]), y = y0,
                box_w = math.floor(gap), box_h = h, align = "center" })
        end
        -- tap area spreads into the gaps so the whole row is touchable
        self:addHit(math.floor(bx - gap / 2), y0, math.floor(widths[i] + gap), h, function() self:setTab(t.id) end)
        x = x + widths[i] + gap
    end
end

function HomeScreen:paintSortRow(bb)
    local L = self.L
    local y0, h = L.sort_y, L.sort_h
    local x = L.pad
    local chip_face = self:face(SANS_BOLD, 17)
    local line = self:lw(2)
    local chip_h = self:px(46)
    local chip_y = y0 + math.floor((h - chip_h) / 2)
    -- cover / list toggle on the right
    local btn_w = self:px(56)
    local tw = 2 * btn_w + 3 * line
    local tx = self.W - L.pad - tw
    -- sort buttons share the space left of the toggle
    local avail = tx - self:px(14) - x
    local gap = self:px(8)
    local widths, total = {}, 0
    for i, s in ipairs(SORTS) do
        widths[i] = self:measure(s.label, chip_face) + 2 * self:px(12) + 2 * line
        total = total + widths[i]
    end
    local extra = math.floor((avail - total - gap * (#SORTS - 1)) / #SORTS)
    if extra < 0 then
        -- too wide: shrink padding evenly
        for i in ipairs(widths) do widths[i] = widths[i] + extra end
    else
        for i in ipairs(widths) do widths[i] = widths[i] + extra end
    end
    for i, s in ipairs(SORTS) do
        local active = s.id == self.sort_by
        local cw = widths[i]
        if active then
            bb:paintRect(x, chip_y, cw, chip_h, C.black)
        else
            bb:paintBorder(x, chip_y, cw, chip_h, line, C.black)
        end
        self:text(bb, s.label, {
            face = chip_face, color = active and C.white or C.black,
            x = x, y = chip_y, box_w = cw, box_h = chip_h, align = "center", max_width = cw - 2 * line,
        })
        self:addHit(x, y0, cw, h, function() self:setSort(s.id) end)
        x = x + cw + gap
    end
    local grid_on = self.view ~= "list"
    bb:paintBorder(tx, chip_y, tw, chip_h, line, C.black)
    bb:paintRect(tx + line + btn_w, chip_y, line, chip_h, C.black)
    local on_x = grid_on and tx + line or tx + 2 * line + btn_w
    bb:paintRect(on_x, chip_y + line, btn_w, chip_h - 2 * line, C.black)
    local gi = self:icon(grid_on and "grid_on" or "grid_off", 24)
    local li = self:icon(grid_on and "list_off" or "list_on", 24)
    local isz = self:px(24)
    local iy = chip_y + math.floor((chip_h - isz) / 2)
    gi:paintTo(bb, tx + line + math.floor((btn_w - isz) / 2), iy)
    li:paintTo(bb, tx + 2 * line + btn_w + math.floor((btn_w - isz) / 2), iy)
    self:addHit(tx, y0, btn_w + line, h, function() self:setView("grid") end)
    self:addHit(tx + line + btn_w, y0, self.W - (tx + line + btn_w), h, function() self:setView("list") end)
    bb:paintRect(0, y0 + h - self:lw(1), self.W, self:lw(1), C.cbb)
end

--- Book cover: the real cover thumbnail if the Cover browser has one, else a plain cover.
function HomeScreen:paintCover(bb, book, x, y, w, h)
    local img = self:getCoverImage(book, w, h)
    if img then
        bb:paintRect(x, y, w, h, C.cee)
        local isz = img:getSize()
        img:paintTo(bb, x + math.floor((w - isz.w) / 2), y + math.floor((h - isz.h) / 2))
        bb:paintBorder(x, y, w, h, self:lw(2), C.black)
    else
        Library.fillMeta(book)
        self:paintPlainCover(bb, x, y, w, h, book.title, book.authors)
    end
end

--- Plain cover, as in the mockup: grey card, inner frame, book icon, title, rule, author.
function HomeScreen:paintPlainCover(bb, x, y, w, h, title, author)
    bb:paintRect(x, y, w, h, C.cee)
    bb:paintBorder(x, y, w, h, self:lw(2), C.black)
    local inset = math.max(4, math.floor(w * 0.06 + 0.5))
    bb:paintBorder(x + inset, y + inset, w - 2 * inset, h - 2 * inset, w >= 100 and 2 or 1, C.c55)
    local pad = math.floor(w * 0.12 + 0.5)
    local gap = math.max(2, math.floor(w * 0.05 + 0.5))
    local icon_sz = math.floor(w * 0.16 + 0.5)
    local inner_w = w - 2 * pad
    local title_px = math.max(9, math.floor(w * 0.13 + 0.5))
    local author_px = math.max(7, math.floor(w * 0.075 + 0.5))
    -- these are already real pixels: bypass self.S
    local title_face = Font:getFace(SERIF_BOLD, title_px * self.font_unscale)
    local author_face = Font:getFace(SANS, author_px * self.font_unscale)
    local max_title_h = h - 2 * pad - icon_sz - 3 * gap - author_px * 2
    local tb = TextBoxWidget:new{
        text = title or "",
        face = title_face,
        width = inner_w,
        alignment = "center",
        line_height = 0.2,
        fgcolor = C.ink,
    }
    local tb_h = tb:getSize().h
    if tb_h > max_title_h and max_title_h > 0 then
        tb:free()
        tb = TextBoxWidget:new{
            text = title or "",
            face = title_face,
            width = inner_w,
            alignment = "center",
            line_height = 0.2,
            fgcolor = C.ink,
            height = max_title_h,
            height_adjust = true,
            height_overflow_show_ellipsis = true,
        }
        tb_h = tb:getSize().h
    end
    local author_text = author and author ~= "" and author:upper() or nil
    local author_h = author_text and math.floor(author_px * 1.4) or 0
    local total = icon_sz + gap + tb_h + gap + 2 + (author_text and (gap + author_h) or 0)
    local cy = y + math.floor((h - total) / 2)
    local cx = x + math.floor(w / 2)
    local icon = IconWidget:new{ file = ICON_DIR .. "book.svg", width = icon_sz, height = icon_sz, alpha = true }
    icon:paintTo(bb, cx - math.floor(icon_sz / 2), cy)
    icon:free()
    cy = cy + icon_sz + gap
    tb:paintTo(bb, x + pad, cy)
    tb:free()
    cy = cy + tb_h + gap
    local rule_w = math.floor(w * 0.34)
    bb:paintRect(cx - math.floor(rule_w / 2), cy, rule_w, 2, C.c55)
    cy = cy + 2 + gap
    if author_text then
        local tw = TextWidget:new{ text = author_text, face = author_face, fgcolor = C.c22, max_width = inner_w, padding = 0 }
        local sz = tw:getSize()
        tw:paintTo(bb, cx - math.floor(sz.w / 2), cy)
        tw:free()
    end
end

function HomeScreen:paintCard(bb)
    local L = self.L
    local b = self.continue_book
    Library.fillMeta(b)
    Library.fillProgress(b)
    local x, y, w, h = L.pad, L.card_y, self.W - 2 * L.pad, L.card_h
    bb:paintRect(x, y, w, h, C.cee)
    bb:paintBorder(x, y, w, h, self:lw(2), C.c99)
    local padx = self:px(16)
    local gap = self:px(16)
    local cw, ch = self:px(88), self:px(128)
    local cover_x = x + padx
    self:paintCover(bb, b, cover_x, y + math.floor((h - ch) / 2), cw, ch)
    -- Resume: a solid black rectangle, big enough for a thumb
    local pill_face = self:face(SANS_BOLD, 20)
    local ptw = self:measure(_("Resume"), pill_face)
    local pw, ph = ptw + 2 * self:px(22), self:px(64)
    local pill_x = x + w - padx - pw
    local pill_y = y + math.floor((h - ph) / 2)
    bb:paintRect(pill_x, pill_y, pw, ph, C.black)
    self:text(bb, _("Resume"), { face = pill_face, color = C.white, x = pill_x, y = pill_y, box_w = pw, box_h = ph, align = "center" })
    -- text column
    local col_x = cover_x + cw + gap
    local col_w = pill_x - gap - col_x
    local f_label, f_title, f_meta, f_page = self:face(SANS_BOLD, 15), self:face(SERIF_BOLD, 26), self:face(SANS, 16), self:face(SANS_BOLD, 15)
    local _w1, h1 = self:measure("Hg", f_label)
    local _w2, h2 = self:measure("Hg", f_title)
    local _w3, h3 = self:measure("Hg", f_meta)
    local _w4, h4 = self:measure("Hg", f_page)
    local vgap = self:px(2)
    local total = h1 + vgap + h2 + vgap + h3 + self:px(6) + h4
    local cy = y + math.floor((h - total) / 2)
    self:text(bb, _("Continue reading"), { face = f_label, color = C.c33, x = col_x, y = cy, max_width = col_w })
    cy = cy + h1 + vgap
    self:text(bb, b.title, { face = f_title, color = C.black, x = col_x, y = cy, max_width = col_w })
    cy = cy + h2 + vgap
    local meta = b.authors ~= "" and b.authors or b.filename
    if b.last_read then
        meta = meta .. " · " .. self:relativeDate(b.last_read)
    end
    self:text(bb, meta, { face = f_meta, color = C.c22, x = col_x, y = cy, max_width = col_w })
    cy = cy + h3 + self:px(6)
    local page_text
    if b.pages and b.pages > 0 then
        page_text = string.format(_("Page %d of %d"), math.max(1, math.floor(b.percent * b.pages + 0.5)), b.pages)
    else
        page_text = string.format(_("%d%% read"), math.floor((b.percent or 0) * 100 + 0.5))
    end
    local ptw2 = self:measure(page_text, f_page)
    local bar_w = col_w - ptw2 - self:px(10)
    if bar_w < self:px(40) then
        -- narrow screen: text only
        self:text(bb, page_text, { face = f_page, color = C.c22, x = col_x, y = cy, max_width = col_w })
    else
        self:text(bb, page_text, { face = f_page, color = C.c22, x = col_x + col_w - ptw2, y = cy })
        local line = self:lw(2)
        local bar_h = self:px(8) + 2 * line
        local bar_y = cy + math.floor((h4 - bar_h) / 2)
        bb:paintRect(col_x, bar_y, bar_w, bar_h, C.white)
        bb:paintBorder(col_x, bar_y, bar_w, bar_h, line, C.black)
        local fill = math.floor((bar_w - 2 * line) * math.min(1, b.percent or 0) + 0.5)
        if fill > 0 then
            bb:paintRect(col_x + line, bar_y + line, fill, bar_h - 2 * line, C.black)
        end
    end
    self:addHit(x, y, w, h, function() self:openBook(b) end, function() self:showBookMenu(b) end)
end

function HomeScreen:relativeDate(t)
    local today = os.date("*t")
    today.hour, today.min, today.sec = 0, 0, 0
    local midnight = os.time(today)
    if t >= midnight then return _("Last read today") end
    if t >= midnight - 86400 then return _("Last read yesterday") end
    return string.format(_("Last read %s"), os.date("%d %b", t))
end

function HomeScreen:pageItems()
    local first = self:pageStart(self.page)
    local last = math.min(#self.items, first + self.per_page - 1)
    local list = {}
    for i = first, last do table.insert(list, self.items[i]) end
    return list
end

function HomeScreen:paintGrid(bb)
    local L = self.L
    local f_label = self:face(SANS_BOLD, 15)
    for i, item in ipairs(self:pageItems()) do
        local col = (i - 1) % L.cols
        local row = math.floor((i - 1) / L.cols)
        local cell_x = L.pad + col * (L.cell_w + L.col_gap)
        local cx = cell_x + math.floor((L.cell_w - L.cover_w) / 2)
        local cy = L.grid_y + row * (L.cover_h + L.below_h + L.row_gap)
        local by = cy + L.cover_h + self:px(6)
        local bh = self:px(22)
        if item.is_collection then
            self:paintPlainCover(bb, cx, cy, L.cover_w, L.cover_h, item.name, nil)
            local label = item.count == 1 and _("1 book") or string.format(_("%d books"), item.count)
            self:text(bb, label, { face = f_label, color = C.c22, x = cx, y = by, box_w = L.cover_w, box_h = bh, align = "center" })
            self:addHit(cx, cy, L.cover_w, L.cover_h + L.below_h, function() self:openCollection(item.coll) end)
        else
            self:paintCover(bb, item, cx, cy, L.cover_w, L.cover_h)
            local label, pct = Library.progressLabel(item)
            local lw = self:measure(label, f_label)
            self:text(bb, label, { face = f_label, color = C.black, x = cx + L.cover_w - lw, y = by, box_h = bh })
            local bar_w = L.cover_w - lw - self:px(8)
            local bar_h = self:px(7)
            local bar_y = by + math.floor((bh - bar_h) / 2)
            bb:paintRect(cx, bar_y, bar_w, bar_h, C.cbb)
            local fill = math.floor(bar_w * pct / 100 + 0.5)
            if fill > 0 then bb:paintRect(cx, bar_y, fill, bar_h, C.ink) end
            self:addHit(cx, cy, L.cover_w, L.cover_h + L.below_h,
                function() self:openBook(item) end, function() self:showBookMenu(item) end)
        end
    end
end

function HomeScreen:paintList(bb)
    local L = self.L
    local f_title, f_author, f_small, f_badge, f_label =
        self:face(SERIF_BOLD, 22), self:face(SANS, 17), self:face(SANS, 15), self:face(SANS_BOLD, 14), self:face(SANS_BOLD, 16)
    local _w, th = self:measure("Hg", f_title)
    local _w2, ah = self:measure("Hg", f_author)
    local _w3, sh = self:measure("Hg", f_small)
    local _w4, lh = self:measure("Hg", f_label)
    local cw, ch = self:px(66), self:px(96)
    local gap = self:px(16)
    local kebab = self:px(52)
    local right_w = self:px(96)
    local line = self:lw(2)
    for i, item in ipairs(self:pageItems()) do
        local y = L.list_y + (i - 1) * L.row_h
        local x = L.pad
        local kx = self.W - L.pad - kebab + self:px(10)
        local rx = kx - gap - right_w
        local col_x = x + cw + gap
        local col_w = rx - gap - col_x
        local badge_pad = self:px(6)
        local badge_h = sh + 2 * line
        local total = th + self:px(2) + ah + self:px(6) + badge_h
        local ty = y + math.floor((L.row_h - total) / 2)
        if item.is_collection then
            self:paintPlainCover(bb, x, y + math.floor((L.row_h - ch) / 2), cw, ch, item.name, nil)
            self:text(bb, item.name, { face = f_title, color = C.black, x = col_x, y = ty, max_width = self.W - L.pad - col_x })
            local label = item.count == 1 and _("1 book") or string.format(_("%d books"), item.count)
            self:text(bb, label, { face = f_author, color = C.c22, x = col_x, y = ty + th + self:px(2), max_width = col_w })
            self:addHit(0, y, self.W, L.row_h, function() self:openCollection(item.coll) end)
        else
            Library.fillMeta(item)
            self:paintCover(bb, item, x, y + math.floor((L.row_h - ch) / 2), cw, ch)
            self:text(bb, item.title, { face = f_title, color = C.black, x = col_x, y = ty, max_width = col_w })
            local cy = ty + th + self:px(2)
            local by_text = item.authors ~= "" and item.authors or item.ext:upper()
            self:text(bb, by_text, { face = f_author, color = C.c22, x = col_x, y = cy, max_width = col_w })
            cy = cy + ah + self:px(6)
            local badge = CATEGORY_LABEL[item.category] or _("BOOK")
            local bw = self:measure(badge, f_badge) + 2 * badge_pad + 2 * line
            bb:paintBorder(col_x, cy, bw, badge_h, line, C.c33)
            self:text(bb, badge, { face = f_badge, color = C.black, x = col_x, y = cy, box_w = bw, box_h = badge_h, align = "center" })
            self:text(bb, Library.metaLine(item, _), {
                face = f_small, color = C.c22, x = col_x + bw + self:px(10), y = cy, box_h = badge_h,
                max_width = col_w - bw - self:px(10),
            })
            -- progress column
            local label, pct = Library.progressLabel(item)
            local bar_h = self:px(7)
            local rtotal = lh + self:px(6) + bar_h
            local ry = y + math.floor((L.row_h - rtotal) / 2)
            self:text(bb, label, { face = f_label, color = C.black, x = rx, y = ry, box_w = right_w, align = "right" })
            local bar_y = ry + lh + self:px(6)
            bb:paintRect(rx, bar_y, right_w, bar_h, C.cbb)
            local fill = math.floor(right_w * pct / 100 + 0.5)
            if fill > 0 then bb:paintRect(rx, bar_y, fill, bar_h, C.black) end
            -- more options
            local mi = self:icon("more", 30)
            local msz = self:px(30)
            mi:paintTo(bb, kx + math.floor((kebab - msz) / 2), y + math.floor((L.row_h - msz) / 2))
            self:addHit(0, y, kx, L.row_h, function() self:openBook(item) end, function() self:showBookMenu(item) end)
            self:addHit(kx, y, self.W - kx, L.row_h, function() self:showBookMenu(item) end)
        end
        bb:paintRect(L.pad, y + L.row_h - line, self.W - 2 * L.pad, line, C.cbb)
    end
end

function HomeScreen:paintEmpty(bb)
    local L = self.L
    local msg
    if self.showing_collections then
        msg = _("No collections yet.\nLong-press a book in the file browser to add it to a collection.")
    elseif self.collection then
        msg = _("This collection is empty.")
    else
        msg = string.format(_("No books found in\n%s"), self.root or "?")
    end
    local tb = TextBoxWidget:new{
        text = msg,
        face = self:face(SANS, 19),
        width = self.W - 4 * L.pad,
        alignment = "center",
        fgcolor = C.c44,
    }
    local sz = tb:getSize()
    tb:paintTo(bb, 2 * L.pad, L.content_y + math.floor((L.pager_y - L.content_y - sz.h) / 2))
    tb:free()
end

--- Greyscale artwork along the bottom of page 1 (our own, not the stock Kindle tree).
function HomeScreen:paintArt(bb)
    local w = self.W
    local h = math.floor(w * 300 / 758 + 0.5)
    if not self.art then
        self.art = ImageWidget:new{
            file = PLUGIN_DIR .. "/art.svg",
            width = w,
            height = h,
            alpha = true,
            file_do_cache = false,
        }
    end
    self.art:paintTo(bb, 0, self.H - h)
end

--- "Discover new titles online / > Tap Here" under the covers on page 1; opens the OPDS catalog.
function HomeScreen:paintDiscover(bb, y)
    local L = self.L
    local f_big, f_tap = self:face(SANS, 28), self:face(SANS, 24)
    local text_w = math.floor(self.W * 0.55)
    local tb = TextBoxWidget:new{
        text = _("Discover new titles online"),
        face = f_big,
        width = text_w,
        fgcolor = C.black,
        line_height = 0.15,
    }
    local tb_h = tb:getSize().h
    tb:paintTo(bb, L.pad, y)
    tb:free()
    local ty = y + tb_h + self:px(10)
    local _tw, th = self:measure(_("Tap Here"), f_tap)
    local isz = self:px(24)
    local icon = self:icon("next", 24)
    icon:paintTo(bb, L.pad - self:px(4), ty + math.floor((th - isz) / 2))
    local w = self:text(bb, _("Tap Here"), { face = f_tap, color = C.black, x = L.pad + isz + self:px(2), y = ty })
    self:addHit(0, y - self:px(6), L.pad + isz + w + text_w / 2, ty + th + self:px(12) - y + self:px(6),
        function() self:onStoreButton() end)
end

--- Page number under the last row, right-aligned like the stock Kindle ("1/3").
--- Swipe left/right (or the page keys) to change page; tapping the number goes to the next page.
function HomeScreen:paintPageNumber(bb)
    local L = self.L
    local y
    local count = #self:pageItems()
    if #self.items == 0 then
        y = L.bottom - L.pagenum_h
    elseif self.view == "list" then
        y = L.list_y + count * L.row_h + self:px(4)
    else
        local rows_used = math.max(1, math.ceil(count / L.cols))
        y = L.grid_y + rows_used * (L.cover_h + L.below_h) + (rows_used - 1) * L.row_gap + self:px(4)
    end
    local h = L.pagenum_h
    local face = self:face(SANS, 22)
    local label = string.format("%d/%d", self.page, self.pages)
    local tw = self:measure(label, face)
    self:text(bb, label, { face = face, color = C.black, x = self.W - L.pad - tw, y = y, box_h = h })
    self:addHit(self.W - L.pad - tw - self:px(40), y, tw + L.pad + self:px(40), h, function()
        if self.page < self.pages then self:nextPage() elseif self.pages > 1 then
            self.page = 1
            self:updateLayout()
            self:freeCovers()
            self:refresh("flashui")
        end
    end)
    if L.showcase then
        self:paintDiscover(bb, y + h + self:px(6))
    end
    -- inside a collection: "‹ Name" on the same line takes you back to the list of collections
    if self.collection then
        local f = self:face(SANS_BOLD, 22)
        self:text(bb, "‹ " .. self.collection.name, { face = f, color = C.black, x = L.pad, y = y, box_h = h,
            max_width = self.W - 2 * L.pad - tw - self:px(60) })
        self:addHit(0, y, math.floor(self.W / 2), h, function()
            self.collection = nil
            self.page = 1
            self:applyFilter()
            self:refresh("ui")
        end)
    end
end

-- ----------------------------------------------------------------- covers

function HomeScreen:coverSpecs()
    return { max_cover_w = self:px(215), max_cover_h = self:px(325) }
end

function HomeScreen:getCoverImage(book, w, h)
    local key = book.path .. "|" .. w .. "x" .. h
    local cached = self.covers[key]
    if cached ~= nil then return cached or nil end
    local bim = Library.getBookInfoManager()
    if not bim then
        self.covers[key] = false
        return nil
    end
    local ok, info = pcall(bim.getBookInfo, bim, book.path, true)
    if not ok then
        logger.warn("KindleHome: getBookInfo failed", info)
        self.covers[key] = false
        return nil
    end
    if info and info.cover_fetched then
        if info.has_cover and info.cover_bb and not info.ignore_cover then
            if bim.isCachedCoverInvalid and bim.isCachedCoverInvalid(info, self:coverSpecs())
                    and not self.cover_tried[book.path] then
                self.need_covers[book.path] = true -- a bigger thumbnail is needed, keep this one for now
            end
            local img = ImageWidget:new{
                image = info.cover_bb,
                image_disposable = true,
                width = w,
                height = h,
                scale_factor = 0,
            }
            img:_render()
            self.covers[key] = img
            return img
        end
        if info.cover_bb then info.cover_bb:free() end
        self.covers[key] = false -- book has no cover
        return nil
    end
    if info and info.cover_bb then info.cover_bb:free() end
    if not self.cover_tried[book.path] then
        self.need_covers[book.path] = true
    end
    return nil -- plain cover for now, not cached so it is retried after extraction
end

function HomeScreen:extractCovers()
    if self.closed then return end
    local bim = Library.getBookInfoManager()
    if not bim or not self.need_covers then return end
    local files = {}
    for path in pairs(self.need_covers) do
        self.cover_tried[path] = true
        table.insert(files, { filepath = path, cover_specs = self:coverSpecs() })
    end
    self.need_covers = {}
    if #files == 0 then return end
    local ok, launched = pcall(bim.extractInBackground, bim, files)
    if not ok or launched == false then
        logger.warn("KindleHome: could not start cover extraction", launched)
        return
    end
    self.extracting = files
    if not self.check_extraction then
        self.check_extraction = function() self:checkExtraction() end
    end
    UIManager:unschedule(self.check_extraction)
    UIManager:scheduleIn(1, self.check_extraction)
end

function HomeScreen:checkExtraction()
    if self.closed or not self.extracting then return end
    local bim = Library.getBookInfoManager()
    if bim and bim:isExtractingInBackground() then
        UIManager:scheduleIn(1, self.check_extraction)
        return
    end
    for _, f in ipairs(self.extracting) do
        local b = self.books_by_path[f.filepath]
        if b then b.meta_done = nil end -- title/author may be known now
        for key, img in pairs(self.covers) do
            if key:sub(1, #f.filepath + 1) == f.filepath .. "|" then
                if img then img:free() end
                self.covers[key] = nil
            end
        end
    end
    self.extracting = nil
    self:refresh("ui")
end

function HomeScreen:freeCovers()
    for _, img in pairs(self.covers or {}) do
        if img then img:free() end
    end
    self.covers = {}
end

-- ---------------------------------------------------------------- actions

function HomeScreen:refresh(mode)
    UIManager:setDirty(self, mode or "ui")
end

function HomeScreen:saveState()
    G_reader_settings:saveSetting("kindlehome_view", self.view)
    G_reader_settings:saveSetting("kindlehome_sort", self.sort_by)
    G_reader_settings:saveSetting("kindlehome_tab", self.tab)
end

function HomeScreen:setTab(id)
    if self.tab == id and not self.collection then return end
    self.tab = id
    self.collection = nil
    self.page = 1
    self:saveState()
    self:freeCovers()
    self:applyFilter()
    self:refresh("ui")
end

function HomeScreen:setSort(id)
    if self.sort_by == id then return end
    self.sort_by = id
    self.page = 1
    self:saveState()
    self:freeCovers()
    self:applyFilter()
    self:refresh("ui")
end

function HomeScreen:setView(view)
    if self.view == view then return end
    -- keep the first visible item visible
    local first = self:pageStart(self.page)
    self.view = view
    self:saveState()
    self:freeCovers()
    self:applyFilter()
    self.page = math.max(1, math.min(self.pages, self:pageOf(first)))
    self:updateLayout()
    self:refresh("flashui")
end

function HomeScreen:nextPage()
    if self.page < self.pages then
        self.page = self.page + 1
        self:updateLayout()
        self:freeCovers()
        self:refresh("flashui")
    end
end

function HomeScreen:prevPage()
    if self.page > 1 then
        self.page = self.page - 1
        self:updateLayout()
        self:freeCovers()
        self:refresh("flashui")
    end
end

function HomeScreen:openCollection(coll)
    self.collection = coll
    self.page = 1
    self:freeCovers()
    self:applyFilter()
    self:refresh("ui")
end

function HomeScreen:openBook(book)
    if not book or lfs.attributes(book.path, "mode") ~= "file" then
        UIManager:show(InfoMessage:new{ text = _("This file is no longer available.") })
        return
    end
    -- The FileManager closes when the reader opens; the plugin then closes us.
    if self.ui and self.ui.openFile then
        self.ui:openFile(book.path)
    else
        require("apps/reader/readerui"):showReader(book.path)
    end
end

function HomeScreen:showBookMenu(book)
    Library.fillMeta(book)
    local dialog
    local function close() UIManager:close(dialog) end
    local function close_refresh()
        UIManager:close(dialog)
        book.progress_done = nil
        if self.continue_book then self.continue_book.progress_done = nil end
        self.continue_book = Library.getContinueReading(self.books)
        self:applyFilter()
        self:refresh("ui")
    end
    local buttons = {
        { { text = _("Open"), callback = function() close() self:openBook(book) end } },
    }
    local futil = require("apps/filemanager/filemanagerutil")
    if futil.genStatusButtonsRow then
        local ok, row = pcall(futil.genStatusButtonsRow, book.path, close_refresh)
        if ok and row then table.insert(buttons, row) end
    end
    table.insert(buttons, {
        {
            text = _("Book information"),
            callback = function()
                close()
                if self.ui and self.ui.bookinfo then self.ui.bookinfo:show(book.path) end
            end,
        },
        {
            text = _("Show in file browser"),
            callback = function()
                close()
                local dir = book.path:match("^(.*)/[^/]+$")
                self:closeHome()
                if self.ui and self.ui.file_chooser and dir then
                    self.ui.file_chooser:changeToPath(dir, book.path)
                end
            end,
        },
    })
    dialog = ButtonDialog:new{
        title = book.title,
        title_align = "center",
        buttons = buttons,
    }
    UIManager:show(dialog)
end

function HomeScreen:onHomeButton()
    self.tab = "all"
    self.collection = nil
    self.page = 1
    self:saveState()
    self:reload()
    self:refresh("full")
end

function HomeScreen:onBackButton()
    -- Kindle's Back from Home returns to the book you were reading
    local ok, ReadHistory = pcall(require, "readhistory")
    local last = ok and ReadHistory and ReadHistory.hist and ReadHistory.hist[1]
    if last and last.file and lfs.attributes(last.file, "mode") == "file" then
        self:openBook(self:entryForFile(last.file))
    else
        UIManager:show(InfoMessage:new{ text = _("No book to go back to yet."), timeout = 2 })
    end
end

function HomeScreen:onLightButton()
    if Device:hasFrontlight() then
        if Device.showLightDialog then
            Device:showLightDialog()
        else
            self.ui:handleEvent(Event:new("ShowFlDialog"))
        end
    else
        UIManager:show(InfoMessage:new{ text = _("This device has no frontlight."), timeout = 2 })
    end
end

function HomeScreen:onStoreButton()
    -- There is no Kindle Store in KOReader: open the OPDS catalog (free book stores)
    if self.ui and self.ui.opds then
        self.ui:handleEvent(Event:new("ShowOPDSCatalog"))
    else
        UIManager:show(InfoMessage:new{
            text = _("KOReader has no Kindle Store. Enable the OPDS catalog plugin to browse free online book catalogs here."),
        })
    end
end

function HomeScreen:onSearchButton()
    self.ui:handleEvent(Event:new("ShowFileSearch"))
end

function HomeScreen:onMenuButton()
    local dialog
    local function item(text, cb)
        return { { text = text, callback = function() UIManager:close(dialog) cb() end } }
    end
    dialog = ButtonDialog:new{
        buttons = {
            item(_("File browser"), function() self:closeHome() end),
            item(_("KOReader menu"), function() self.ui:handleEvent(Event:new("ShowMenu")) end),
            item(_("Reading history"), function() self.ui:handleEvent(Event:new("ShowHist")) end),
            item(_("Refresh library"), function() self:reload() self:refresh("full") end),
            item(_("Rename this Kindle"), function() self:renameDevice() end),
        },
    }
    UIManager:show(dialog)
end

function HomeScreen:renameDevice()
    local dialog
    dialog = InputDialog:new{
        title = _("Name shown on the home screen"),
        input = G_reader_settings:readSetting("kindlehome_device_name") or _("My Kindle"),
        buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            {
                text = _("Save"),
                is_enter_default = true,
                callback = function()
                    local name = dialog:getInputText()
                    UIManager:close(dialog)
                    if name and name ~= "" then
                        G_reader_settings:saveSetting("kindlehome_device_name", name)
                        self:refresh("ui")
                    end
                end,
            },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function HomeScreen:closeHome()
    if self.plugin then self.plugin.home = nil end
    UIManager:close(self, "flashui")
end

-- ----------------------------------------------------------------- events

function HomeScreen:findHit(ges)
    local px, py = ges.pos.x, ges.pos.y
    for i = #self.hits, 1, -1 do
        local h = self.hits[i]
        if px >= h.x and px < h.x + h.w and py >= h.y and py < h.y + h.h then
            return h
        end
    end
end

function HomeScreen:onTap(_, ges)
    local h = self:findHit(ges)
    if h and h.tap then h.tap() end
    return true
end

function HomeScreen:onHold(_, ges)
    local h = self:findHit(ges)
    if h and h.hold then h.hold() end
    return true
end

function HomeScreen:onSwipe(_, ges)
    local dir = ges.direction
    if dir == "west" then
        self:nextPage()
    elseif dir == "east" then
        self:prevPage()
    end
    return true
end

function HomeScreen:onNextPageKey() self:nextPage() return true end
function HomeScreen:onPrevPageKey() self:prevPage() return true end

function HomeScreen:scheduleClock()
    if not self.clock_tick then
        self.clock_tick = function()
            if self.closed then return end
            UIManager:setDirty(self, "ui", Geom:new{ x = 0, y = 0, w = self.W, h = self.L.status_h })
            self:scheduleClock()
        end
    end
    UIManager:unschedule(self.clock_tick)
    UIManager:scheduleIn(61 - tonumber(os.date("%S")), self.clock_tick)
end

function HomeScreen:refreshStatus()
    if self.closed then return end
    UIManager:setDirty(self, "ui", Geom:new{ x = 0, y = 0, w = self.W, h = self.L.status_h })
end
HomeScreen.onNetworkConnected = HomeScreen.refreshStatus
HomeScreen.onNetworkDisconnected = HomeScreen.refreshStatus
HomeScreen.onCharging = HomeScreen.refreshStatus
HomeScreen.onNotCharging = HomeScreen.refreshStatus

function HomeScreen:onResume()
    if self.closed then return end
    self:scheduleClock()
    self:refresh("full")
end

function HomeScreen:onShowingReader()
    self:closeHome()
end

function HomeScreen:onCloseWidget()
    self.closed = true
    if self.clock_tick then UIManager:unschedule(self.clock_tick) end
    if self.check_extraction then UIManager:unschedule(self.check_extraction) end
    self:freeCovers()
    if self.art then self.art:free() self.art = nil end
    for _, icon in pairs(self.icons) do icon:free() end
    self.icons = {}
    if self.plugin and self.plugin.home == self then self.plugin.home = nil end
end

return HomeScreen
