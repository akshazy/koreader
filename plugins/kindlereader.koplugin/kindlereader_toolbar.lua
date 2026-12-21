--[[--
Reader top toolbar, drawn to match the greyscale mockup.

Opens when you swipe down from the top of the page (or tap the top of the page).
Top to bottom:
  status bar  : device name, clock, Wi-Fi, battery (black, like the home screen)
  icon bar    : Home, Back, Light, Store, Search, Menu
  reading bar : Aa, Go To, Night, Share, Bookmark
  title strip : book title · author, current chapter
and, under it, a panel for Aa, Go To or Menu when one of those is tapped.

Tap the page below, or swipe up, to close it.
]]

local Device = require("device")
local Draw = require("kindlereader_draw")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local C = Draw.C

local Toolbar = InputContainer:extend{
    name = "kindlereader_toolbar",
    ui = nil, -- ReaderUI
    plugin = nil,
    panel = nil, -- nil | "aa" | "goto" | "menu"
}

function Toolbar:init()
    Draw.setup(self)
    self.dimen = Geom:new{ x = 0, y = 0, w = self.W, h = self.H }
    local px = function(v) return self:px(v) end
    self.L = {
        status_h = px(44),
        icons_h = px(78),
        reading_h = px(78),
        title_h = px(48),
        row_h = px(78),
    }
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = self.dimen } },
        Hold = { GestureRange:new{ ges = "hold", range = self.dimen } },
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
        Pan = { GestureRange:new{ ges = "pan", range = self.dimen } },
    }
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } } }
    end
    self:scheduleClock()
end

-- ------------------------------------------------------------------ state

function Toolbar:isBookmarked()
    local bm = self.ui.bookmark
    local ok, res = pcall(function() return bm and bm:isPageBookmarked() end)
    return ok and res
end

function Toolbar:isNight()
    return G_reader_settings:isTrue("night_mode")
end

function Toolbar:bookTitleAuthor()
    if not self._title then
        self._title, self._author = self:readTitleAuthor()
    end
    return self._title, self._author
end

function Toolbar:readTitleAuthor()
    local props = self.ui.doc_props or {}
    local title = props.display_title or props.title
    if not title or title == "" then
        local util = require("util")
        title = select(2, util.splitFilePathName(self.ui.document.file or "")) or ""
        title = title:gsub("%.[^.]+$", "")
    end
    local authors = props.authors
    if authors and authors ~= "" then
        authors = authors:gsub("\n.*", "") -- first author only
    else
        authors = nil
    end
    return title, authors
end

--- Chapter of the page the toolbar was opened on (read once: TOC lookups are slow on big books)
function Toolbar:currentChapter()
    if not self._chapter then
        local ok, title = pcall(function()
            return self.ui.toc and self.ui.toc:getTocTitleOfCurrentPage()
        end)
        self._chapter = ok and title or ""
    end
    return self._chapter
end

-- --------------------------------------------------------------- painting

function Toolbar:paintTo(bb, x, y)
    self.hits = {}
    local L = self.L
    local yy = 0
    self:paintStatusBar(bb, yy, L.status_h)
    yy = yy + L.status_h
    yy = self:paintIconBar(bb, yy)
    yy = self:paintReadingBar(bb, yy)
    yy = self:paintTitleStrip(bb, yy)
    if self.panel then
        yy = self:paintPanel(bb, yy)
    end
    self.bottom = yy
end

function Toolbar:paintIconBar(bb, y0)
    local h = self.L.icons_h
    bb:paintRect(0, y0, self.W, h, C.white)
    local buttons = {
        { icon = "home", cb = function() self:onHomeButton() end },
        { icon = "back", cb = function() self:onBackButton() end },
        { icon = "light", cb = function() self:onLightButton() end },
        { icon = "store", cb = function() self:onStoreButton() end },
        { icon = "search", cb = function() self:onSearchButton() end },
        { icon = "menu", cb = function() self:togglePanel("menu") end, on = self.panel == "menu" },
    }
    local line = self:lw(3)
    self:paintButtonRow(bb, buttons, y0, h - line, 42)
    bb:paintRect(0, y0 + h - line, self.W, line, C.black)
    return y0 + h
end

function Toolbar:paintReadingBar(bb, y0)
    local h = self.L.reading_h
    bb:paintRect(0, y0, self.W, h, C.white)
    local marked = self:isBookmarked()
    local buttons = {
        { text = "Aa", cb = function() self:togglePanel("aa") end, on = self.panel == "aa" },
        { icon = "goto", cb = function() self:togglePanel("goto") end, on = self.panel == "goto" },
        { icon = self:isNight() and "night_on" or "night", cb = function() self:onNightButton() end },
        { icon = "share", cb = function() self:onShareButton() end },
        { icon = marked and "bookmark_on" or "bookmark", cb = function() self:onBookmarkButton() end },
    }
    local line = self:lw(3)
    self:paintButtonRow(bb, buttons, y0, h - line, 40, true)
    bb:paintRect(0, y0 + h - line, self.W, line, C.black)
    return y0 + h
end

--- Equal-width icon buttons; the open panel's button is drawn inverted (black)
function Toolbar:paintButtonRow(bb, buttons, y0, h, icon_size, separators)
    local bw = self.W / #buttons
    for i, b in ipairs(buttons) do
        local bx = math.floor((i - 1) * bw)
        local w = math.floor(i * bw) - bx
        if b.on and b.text then
            bb:paintRect(bx, y0, w, h, C.black)
        end
        if b.text then
            self:text(bb, b.text, { face = self:face(Draw.SERIF_BOLD, 34), color = b.on and C.white or C.black,
                x = bx, y = y0, box_w = w, box_h = h, align = "center" })
        else
            self:iconIn(bb, b.icon, icon_size, bx, y0, w, h)
            if b.on then
                -- icons are black: invert the button so it reads as selected
                bb:invertRect(bx, y0, w, h)
            end
        end
        if separators and i > 1 and not b.on and not buttons[i - 1].on then
            local sh = self:px(40)
            bb:paintRect(bx, y0 + math.floor((h - sh) / 2), self:lw(2), sh, C.cbb)
        end
        self:addHit(bx, y0, w, h, b.cb)
    end
end

function Toolbar:paintTitleStrip(bb, y0)
    local h = self.L.title_h
    bb:paintRect(0, y0, self.W, h, C.cee)
    local pad = self:px(22)
    local title, author = self:bookTitleAuthor()
    local chapter = self:currentChapter()
    local chapter_w = 0
    local chapter_face = self:face(Draw.SANS, 17)
    if chapter ~= "" then
        local max_ch = math.floor(self.W * 0.42)
        chapter_w = math.min(max_ch, (self:measure(chapter, chapter_face)))
        self:text(bb, chapter, { face = chapter_face, color = C.c33, x = self.W - pad - chapter_w, y = y0,
            box_h = h, max_width = max_ch })
    end
    local avail = self.W - 2 * pad - (chapter_w > 0 and chapter_w + self:px(20) or 0)
    local tw = self:text(bb, title, { face = self:face(Draw.SERIF_BOLD, 18), color = C.ink, x = pad, y = y0,
        box_h = h, max_width = avail })
    if author and tw < avail - self:px(40) then
        self:text(bb, " · " .. author, { face = self:face(Draw.SANS, 17), color = C.c33, x = pad + tw, y = y0,
            box_h = h, max_width = avail - tw })
    end
    local line = self:lw(2)
    bb:paintRect(0, y0 + h - line, self.W, line, C.black)
    self:addHit(0, y0, self.W, h, function() end) -- a tap on the strip does nothing (keeps the toolbar open)
    return y0 + h
end

-- ------------------------------------------------------------------ panels

--- A panel is a list of rows. Each row: label (optional), value (optional),
--- buttons = { { text, cb, keep_open, filled, disabled } }
function Toolbar:panelRows()
    local rows = {}
    if self.panel == "aa" then
        if self.ui.rolling and self.ui.font then
            local cfg = self.ui.document.configurable or {}
            table.insert(rows, {
                label = _("Text size"), value = tostring(cfg.font_size or ""),
                buttons = {
                    { text = "A", size = 18, keep_open = true, cb = function() self.ui.font:onChangeSize(-1) end },
                    { text = "A", size = 30, keep_open = true, cb = function() self.ui.font:onChangeSize(1) end },
                },
            })
            table.insert(rows, {
                label = _("Line spacing"), value = cfg.line_spacing and (cfg.line_spacing .. "%") or "",
                buttons = {
                    { text = "–", keep_open = true, cb = function()
                        self.ui.font:onSetLineSpace((cfg.line_spacing or 100) - 5) end },
                    { text = "+", keep_open = true, cb = function()
                        self.ui.font:onSetLineSpace((cfg.line_spacing or 100) + 5) end },
                },
            })
            table.insert(rows, {
                label = _("Font"), value = self.ui.font.font_face or "",
                buttons = { { text = _("Change"), cb = function() self:showFontList() end } },
            })
        else
            table.insert(rows, {
                label = _("Zoom"),
                buttons = {
                    { text = _("Fit page"), keep_open = true, cb = function()
                        self.ui:handleEvent(Event:new("SetZoomMode", "page")) end },
                    { text = _("Fit width"), keep_open = true, cb = function()
                        self.ui:handleEvent(Event:new("SetZoomMode", "pagewidth")) end },
                },
            })
        end
        table.insert(rows, {
            buttons = { { text = _("All reading settings"), filled = true, cb = function()
                self.plugin:showConfigMenu() end } },
        })
    elseif self.panel == "goto" then
        table.insert(rows, { buttons = {
            { text = _("Contents"), cb = function() self.ui:handleEvent(Event:new("ShowToc")) end },
            { text = _("Bookmarks"), cb = function() self.ui:handleEvent(Event:new("ShowBookmark")) end },
        } })
        table.insert(rows, { buttons = {
            { text = _("Beginning"), cb = function() self:addToStack() self.ui:handleEvent(Event:new("GoToBeginning")) end },
            { text = _("Page or location…"), cb = function() self.ui:handleEvent(Event:new("ShowGotoDialog")) end },
        } })
        table.insert(rows, { buttons = {
            { text = _("Page navigator"), filled = true, cb = function() self.plugin:showNavigator() end },
        } })
    elseif self.panel == "menu" then
        table.insert(rows, { buttons = {
            { text = _("Book information"), cb = function() self.ui:handleEvent(Event:new("ShowBookInfo")) end },
            { text = _("Reading statistics"), disabled = not self.ui.statistics, cb = function()
                self.ui:handleEvent(Event:new("ShowBookStats")) end },
        } })
        table.insert(rows, { buttons = {
            { text = _("Highlights and notes"), cb = function() self.ui:handleEvent(Event:new("ShowBookmark")) end },
            { text = _("Sync reading position"), disabled = not self.ui.kosync, cb = function()
                self.ui:handleEvent(Event:new("KOSyncPullProgress")) end },
        } })
        table.insert(rows, { buttons = {
            { text = _("KOReader menu"), filled = true, cb = function() self.plugin:showKOReaderMenu() end },
        } })
    end
    return rows
end

function Toolbar:paintPanel(bb, y0)
    local rows = self:panelRows()
    local L = self.L
    local pad = self:px(22)
    local gap = self:px(14)
    local bh = self:px(60)
    local h = #rows * L.row_h + self:px(10)
    bb:paintRect(0, y0, self.W, h, C.white)
    local yy = y0 + self:px(5)
    local label_w = math.floor(self.W * 0.3)
    for _, row in ipairs(rows) do
        local by = yy + math.floor((L.row_h - bh) / 2)
        local x, right = pad, self.W - pad
        if row.label then
            self:text(bb, row.label, { face = self:face(Draw.SANS_BOLD, 20), color = C.ink, x = x, y = yy,
                box_h = L.row_h, max_width = label_w - gap })
            x = pad + label_w
        end
        local slots = {} -- { x, w, button }
        local n = #row.buttons
        if row.value and n == 2 then
            -- stepper: [ - ]  value  [ + ]
            local value_w = self:px(150)
            local bw = math.floor((right - x - value_w) / 2)
            slots[1] = { x, bw, row.buttons[1] }
            slots[2] = { right - bw, bw, row.buttons[2] }
            self:text(bb, row.value, { face = self:face(Draw.SANS_BOLD, 20), color = C.ink, x = x + bw, y = by,
                box_w = value_w, box_h = bh, align = "center", max_width = value_w - self:px(8) })
        elseif row.value then
            -- value text, then one button on the right
            local bw = self:px(170)
            slots[1] = { right - bw, bw, row.buttons[1] }
            self:text(bb, row.value, { face = self:face(Draw.SANS, 19), color = C.ink, x = x, y = by,
                box_h = bh, max_width = right - bw - gap - x })
        else
            local bw = math.floor((right - x - (n - 1) * gap) / n)
            for i, b in ipairs(row.buttons) do
                slots[i] = { x + (i - 1) * (bw + gap), bw, b }
            end
        end
        for _, slot in ipairs(slots) do
            local sx, sw, b = slot[1], slot[2], slot[3]
            self:button(bb, sx, by, sw, bh, b.text, { filled = b.filled, disabled = b.disabled,
                face = b.size and self:face(Draw.SERIF_BOLD, b.size) or nil })
            if not b.disabled then
                self:addHit(sx, by, sw, bh, function() self:onPanelButton(b) end)
            end
        end
        yy = yy + L.row_h
    end
    local line = self:lw(3)
    bb:paintRect(0, y0 + h - line, self.W, line, C.black)
    -- taps between buttons keep the panel open (added first, so buttons win)
    table.insert(self.hits, 1, { x = 0, y = y0, w = self.W, h = h, tap = function() end })
    return y0 + h
end

function Toolbar:onPanelButton(b)
    if b.keep_open then
        b.cb()
        -- the document re-renders below; repaint the panel with the new values after it
        UIManager:nextTick(function() self:refresh() end)
    else
        -- close first, then act once this tap is fully handled, so the
        -- next screen (dialog, KOReader panel, navigator) opens on its own
        self:close()
        UIManager:nextTick(b.cb)
    end
end

--- Bottom edge of the toolbar, with the open panel if any (same sums as paintTo)
function Toolbar:expectedBottom()
    local L = self.L
    local bottom = L.status_h + L.icons_h + L.reading_h + L.title_h
    if self.panel then
        bottom = bottom + #self:panelRows() * L.row_h + self:px(10)
    end
    return bottom
end

function Toolbar:togglePanel(name)
    local old_bottom = self.bottom or self:expectedBottom()
    self.panel = (self.panel ~= name) and name or nil
    local new_bottom = self:expectedBottom()
    -- Refresh down to the lower of the old and the new edge, so a taller
    -- panel shows whole and a shorter one leaves nothing of the old behind
    local region = Geom:new{ x = 0, y = 0, w = self.W, h = math.max(old_bottom, new_bottom) }
    if new_bottom < old_bottom then
        -- the page below has to show again where the old panel was
        UIManager:setDirty(self.ui, "ui", region)
    else
        UIManager:setDirty(self, "ui", region)
    end
end

function Toolbar:showFontList()
    local Menu = require("ui/widget/menu")
    local ok, cre = pcall(function() return require("document/credocument"):engineInit() end)
    if not ok or not cre then return end
    local faces = cre.getFontFaces()
    local current = self.ui.font.font_face
    local menu
    local items = {}
    for _, face in ipairs(faces) do
        table.insert(items, {
            text = face,
            bold = face == current,
            mandatory = face == current and "✓" or nil,
            callback = function()
                UIManager:close(menu)
                self.ui.font:onSetFont(face)
            end,
        })
    end
    menu = Menu:new{
        title = _("Font"),
        item_table = items,
        is_borderless = true,
        is_popout = false,
        covers_fullscreen = true,
        close_callback = function() UIManager:close(menu) end,
    }
    UIManager:show(menu)
end

-- ----------------------------------------------------------------- actions

function Toolbar:addToStack()
    if self.ui.link then self.ui.link:addCurrentLocationToStack() end
end

function Toolbar:onHomeButton()
    self:close()
    self.ui:handleEvent(Event:new("Home"))
end

function Toolbar:onBackButton()
    self:close()
    local link = self.ui.link
    if link and link.location_stack and #link.location_stack > 0 then
        link:onGoBackLink()
    else
        -- nothing to go back to in the book: like the Kindle, Back leaves the book
        self.ui:handleEvent(Event:new("Home"))
    end
end

function Toolbar:onLightButton()
    self:close()
    if Device:hasFrontlight() then
        self.ui:handleEvent(Event:new("ShowFlDialog"))
    else
        UIManager:show(InfoMessage:new{ text = _("This device has no frontlight."), timeout = 2 })
    end
end

function Toolbar:onStoreButton()
    self:close()
    if self.ui.opds then
        self.ui:handleEvent(Event:new("ShowOPDSCatalog"))
    else
        UIManager:show(InfoMessage:new{
            text = _("KOReader has no Kindle Store. Enable the OPDS catalog plugin to browse free online book catalogs here."),
        })
    end
end

function Toolbar:onSearchButton()
    self:close()
    self.ui:handleEvent(Event:new("ShowFulltextSearchInput"))
end

function Toolbar:onNightButton()
    self.ui:handleEvent(Event:new("ToggleNightMode"))
    -- the whole screen flips; repaint everything so the moon icon follows
    UIManager:setDirty("all", "full")
end

function Toolbar:onShareButton()
    self:close()
    local title, author = self:bookTitleAuthor()
    local page = self.ui:getCurrentPage()
    local total = self.ui.document:getPageCount()
    local text = title .. (author and ("\n" .. author) or "")
        .. "\n" .. T(_("Page %1 of %2"), page, total)
    local chapter = self:currentChapter()
    if chapter ~= "" then text = text .. "\n" .. chapter end
    local ok, QRMessage = pcall(require, "ui/widget/qrmessage")
    if ok then
        UIManager:show(QRMessage:new{ text = text })
    else
        UIManager:show(InfoMessage:new{ text = text })
    end
end

function Toolbar:onBookmarkButton()
    self.ui:handleEvent(Event:new("ToggleBookmark"))
    self:refresh()
end

-- ------------------------------------------------------------------ events

function Toolbar:refresh(mode)
    if self.closed then return end
    UIManager:setDirty(self, mode or "ui", Geom:new{ x = 0, y = 0, w = self.W,
        h = math.max(self.bottom or 0, self:expectedBottom()) })
end

function Toolbar:onShow()
    self:refresh("flashui")
    return true
end

function Toolbar:close()
    if self.closed then return end
    UIManager:close(self, "ui", Geom:new{ x = 0, y = 0, w = self.W, h = self.bottom or self.H })
end

function Toolbar:onClose()
    self:close()
    return true
end

function Toolbar:onTap(_, ges)
    local hit = self:findHit(ges.pos)
    if hit then
        hit.tap()
    elseif self.panel then
        self:togglePanel(self.panel)
    else
        self:close()
    end
    return true
end

function Toolbar:onHold(_, ges)
    return true
end

function Toolbar:onPan(_, ges)
    -- don't let a pan scroll the page below
    return true
end

function Toolbar:onSwipe(_, ges)
    if ges.direction == "north" then
        self:close()
    end
    return true
end

function Toolbar:scheduleClock()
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

function Toolbar:onCloseWidget()
    self.closed = true
    if self.clock_tick then UIManager:unschedule(self.clock_tick) end
    self:freeIcons()
    if self.plugin and self.plugin.toolbar == self then self.plugin.toolbar = nil end
    logger.dbg("KindleReader: toolbar closed")
end

return Toolbar
