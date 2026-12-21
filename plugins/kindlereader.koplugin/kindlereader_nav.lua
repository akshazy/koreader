--[[--
Reader page navigator, drawn to match the greyscale mockup.

Opens when you swipe up from the bottom of the page (or tap the bottom of the page).

  preview card : a thumbnail of the page, "Page 35 of 845", the chapter,
                 < and > to turn one page, and an X (top right) that closes
                 the card and the bar together
  bottom bar   : chapter and progress, a slider to jump to any page (chapter
                 ticks under it), Previous chapter / Back to page N / Next chapter

Drag the slider: the card follows your finger; lift it to jump there.
Tap the page outside the card and bar, or swipe down, to close.
]]

local Device = require("device")
local Draw = require("kindlereader_draw")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local C = Draw.C

local Navigator = InputContainer:extend{
    name = "kindlereader_nav",
    ui = nil, -- ReaderUI
    plugin = nil,
}

function Navigator:init()
    Draw.setup(self)
    self.dimen = Geom:new{ x = 0, y = 0, w = self.W, h = self.H }
    local px = function(v) return self:px(v) end

    -- Layout, in mockup pixels scaled to the screen
    local L = {}
    L.pad = px(22)
    L.panel_h = px(250)
    L.panel_y = self.H - L.panel_h
    L.slider_y = L.panel_y + px(54)
    L.slider_h = px(60) -- touch area
    L.track_h = px(14)
    L.track_x = L.pad + px(14)
    L.track_w = self.W - 2 * L.track_x
    L.buttons_y = L.panel_y + px(164)
    L.buttons_h = px(64)
    L.card_w = px(430)
    L.thumb_w, L.thumb_h = px(156), px(208)
    L.card_h = px(22 + 208 + 14 + 38 + 28 + 20)
    L.card_x = math.floor((self.W - L.card_w) / 2)
    L.card_y = L.panel_y - px(40) - L.card_h
    L.close_sz = px(54)
    self.L = L

    self.page_count = self.ui.document:getPageCount()
    self.orig_page = self.ui:getCurrentPage()
    self.preview_page = nil -- set while the slider is being dragged
    self.thumbs = {} -- page -> tile
    self.ticks = self:chapterTicks()

    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = self.dimen } },
        Hold = { GestureRange:new{ ges = "hold", range = self.dimen } },
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
        Touch = { GestureRange:new{ ges = "touch", range = self.dimen } },
        Pan = { GestureRange:new{ ges = "pan", range = self.dimen } },
        PanRelease = { GestureRange:new{ ges = "pan_release", range = self.dimen } },
    }
    if Device:hasKeys() then
        self.key_events = {
            Close = { { Device.input.group.Back } },
            NextPageKey = { { Device.input.group.PgFwd } },
            PrevPageKey = { { Device.input.group.PgBack } },
        }
    end
end

-- ------------------------------------------------------------------- data

function Navigator:currentPage()
    return self.ui:getCurrentPage()
end

--- The page shown on the card: the slider's page while dragging, else the current page
function Navigator:shownPage()
    return self.preview_page or self:currentPage()
end

function Navigator:chapterTitle(page)
    local ok, title = pcall(function() return self.ui.toc:getTocTitleByPage(page) end)
    return ok and title or ""
end

function Navigator:chapterTicks()
    local ok, ticks = pcall(function() return self.ui.toc:getTocTicksFlattened() end)
    if not ok or type(ticks) ~= "table" then return {} end
    return ticks
end

function Navigator:timeLeft(page)
    if not self.ui.statistics then return nil end
    local ok, str = pcall(function()
        local left = self.ui.document:getTotalPagesLeft(page)
        return self.ui.statistics:getTimeForPages(left)
    end)
    if ok and str and str ~= "" and str ~= _("N/A") then return str end
end

function Navigator:pageFromX(x)
    local L = self.L
    local f = (x - L.track_x) / L.track_w
    f = math.max(0, math.min(1, f))
    return math.max(1, math.min(self.page_count, math.floor(f * (self.page_count - 1) + 1.5)))
end

function Navigator:xFromPage(page)
    local L = self.L
    local f = self.page_count > 1 and (page - 1) / (self.page_count - 1) or 0
    return L.track_x + math.floor(f * L.track_w + 0.5)
end

-- --------------------------------------------------------------- painting

function Navigator:paintTo(bb, x, y)
    self.hits = {}
    self:paintPanel(bb)
    self:paintCard(bb)
end

function Navigator:paintCard(bb)
    local L = self.L
    local page = self:shownPage()
    local cx, cy, cw, ch = L.card_x, L.card_y, L.card_w, L.card_h
    bb:paintRect(cx, cy, cw, ch, C.white)
    bb:paintBorder(cx, cy, cw, ch, self:lw(3), C.black)
    -- the card itself swallows taps (so they don't close the navigator)
    self:addHit(cx, cy, cw, ch, function() end)

    -- thumbnail, with < and > beside it
    local tx = cx + math.floor((cw - L.thumb_w) / 2)
    local ty = cy + self:px(22)
    self:paintThumb(bb, page, tx, ty, L.thumb_w, L.thumb_h)
    local arrow = self:px(64)
    local ay = ty + math.floor((L.thumb_h - arrow) / 2)
    local gap = self:px(24)
    local can_prev, can_next = page > 1, page < self.page_count
    local left_x, right_x = tx - gap - arrow, tx + L.thumb_w + gap
    bb:paintBorder(left_x, ay, arrow, arrow, self:lw(3), can_prev and C.black or C.cbb)
    self:iconIn(bb, can_prev and "prev" or "prev_off", 30, left_x, ay, arrow, arrow)
    bb:paintBorder(right_x, ay, arrow, arrow, self:lw(3), can_next and C.black or C.cbb)
    self:iconIn(bb, can_next and "next" or "next_off", 30, right_x, ay, arrow, arrow)
    if can_prev then
        self:addHit(left_x - self:px(10), ay - self:px(30), arrow + self:px(20), arrow + self:px(60),
            function() self:goToPage(self:currentPage() - 1) end)
    end
    if can_next then
        self:addHit(right_x - self:px(10), ay - self:px(30), arrow + self:px(20), arrow + self:px(60),
            function() self:goToPage(self:currentPage() + 1) end)
    end

    -- "Page 35 of 845" and the chapter
    local yy = ty + L.thumb_h + self:px(14)
    self:text(bb, T(_("Page %1 of %2"), page, self.page_count), {
        face = self:face(Draw.SANS_BOLD, 26), color = C.ink, x = cx, y = yy, box_w = cw, box_h = self:px(38),
        align = "center", max_width = cw - 2 * self:px(16) })
    yy = yy + self:px(38)
    local chapter = self:chapterTitle(page)
    if chapter ~= "" then
        self:text(bb, chapter, { face = self:face(Draw.SANS, 18), color = C.c33, x = cx, y = yy, box_w = cw,
            box_h = self:px(28), align = "center", max_width = cw - 2 * self:px(16) })
    end

    -- close X, sitting on the card's top right corner
    local s = L.close_sz
    local xx, xy = cx + cw - math.floor(s / 2), cy - math.floor(s / 2)
    xx = math.min(xx, self.W - s - self:px(4))
    bb:paintRect(xx, xy, s, s, C.black)
    bb:paintBorder(xx, xy, s, s, self:lw(3), C.white)
    self:iconIn(bb, "close", 26, xx, xy, s, s)
    self:addHit(xx - self:px(10), xy - self:px(10), s + self:px(20), s + self:px(20), function() self:close() end)
end

function Navigator:paintThumb(bb, page, x, y, w, h)
    local line = self:lw(2)
    bb:paintRect(x, y, w, h, C.white)
    local tile = self.thumbs[page]
    if tile and tile.bb then
        local tw, th = tile.bb:getWidth(), tile.bb:getHeight()
        local ox, oy = x + math.floor((w - tw) / 2), y + math.floor((h - th) / 2)
        bb:blitFrom(tile.bb, ox, oy, 0, 0, math.min(tw, w), math.min(th, h))
    else
        -- placeholder until the thumbnail is ready (or while dragging): chapter title over grey lines
        local inner = x + self:px(14)
        local iw = w - 2 * self:px(14)
        local chapter = self:chapterTitle(page)
        local yy = y + self:px(16)
        if chapter ~= "" then
            self:text(bb, chapter, { face = self:face(Draw.SERIF_BOLD, 13), color = C.ink, x = x, y = yy,
                box_w = w, align = "center", max_width = iw })
            yy = yy + self:px(30)
        end
        local widths = { 100, 100, 94, 100, 100, 88, 100, 100, 97, 100, 62, 100, 100, 91, 100, 100, 80 }
        for _, pct in ipairs(widths) do
            if yy + self:px(4) > y + h - self:px(14) then break end
            bb:paintRect(inner, yy, math.floor(iw * pct / 100), self:px(4), C.cbb)
            yy = yy + self:px(10)
        end
        if not self.preview_page then
            self:requestThumb(page)
        end
    end
    bb:paintBorder(x, y, w, h, line, C.c55)
end

function Navigator:requestThumb(page)
    local thumbnail = self.ui.thumbnail
    if not thumbnail or self.thumb_requested == page then return end
    self.thumb_requested = page
    local ok = pcall(function()
        thumbnail:getPageThumbnail(page, self.L.thumb_w - 2 * self:lw(2), self.L.thumb_h - 2 * self:lw(2),
            "kindlereader_nav", function(tile)
                if self.closed or not tile then return end
                self.thumbs[page] = tile
                if self:shownPage() == page then
                    -- may be called while we are painting (cached tile): repaint on the next tick
                    UIManager:nextTick(function() self:refreshCard("ui") end)
                end
            end)
    end)
    if not ok then self.thumb_requested = nil end
end

function Navigator:paintPanel(bb)
    local L = self.L
    local page = self:shownPage()
    local cur = self:currentPage()
    bb:paintRect(0, L.panel_y, self.W, L.panel_h, C.white)
    bb:paintRect(0, L.panel_y, self.W, self:lw(3), C.black)
    self:addHit(0, L.panel_y, self.W, L.panel_h, function() end)

    -- chapter and progress
    local row_y, row_h = L.panel_y + self:px(12), self:px(36)
    local pct = math.floor(page * 100 / math.max(1, self.page_count) + 0.5)
    local right = pct .. "%"
    local left_str = self:timeLeft(page)
    if left_str then right = right .. " · " .. T(_("%1 left in book"), left_str) end
    local rface = self:face(Draw.SANS, 18)
    local rw = self:measure(right, rface)
    self:text(bb, right, { face = rface, color = C.c33, x = self.W - L.pad - rw, y = row_y, box_h = row_h })
    local chapter = self:chapterTitle(page)
    if chapter ~= "" then
        self:text(bb, chapter, { face = self:face(Draw.SANS_BOLD, 20), color = C.ink, x = L.pad, y = row_y,
            box_h = row_h, max_width = self.W - 3 * L.pad - rw })
    end

    -- slider: outlined track, black fill up to the page, chapter ticks, square knob
    local ty = L.slider_y + math.floor((L.slider_h - L.track_h) / 2)
    local kx = self:xFromPage(page)
    bb:paintRect(L.track_x, ty, L.track_w, L.track_h, C.white)
    bb:paintRect(L.track_x, ty, kx - L.track_x, L.track_h, C.black)
    bb:paintBorder(L.track_x, ty, L.track_w, L.track_h, self:lw(2), C.black)
    local tick_y = ty + L.track_h + self:px(6)
    -- chapter ticks, thinned out so they stay apart
    local last_tx = -math.huge
    local min_gap = self:px(10)
    for _, tp in ipairs(self.ticks) do
        if type(tp) == "number" and tp > 1 and tp <= self.page_count then
            local tx = self:xFromPage(tp)
            if tx - last_tx >= min_gap then
                last_tx = tx
                bb:paintRect(tx, tick_y, self:lw(2), self:px(9), C.c55)
            end
        end
    end
    local kw, kh = self:px(26), self:px(48)
    local kxx = math.max(L.track_x - math.floor(kw / 2), math.min(kx - math.floor(kw / 2), L.track_x + L.track_w - math.floor(kw / 2)))
    local ky = ty + math.floor((L.track_h - kh) / 2)
    bb:paintRect(kxx, ky, kw, kh, C.white)
    bb:paintBorder(kxx, ky, kw, kh, self:lw(3), C.black)
    bb:paintRect(kxx + math.floor(kw / 2) - self:lw(1), ky + self:px(12), self:lw(2), kh - self:px(24), C.black)
    self.slider_hit = self:addHit(0, L.slider_y - self:px(10), self.W, L.slider_h + self:px(20), nil, { slider = true })

    -- Page 1 ... Page N
    local ly, lh = L.slider_y + L.slider_h + self:px(6), self:px(28)
    local lface = self:face(Draw.SANS, 16)
    self:text(bb, T(_("Page %1"), 1), { face = lface, color = C.c33, x = L.pad, y = ly, box_h = lh })
    local last = T(_("Page %1"), self.page_count)
    local lw = self:measure(last, lface)
    self:text(bb, last, { face = lface, color = C.c33, x = self.W - L.pad - lw, y = ly, box_h = lh })
    self:text(bb, _("Slide to jump to any page"), { face = lface, color = C.c55, x = 0, y = ly, box_w = self.W,
        box_h = lh, align = "center" })

    -- buttons
    local gap = self:px(14)
    local bw = math.floor((self.W - 2 * L.pad - 2 * gap) / 3)
    local by, bh = L.buttons_y, L.buttons_h
    local has_prev = self:chapterPage(-1) ~= nil
    local has_next = self:chapterPage(1) ~= nil
    local moved = cur ~= self.orig_page
    local b1x, b2x, b3x = L.pad, L.pad + bw + gap, self.W - L.pad - bw
    self:button(bb, b1x, by, bw, bh, "‹ " .. _("Prev chapter"), { disabled = not has_prev })
    self:button(bb, b2x, by, bw, bh, T(_("Back to page %1"), self.orig_page), { filled = moved, disabled = not moved })
    self:button(bb, b3x, by, bw, bh, _("Next chapter") .. " ›", { disabled = not has_next })
    if has_prev then self:addHit(b1x, by, bw, bh, function() self:goToChapter(-1) end) end
    if moved then self:addHit(b2x, by, bw, bh, function() self:goBack() end) end
    if has_next then self:addHit(b3x, by, bw, bh, function() self:goToChapter(1) end) end
end

-- ----------------------------------------------------------------- actions

function Navigator:addOriginToStack()
    if not self.origin_added and self.ui.link then
        self.ui.link:addCurrentLocationToStack()
        self.origin_added = true
    end
end

function Navigator:goToPage(page)
    page = math.max(1, math.min(self.page_count, page))
    self.preview_page = nil
    if page == self:currentPage() then
        self:refresh("ui")
        return
    end
    self:addOriginToStack()
    self.ui:handleEvent(Event:new("GotoPage", page))
    -- the page below repaints, and this navigator with it
    self:refresh("ui")
end

function Navigator:chapterPage(dir)
    local cur = self:currentPage()
    local ok, page = pcall(function()
        if dir < 0 then return self.ui.toc:getPreviousChapter(cur) end
        return self.ui.toc:getNextChapter(cur)
    end)
    if ok and type(page) == "number" and page >= 1 and page <= self.page_count and page ~= cur then
        return page
    end
end

function Navigator:goToChapter(dir)
    local page = self:chapterPage(dir)
    if page then self:goToPage(page) end
end

function Navigator:goBack()
    if self.origin_added and self.ui.link then
        self.ui.link:onGoBackLink()
        self.origin_added = nil
    else
        self.ui:handleEvent(Event:new("GotoPage", self.orig_page))
    end
    self:refresh("ui")
end

-- ------------------------------------------------------------------ events

function Navigator:refresh(mode)
    if self.closed then return end
    local L = self.L
    local top = L.card_y - math.floor(L.close_sz / 2) - self:px(4)
    UIManager:setDirty(self, mode or "ui", Geom:new{ x = 0, y = top, w = self.W, h = self.H - top })
end

function Navigator:refreshCard(mode)
    if self.closed then return end
    local L = self.L
    UIManager:setDirty(self, mode or "ui", Geom:new{ x = L.card_x, y = L.card_y, w = L.card_w, h = L.card_h })
end

--- While dragging, repaint only the card and the slider with a fast refresh
function Navigator:refreshDrag()
    if self.closed then return end
    local L = self.L
    UIManager:setDirty(self, "fast", Geom:new{ x = L.card_x, y = L.card_y, w = L.card_w, h = L.card_h })
    UIManager:setDirty(self, "fast", Geom:new{ x = 0, y = L.panel_y, w = self.W, h = L.slider_y + L.slider_h - L.panel_y })
end

function Navigator:onShow()
    self:refresh("ui")
    return true
end

function Navigator:close()
    if self.closed then return end
    local L = self.L
    local top = L.card_y - math.floor(L.close_sz / 2) - self:px(4)
    UIManager:close(self, "ui", Geom:new{ x = 0, y = top, w = self.W, h = self.H - top })
end

function Navigator:onClose()
    self:close()
    return true
end

function Navigator:inSlider(pos)
    local h = self.slider_hit
    return h and pos.x >= h.x and pos.x < h.x + h.w and pos.y >= h.y and pos.y < h.y + h.h
end

function Navigator:onTouch(_, ges)
    if self:inSlider(ges.pos) then
        self.dragging = true
        local page = self:pageFromX(ges.pos.x)
        if page ~= self.preview_page then
            self.preview_page = page
            self:refreshDrag()
        end
    end
    return true
end

function Navigator:onPan(_, ges)
    if self.dragging then
        local page = self:pageFromX(ges.pos.x)
        if page ~= self.preview_page then
            self.preview_page = page
            self:refreshDrag()
        end
    end
    return true
end

function Navigator:onPanRelease(_, ges)
    if self.dragging then
        self.dragging = false
        self:goToPage(self:pageFromX(ges.pos.x))
    end
    return true
end

function Navigator:onTap(_, ges)
    if self.dragging or self:inSlider(ges.pos) then
        self.dragging = false
        self:goToPage(self:pageFromX(ges.pos.x))
        return true
    end
    local hit = self:findHit(ges.pos)
    if hit then
        if hit.tap then hit.tap() end
    else
        self:close()
    end
    return true
end

function Navigator:onHold(_, ges)
    if self.dragging then
        -- finger held still on the slider: keep the preview, wait for the release
        return true
    end
    return true
end

function Navigator:onSwipe(_, ges)
    if self.dragging or self:inSlider(ges.pos) then
        -- a quick slide along the slider
        self.dragging = false
        local end_x = ges.pos.x
        if ges.direction == "east" then
            end_x = end_x + ges.distance
        elseif ges.direction == "west" then
            end_x = end_x - ges.distance
        end
        self:goToPage(self:pageFromX(end_x))
        return true
    end
    if ges.direction == "south" then
        self:close()
    elseif ges.direction == "west" then
        self:goToPage(self:currentPage() + 1)
    elseif ges.direction == "east" then
        self:goToPage(self:currentPage() - 1)
    end
    return true
end

function Navigator:onNextPageKey() self:goToPage(self:currentPage() + 1) return true end
function Navigator:onPrevPageKey() self:goToPage(self:currentPage() - 1) return true end

--- Keep the card in step when the page changes from elsewhere (e.g. a key)
function Navigator:onPageUpdate()
    if not self.dragging then self.preview_page = nil end
end
Navigator.onPosUpdate = Navigator.onPageUpdate

function Navigator:onCloseWidget()
    self.closed = true
    if self.ui.thumbnail and self.ui.thumbnail.cancelPageThumbnailRequests then
        pcall(function() self.ui.thumbnail:cancelPageThumbnailRequests("kindlereader_nav") end)
    end
    self.thumbs = {}
    self:freeIcons()
    if self.plugin and self.plugin.navigator == self then self.plugin.navigator = nil end
end

return Navigator
