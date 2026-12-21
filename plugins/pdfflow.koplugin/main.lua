--[[--
Flowing PDF pages.

In continuous (scroll) view, KOReader shows PDF pages one under the other with a
grey separator, and a page turn moves by a fixed height, so the last line on the
screen is often cut in half. This plugin changes that, for PDF and DjVu (with or
without reflow):

  * the separator between document pages is removed, so text from one page
    continues straight on from the previous one;
  * each screen ends on the last whole line that fits: anything below it is left
    blank, and the next screen starts with the following line (no overlap);
  * a chapter (a ToC entry) always starts at the top of a new screen.

Font size, margins, zoom, reflow and every other setting still apply as usual:
lines are found on the rendered screen, so the layout follows them.

@module koplugin.pdfflow
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local KoptInterface = require("document/koptinterface")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local _ = require("gettext")

-- A pixel darker than this counts as ink (0 = black, 255 = white).
local INK_THRESHOLD = 160
-- A row with at most this many ink pixels still counts as a gap between lines
-- (page borders, rules in the margin, specks on scanned pages).
local MAX_STRAY_INK = 4
-- Ignore this fraction of the width on each side when looking for gaps.
local EDGE_SKIP = 0.02
-- Never make a screen shorter than this fraction of its height to find a line gap.
local MIN_FILL = 0.5
-- History of screen tops, used to page back to exactly the previous screen.
local MAX_HISTORY = 200
-- How far down (fraction of the screen) to look for the end of a cut top line.
local SNAP_BAND = 0.2

local PdfFlow = WidgetContainer:extend{
    name = "pdfflow",
    is_doc_only = true,
}

function PdfFlow:init()
    if not self.ui.paging then
        -- Reflowable documents (EPUB, FB2...) already flow; nothing to do.
        return
    end
    self.enabled = G_reader_settings:nilOrTrue("pdfflow_enabled")
    -- 0 = never, 1 = top-level chapters, 2 = chapters and sections, 99 = every ToC entry
    self.chapter_depth = G_reader_settings:readSetting("pdfflow_chapter_depth", 1)
    -- Blank space around the text, as a fraction of the screen width.
    self.margin = G_reader_settings:readSetting("pdfflow_margin", 0.04)
    self.history = {}
    PdfFlow.current = self
    self:patch()
    self.ui.menu:registerToMainMenu(self)
end

function PdfFlow:isActive()
    return self.enabled and self.ui.paging and self.view.page_scroll
end

-- The same blank space is kept on all four sides, in pixels.
function PdfFlow:getMargin()
    if not self:isActive() then return 0 end
    local dimen = self.view.dimen
    return math.floor(math.min(dimen.w, dimen.h) * self.margin)
end

-- Side margins for reflowed text: k2pdfopt is asked for narrower pages, which
-- ReaderPaging then centres on the screen. This is a module-wide patch, so it
-- only acts on the book that is open in the active plugin instance.
local function sideMarginFor(doc)
    local plugin = PdfFlow.current
    if not plugin or plugin.ui.document ~= doc or doc.configurable.text_wrap ~= 1 then
        return 0
    end
    return plugin:getMargin()
end

if not KoptInterface._pdfflow_patched then
    KoptInterface._pdfflow_patched = true
    local orig_createContext = KoptInterface.createContext
    KoptInterface.createContext = function(this, doc, pageno, bbox)
        local kc = orig_createContext(this, doc, pageno, bbox)
        local side = sideMarginFor(doc)
        if side > 0 then
            local CanvasContext = require("document/canvascontext")
            local size = CanvasContext:getSize()
            kc:setDeviceDim(size.w - 2 * side, size.h)
        end
        return kc
    end
    local orig_getContextHash = KoptInterface.getContextHash
    KoptInterface.getContextHash = function(this, doc, pageno, bbox, hash_list)
        orig_getContextHash(this, doc, pageno, bbox, hash_list)
        table.insert(hash_list, "pdfflow" .. sideMarginFor(doc))
    end
end

function PdfFlow:onCloseDocument()
    if PdfFlow.current == self then
        PdfFlow.current = nil
    end
end

------------------------------------------------------------------------------
-- Settings and menu
------------------------------------------------------------------------------

function PdfFlow:applyPageGap()
    local view = self.view
    if self.enabled then
        if not self.saved_gap then
            self.saved_gap = view.page_gap.height
        end
        view.page_gap.height = 0
    elseif self.saved_gap then
        view.page_gap.height = self.saved_gap
        self.saved_gap = nil
    end
end

function PdfFlow:onReadSettings()
    if not self.ui.paging then return end
    self.saved_gap = nil
    self:applyPageGap()
end

function PdfFlow:onReaderReady()
    if not self.ui.paging then return end
    self:applyPageGap()
    if self:isActive() then
        self.ui:handleEvent(Event:new("InitScrollPageStates"))
        self:snapTop()
    end
end

function PdfFlow:resetHistory()
    self.history = {}
end

-- Layout changes make remembered screen tops meaningless.
PdfFlow.onReflowUpdated = PdfFlow.resetHistory
PdfFlow.onDocumentRerendered = PdfFlow.resetHistory
PdfFlow.onZoomUpdate = PdfFlow.resetHistory
PdfFlow.onSetScrollMode = PdfFlow.resetHistory

function PdfFlow:refresh()
    self:resetHistory()
    self:applyPageGap()
    if self.ui.document.configurable.text_wrap == 1 then
        -- Reflowed pages change width with the side margins.
        self.ui:handleEvent(Event:new("ReflowUpdated"))
    end
    if self.view.page_scroll then
        self.ui:handleEvent(Event:new("InitScrollPageStates"))
    end
    UIManager:setDirty(self.view.dialog, "partial")
end

function PdfFlow:setEnabled(enabled)
    self.enabled = enabled
    G_reader_settings:saveSetting("pdfflow_enabled", enabled)
    if enabled and not self.view.page_scroll then
        -- The flow only makes sense in continuous view: switch to it.
        self.ui.document.configurable.page_scroll = 1
        self.ui:handleEvent(Event:new("SetScrollMode", true))
    end
    self:refresh()
end

function PdfFlow:addToMainMenu(menu_items)
    local function depth_item(text, depth)
        return {
            text = text,
            checked_func = function() return self.chapter_depth == depth end,
            enabled_func = function() return self.enabled end,
            callback = function()
                self.chapter_depth = depth
                G_reader_settings:saveSetting("pdfflow_chapter_depth", depth)
                self:refresh()
            end,
        }
    end
    local function margin_item(text, value)
        return {
            text = text,
            checked_func = function() return self.margin == value end,
            callback = function()
                self.margin = value
                G_reader_settings:saveSetting("pdfflow_margin", value)
                self:refresh()
            end,
        }
    end
    menu_items.pdfflow = {
        text = _("Flowing pages"),
        sorting_hint = "typeset",
        sub_item_table = {
            {
                text = _("Flow text from screen to screen"),
                help_text = _([[In continuous view: no separators between document pages, every screen ends on a whole line, and the next screen starts with the next line. Turning this on switches to continuous view.]]),
                checked_func = function() return self.enabled end,
                callback = function() self:setEnabled(not self.enabled) end,
                separator = true,
            },
            {
                text = _("Start a new screen at:"),
                enabled_func = function() return false end,
            },
            depth_item(_("Chapters"), 1),
            depth_item(_("Chapters and sections"), 2),
            depth_item(_("Every table of contents entry"), 99),
            depth_item(_("Never"), 0),
            {
                text = _("Margins around the text"),
                help_text = _([[Blank space kept above and below the text on every screen. With reflow on, the same space is also kept on the left and right.]]),
                enabled_func = function() return self.enabled end,
                separator = true,
                sub_item_table = {
                    margin_item(_("None"), 0),
                    margin_item(_("Small"), 0.02),
                    margin_item(_("Medium"), 0.04),
                    margin_item(_("Large"), 0.06),
                    margin_item(_("Extra large"), 0.08),
                },
            },
        },
    }
end

------------------------------------------------------------------------------
-- Finding where a screen should end
------------------------------------------------------------------------------

-- Set of pages where a new screen must begin.
function PdfFlow:getBreakPages()
    local toc = self.ui.toc
    if self.chapter_depth == 0 or not toc then return nil end
    local ticks = toc:getTocTicks()
    if not ticks or #ticks == 0 then return nil end
    local pages = {}
    for depth, list in ipairs(ticks) do
        if depth > self.chapter_depth then break end
        for _, page in ipairs(list) do
            pages[page] = true
        end
    end
    return pages
end

local function isBlankRow(bb, x0, x1, row)
    local ink = 0
    for px = x0, x1 do
        if bb:getPixel(px, row):getColor8().a < INK_THRESHOLD then
            ink = ink + 1
            if ink > MAX_STRAY_INK then
                return false
            end
        end
    end
    return true
end

-- Called right after the stock code drew the pages of the current screen.
-- Returns the height (from the top of the view) at which this screen ends.
function PdfFlow:computeCut(bb, x, y, max_h)
    local view = self.view
    local states = view.page_states
    local total = 0
    for i, state in ipairs(states) do
        total = total + state.visible_area.h
        if i ~= #states then total = total + view.page_gap.height end
    end
    if total <= 0 then return 0 end
    if max_h and max_h < total then total = max_h end

    -- 1. A chapter that starts below the top of the screen begins the next screen.
    local limit = total
    local break_pages = self:getBreakPages()
    if break_pages then
        local pos = 0
        for i, state in ipairs(states) do
            if pos >= total then break end
            if i > 1 and break_pages[state.page]
                    and state.visible_area.y <= state.page_area.y then
                if pos > 0 then
                    return pos
                end
                break
            end
            pos = pos + state.visible_area.h + view.page_gap.height
        end
    end

    -- 2. Otherwise end the screen on the last gap between two lines.
    local skip = math.floor(view.dimen.w * EDGE_SKIP)
    local x0 = x + skip
    local x1 = x + view.dimen.w - 1 - skip
    local bottom = y + limit - 1
    -- If the bottom row is blank, the screen already ends cleanly.
    if isBlankRow(bb, x0, x1, bottom) then
        return limit
    end
    local lowest = y + math.floor(limit * MIN_FILL)
    for row = bottom - 1, lowest, -1 do
        if isBlankRow(bb, x0, x1, row) then
            return row - y + 1
        end
    end
    -- No gap found (a big picture, say): keep the full screen.
    return limit
end

-- When a screen was placed without the flow (opening the book at a saved
-- position, paging back after a jump...), its top can fall in the middle of a
-- line. Move the screen down to the next gap between lines, so it starts with
-- a whole line. The line that was cut is shown in full on the screen before.
function PdfFlow:snapTop()
    local view, paging = self.view, self.ui.paging
    local first = view.page_states[1]
    if not first or first.visible_area.y <= first.page_area.y then
        return -- starts at the top of a page
    end
    local w = view.dimen.w
    local band = math.min(first.visible_area.h, math.floor(view.visible_area.h * SNAP_BAND))
    if band < 2 then return end
    local bb = Blitbuffer.new(w, band, Blitbuffer.TYPE_BB8)
    bb:fill(Blitbuffer.COLOR_WHITE)
    local rect = Geom:new{ x = first.visible_area.x, y = first.visible_area.y,
                           w = first.visible_area.w, h = band }
    local ok, err = pcall(self.ui.document.drawPage, self.ui.document, bb,
        first.offset.x, 0, rect, first.page, first.zoom, first.rotation,
        first.gamma, first.saturation)
    local shift
    if ok then
        local skip = math.floor(w * EDGE_SKIP)
        if not isBlankRow(bb, skip, w - 1 - skip, 0) then
            for row = 1, band - 1 do
                if isBlankRow(bb, skip, w - 1 - skip, row) then
                    shift = row
                    break
                end
            end
        end
    else
        logger.warn("pdfflow: could not render top of screen:", err)
    end
    bb:free()
    if not shift then return end
    local blank_area = Geom:new()
    blank_area:setSizeTo(view.visible_area)
    view.page_states = paging:genPageStatesFromTop(first, blank_area, Geom:new{ x = 0, y = shift })
    paging:_gotoPage(view.page_states[#view.page_states].page, "scrolling")
end

------------------------------------------------------------------------------
-- Patches on this book's ReaderView and ReaderPaging
------------------------------------------------------------------------------

local function topKey(states)
    local first = states[1]
    if not first then return nil end
    return first.page .. ":" .. first.visible_area.y
end

function PdfFlow:patch()
    local plugin = self
    local view = self.ui.view
    local paging = self.ui.paging

    local orig_drawScrollPages = view.drawScrollPages
    view.drawScrollPages = function(this, bb, x, y)
        plugin.cut = nil
        if not plugin:isActive() then
            return orig_drawScrollPages(this, bb, x, y)
        end
        -- The text is drawn lower by the top margin, and the screen is ended
        -- early enough to leave the bottom margin blank.
        local margin = plugin:getMargin()
        local area_h = this.visible_area.h
        local text_h = math.max(1, area_h - 2 * margin)
        orig_drawScrollPages(this, bb, x, y + margin)
        local ok, cut = pcall(plugin.computeCut, plugin, bb, x, y + margin, text_h)
        if not ok then
            logger.warn("pdfflow: could not find line gap:", cut)
            cut = text_h
        end
        -- Blank everything from the end of the last whole line down to the
        -- bottom of the view (including what the shift pushed past it).
        bb:paintRect(x, y + margin + cut, this.dimen.w, area_h + margin - cut, Blitbuffer.COLOR_WHITE)
        plugin.cut = cut
        plugin.cut_key = topKey(this.page_states)
    end

    -- Taps, highlights and selections must account for the top margin.
    local orig_getScrollPagePosition = view.getScrollPagePosition
    view.getScrollPagePosition = function(this, pos)
        local margin = plugin:getMargin()
        if margin > 0 and pos then
            pos = { x = pos.x, y = pos.y - margin }
        end
        return orig_getScrollPagePosition(this, pos)
    end
    local orig_getScrollPageRect = view.getScrollPageRect
    view.getScrollPageRect = function(this, page, rect_p)
        local rect_s = orig_getScrollPageRect(this, page, rect_p)
        local margin = plugin:getMargin()
        if rect_s and margin > 0 then
            rect_s.y = rect_s.y + margin
        end
        return rect_s
    end

    local orig_onPageGapUpdate = view.onPageGapUpdate
    view.onPageGapUpdate = function(this, page_gap)
        local ret = orig_onPageGapUpdate(this, page_gap)
        if plugin.enabled then
            plugin.saved_gap = this.page_gap.height
            this.page_gap.height = 0
        end
        return ret
    end

    local orig_onScrollPageRel = paging.onScrollPageRel
    paging.onScrollPageRel = function(this, page_diff, no_page_turn)
        if no_page_turn or not plugin:isActive() or (page_diff ~= 1 and page_diff ~= -1) then
            return orig_onScrollPageRel(this, page_diff, no_page_turn)
        end
        if page_diff > 0 then
            if plugin:scrollForward() then return true end
        else
            if plugin:scrollBackward() then return true end
        end
        -- Fallback: stock behaviour, without the overlap.
        local saved_overlap = this.overlap
        this.overlap = 0
        local ret = orig_onScrollPageRel(this, page_diff, no_page_turn)
        this.overlap = saved_overlap
        plugin:resetHistory()
        plugin:snapTop()
        return ret
    end
end

function PdfFlow:finishMove()
    local view, paging = self.view, self.ui.paging
    paging:_gotoPage(view.page_states[#view.page_states].page, "scrolling")
    UIManager:setDirty(view.dialog, "partial")
end

function PdfFlow:scrollForward()
    local view, paging, doc = self.view, self.ui.paging, self.ui.document
    local states = view.page_states
    if not self.cut or self.cut_key ~= topKey(states) or #states == 0 then
        return false
    end
    local cut = self.cut
    local first = states[1]
    local prev_top = { page = first.page, y = first.visible_area.y - first.page_area.y }

    local pos = 0
    for i, state in ipairs(states) do
        local h = state.visible_area.h
        if cut < pos + h or i == #states then
            local offset_y = cut - pos
            if i == #states and doc:getNextPage(state.page) == 0
                    and offset_y >= h
                    and state.visible_area.y + h >= state.page_area.h then
                self.ui:handleEvent(Event:new("EndOfBook"))
                return true
            end
            local blank_area = Geom:new()
            blank_area:setSizeTo(view.visible_area)
            view.page_states = paging:genPageStatesFromTop(state, blank_area,
                Geom:new{ x = 0, y = math.max(0, offset_y) })
            if #view.page_states == 0 then
                -- Nothing left (should not happen): restore and let stock code handle it.
                view.page_states = states
                return false
            end
            break
        end
        pos = pos + h + view.page_gap.height
    end

    table.insert(self.history, { from = prev_top, to = topKey(view.page_states) })
    if #self.history > MAX_HISTORY then table.remove(self.history, 1) end
    self:finishMove()
    return true
end

function PdfFlow:scrollBackward()
    local view, paging = self.view, self.ui.paging
    local rec = table.remove(self.history)
    if not rec or rec.to ~= topKey(view.page_states) then
        -- We got here by a jump, not by paging forward: history no longer applies.
        self:resetHistory()
        return false
    end
    paging:_gotoPage(rec.from.page, "scrolling")
    local blank_area = Geom:new()
    blank_area:setSizeTo(view.visible_area)
    local state = paging:getNextPageState(blank_area, Geom:new())
    blank_area:setSizeTo(view.visible_area)
    view.page_states = paging:genPageStatesFromTop(state, blank_area,
        Geom:new{ x = 0, y = rec.from.y })
    self:finishMove()
    return true
end

return PdfFlow
