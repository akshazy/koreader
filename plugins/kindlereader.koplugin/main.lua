--[[--
Kindle-style reader menus.

Replaces KOReader's own top menu and bottom settings panel on the reading
screen with the two screens from the greyscale mockup:

* swipe down from the top (or tap the top of the page): the reader toolbar
  (status bar, Home/Back/Light/Store/Search/Menu, Aa/Go To/Night/Share/Bookmark)
* swipe up from the bottom (or tap the bottom of the page): the page navigator
  (page preview card, slider, chapter buttons)

KOReader's full menu stays one tap away: toolbar › Menu › KOReader menu, and
Aa › All reading settings opens KOReader's bottom settings panel.
It can be switched off in that menu (Settings tab, Kindle-style reader menus).

@module koplugin.KindleReader
]]

local Dispatcher = require("dispatcher")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local _ = require("gettext")

local KindleReader = WidgetContainer:extend{
    name = "kindlereader",
    is_doc_only = true,
}

local function isEnabled()
    return G_reader_settings:nilOrTrue("kindlereader_enabled")
end

function KindleReader:init()
    self:onDispatcherRegisterActions()
    if self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end
    self:hookMenus()
end

--[[
ReaderMenu and ReaderConfig register the top and bottom touch zones with
handlers that call their own onTapShow*/onSwipeShow* methods. Setting these
methods on the two instances sends those taps and swipes here instead, while
every other way to reach KOReader's menus (ShowMenu / ShowConfigMenu events,
keys, gestures you set up yourself) keeps working.
]]
function KindleReader:hookMenus()
    local menu, config = self.ui.menu, self.ui.config
    local plugin = self
    if menu then
        menu.onTapShowMenu = function(this, ges)
            if not isEnabled() then return getmetatable(this).__index.onTapShowMenu(this, ges) end
            if this.activation_menu ~= "swipe" then
                plugin:showToolbar()
                return true
            end
        end
        menu.onSwipeShowMenu = function(this, ges)
            if not isEnabled() then return getmetatable(this).__index.onSwipeShowMenu(this, ges) end
            if this.activation_menu ~= "tap" and ges.direction == "south" then
                plugin:showToolbar()
                plugin.ui:handleEvent(Event:new("HandledAsSwipe")) -- cancel any pan scroll made
                return true
            end
        end
    end
    if config then
        config.onTapShowConfigMenu = function(this)
            if not isEnabled() then return getmetatable(this).__index.onTapShowConfigMenu(this) end
            if this.activation_menu ~= "swipe" then
                plugin:showNavigator()
                return true
            end
        end
        config.onSwipeShowConfigMenu = function(this, ges)
            if not isEnabled() then return getmetatable(this).__index.onSwipeShowConfigMenu(this, ges) end
            if this.activation_menu ~= "tap" and ges.direction == "north" then
                plugin:showNavigator()
                plugin.ui:handleEvent(Event:new("HandledAsSwipe"))
                return true
            end
        end
    end
end

function KindleReader:onDispatcherRegisterActions()
    Dispatcher:registerAction("kindlereader_toolbar", {
        category = "none", event = "ShowKindleToolbar", title = _("Kindle reader toolbar"), reader = true,
    })
    Dispatcher:registerAction("kindlereader_navigator", {
        category = "none", event = "ShowKindleNavigator", title = _("Kindle page navigator"), reader = true,
    })
end

function KindleReader:closeAll()
    if self.toolbar then self.toolbar:close() end
    if self.navigator then self.navigator:close() end
end

function KindleReader:showToolbar()
    if self.toolbar then return end
    self:closeAll()
    local ok, Toolbar = pcall(require, "kindlereader_toolbar")
    if not ok then
        logger.err("KindleReader: cannot load toolbar:", Toolbar)
        return
    end
    local ok2, toolbar = pcall(Toolbar.new, Toolbar, { ui = self.ui, plugin = self })
    if not ok2 then
        logger.err("KindleReader: cannot build toolbar:", toolbar)
        return
    end
    self.toolbar = toolbar
    UIManager:show(toolbar)
end

function KindleReader:showNavigator()
    if self.navigator then return end
    self:closeAll()
    local ok, Navigator = pcall(require, "kindlereader_nav")
    if not ok then
        logger.err("KindleReader: cannot load navigator:", Navigator)
        return
    end
    local ok2, nav = pcall(Navigator.new, Navigator, { ui = self.ui, plugin = self })
    if not ok2 then
        logger.err("KindleReader: cannot build navigator:", nav)
        return
    end
    self.navigator = nav
    UIManager:show(nav)
end

--- KOReader's own top menu (from toolbar › Menu)
function KindleReader:showKOReaderMenu()
    self:closeAll()
    if self.ui.menu then self.ui.menu:onShowMenu() end
end

--- KOReader's own bottom settings panel (from Aa › All reading settings)
function KindleReader:showConfigMenu()
    self:closeAll()
    self.ui:handleEvent(Event:new("ShowConfigMenu"))
end

function KindleReader:onShowKindleToolbar()
    self:showToolbar()
    return true
end

function KindleReader:onShowKindleNavigator()
    self:showNavigator()
    return true
end

function KindleReader:addToMainMenu(menu_items)
    menu_items.kindlereader = {
        text = _("Kindle-style reader menus"),
        sorting_hint = "screen",
        checked_func = isEnabled,
        callback = function()
            G_reader_settings:saveSetting("kindlereader_enabled", not isEnabled())
        end,
        help_text = _([[Swipe down from the top of the page for the Kindle-style toolbar, and up from the bottom for the page navigator, instead of KOReader's menus.

KOReader's menu stays available from the toolbar: Menu › KOReader menu.]]),
    }
end

function KindleReader:onCloseDocument()
    self:closeAll()
end

return KindleReader
