--[[--
Drawing helpers shared by the reader toolbar and the page navigator.

Everything is drawn straight into the screen buffer in the mockup's pixels
(Kindle Paperwhite 1, 758 x 1024), scaled to the real screen, in the same
style as the Kindle home screen plugin: black status bar, bold filled icons,
square corners and finger-sized buttons.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local IconWidget = require("ui/widget/iconwidget")
local TextWidget = require("ui/widget/textwidget")
local _ = require("gettext")
local Screen = Device.screen

local PLUGIN_DIR = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "plugins/kindlereader.koplugin")
local ICON_DIR = PLUGIN_DIR .. "/icons/"

local DESIGN_W, DESIGN_H = 758, 1024

local Draw = {
    SANS = "NotoSans-Regular.ttf",
    SANS_BOLD = "NotoSans-Bold.ttf",
    SERIF = "NotoSerif-Regular.ttf",
    SERIF_BOLD = "NotoSerif-Bold.ttf",
}

local function grey(v) return Blitbuffer.Color8(v) end
Draw.C = {
    white = grey(0xFF), black = grey(0x00), ink = grey(0x11), c33 = grey(0x33),
    c55 = grey(0x55), c88 = grey(0x88), c99 = grey(0x99), cbb = grey(0xBB),
    ccc = grey(0xCC), cdd = grey(0xDD), cee = grey(0xEE),
}
local C = Draw.C

--- Mixes the helpers into a widget. Call from the widget's init().
function Draw.setup(widget)
    widget.W, widget.H = Screen:getWidth(), Screen:getHeight()
    widget.S = math.min(widget.W / DESIGN_W, widget.H / DESIGN_H)
    -- Font:getFace() multiplies by Screen:scaleBySize(); undo that so we get real pixels
    widget.font_unscale = 100 / Screen:scaleBySize(100)
    widget._faces = {}
    widget._icons = {}
    widget.hits = {}
    for k, v in pairs(Draw.methods) do
        widget[k] = v
    end
end

Draw.methods = {}
local M = Draw.methods

function M:px(v)
    return math.floor(v * self.S + 0.5)
end

--- Line width that stays at least 1 px
function M:lw(v)
    return math.max(1, math.floor(v * self.S + 0.5))
end

function M:face(name, size_px)
    local key = name .. size_px
    if not self._faces[key] then
        local size = math.max(4, size_px * self.S * self.font_unscale)
        self._faces[key] = Font:getFace(name, size) or Font:getFace("cfont", size)
    end
    return self._faces[key]
end

function M:icon(name, w, h)
    local key = name .. "_" .. w .. "x" .. (h or w)
    if not self._icons[key] then
        self._icons[key] = IconWidget:new{
            file = ICON_DIR .. name .. ".svg",
            width = self:px(w),
            height = self:px(h or w),
            alpha = true,
        }
    end
    return self._icons[key]
end

--- Paints an icon centred in a box
function M:iconIn(bb, name, size, x, y, w, h)
    local icon = self:icon(name, size)
    local sz = icon:getSize()
    icon:paintTo(bb, x + math.floor((w - sz.w) / 2), y + math.floor((h - sz.h) / 2))
end

function M:freeIcons()
    for _, icon in pairs(self._icons) do icon:free() end
    self._icons = {}
end

function M:addHit(x, y, w, h, tap, opts)
    local hit = { x = x, y = y, w = w, h = h, tap = tap }
    if opts then for k, v in pairs(opts) do hit[k] = v end end
    table.insert(self.hits, hit)
    return hit
end

function M:findHit(pos)
    for i = #self.hits, 1, -1 do
        local h = self.hits[i]
        if pos.x >= h.x and pos.x < h.x + h.w and pos.y >= h.y and pos.y < h.y + h.h then
            return h
        end
    end
end

--- Draws text. opts: face, color, max_width, align ("left"|"center"|"right"),
--- x, y (top), box_w (for align), box_h (vertical centring).
--- Returns width, height of the drawn text.
function M:text(bb, str, opts)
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
    if opts.box_h then
        y = y + math.floor((opts.box_h - size.h) / 2)
    end
    tw:paintTo(bb, x, y)
    tw:free()
    return size.w, size.h
end

function M:measure(str, face)
    local tw = TextWidget:new{ text = str, face = face, padding = 0 }
    local size = tw:getSize()
    tw:free()
    return size.w, size.h
end

--- Outlined (or filled) square-cornered button with a centred label
function M:button(bb, x, y, w, h, label, opts)
    opts = opts or {}
    local line = self:lw(3)
    if opts.filled then
        bb:paintRect(x, y, w, h, C.black)
    else
        bb:paintRect(x, y, w, h, C.white)
        bb:paintBorder(x, y, w, h, line, opts.disabled and C.cbb or C.black)
    end
    local color = opts.filled and C.white or (opts.disabled and C.c99 or C.ink)
    self:text(bb, label, { face = opts.face or self:face(Draw.SANS_BOLD, 19), color = color,
        x = x, y = y, box_w = w, box_h = h, align = "center", max_width = w - 2 * self:px(8) })
end

--- Black status bar: device name, clock, Wi-Fi, battery (same as the home screen)
function M:paintStatusBar(bb, y0, h)
    bb:paintRect(0, y0, self.W, h, C.black)
    local face = self:face(Draw.SANS_BOLD, 18)
    local pad = self:px(18)
    local name = G_reader_settings:readSetting("kindlehome_device_name") or _("My Kindle")
    self:text(bb, name, { face = face, color = C.white, x = pad, y = y0, box_h = h,
        max_width = math.floor(self.W / 2) - pad - self:px(60) })
    local twelve = G_reader_settings:isTrue("twelve_hour_clock")
    local clock
    local ok, datetime = pcall(require, "datetime")
    if ok and datetime.secondsToHour then
        clock = datetime.secondsToHour(os.time(), twelve)
    else
        clock = os.date(twelve and "%I:%M %p" or "%H:%M"):gsub("^0", "")
    end
    self:text(bb, clock, { face = face, color = C.white, x = 0, y = y0, box_w = self.W, box_h = h, align = "center" })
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
        local bx, by = right - body_w - nub_w, y0 + math.floor((h - bh) / 2)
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
            local cx, cy = bx + math.floor(body_w / 2), by + math.floor(bh / 2)
            local arm, t = self:px(4), self:lw(2)
            bb:paintRect(cx - arm, cy - math.floor(t / 2), 2 * arm, t, C.black)
            bb:paintRect(cx - math.floor(t / 2), cy - arm, t, 2 * arm, C.black)
        end
        local label = cap .. "%"
        local tw = self:measure(label, face)
        right = bx - self:px(8) - tw
        self:text(bb, label, { face = face, color = C.white, x = right, y = y0, box_h = h })
        right = right - self:px(18)
    end
    -- NetworkMgr keeps the Wi-Fi state up to date on network events: read that
    -- instead of asking the system again on every paint
    local NetworkMgr = require("ui/network/manager")
    if NetworkMgr.is_wifi_on then
        local connected = NetworkMgr.is_connected
        local icon = self:icon(connected and "wifi" or "wifi_off", 25, 20)
        local isz = icon:getSize()
        icon:paintTo(bb, right - isz.w, y0 + math.floor((h - isz.h) / 2))
    end
end

return Draw
