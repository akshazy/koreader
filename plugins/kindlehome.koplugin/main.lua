--[[--
Kindle home screen plugin.

Shows a Kindle-style home screen (see homescreen.lua) on top of the file
browser every time the file browser opens: at start-up and when you close a
book. Menu > File browser hides it; the file browser's menu
(File browser settings > Kindle home screen) shows it again.

@module koplugin.KindleHome
]]

local Dispatcher = require("dispatcher")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local _ = require("gettext")

local KindleHome = WidgetContainer:extend{
    name = "kindlehome",
    is_doc_only = false,
}

local function isEnabled()
    return G_reader_settings:nilOrTrue("kindlehome_enabled")
end

function KindleHome:init()
    self:onDispatcherRegisterActions()
    -- Only in the file browser (the reader has its own UI)
    if not self.ui or self.ui.document or self.ui.name == "ReaderUI" then return end
    if self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end
    if isEnabled() then
        local show = function()
            -- next tick: the file browser itself is shown after its init
            UIManager:nextTick(function() self:showHome() end)
        end
        if self.ui.registerPostInitCallback and self.ui.postInitCallback then
            self.ui:registerPostInitCallback(show)
        else
            show()
        end
    end
end

function KindleHome:onDispatcherRegisterActions()
    Dispatcher:registerAction("kindlehome_show", {
        category = "none", event = "ShowKindleHome", title = _("Kindle home screen"), filemanager = true,
    })
end

function KindleHome:showHome()
    if self.home or self.closed then return end
    local ok, HomeScreen = pcall(require, "homescreen")
    if not ok then
        logger.err("KindleHome: cannot load home screen:", HomeScreen)
        return
    end
    local ok2, home = pcall(HomeScreen.new, HomeScreen, { ui = self.ui, plugin = self })
    if not ok2 then
        logger.err("KindleHome: cannot build home screen:", home)
        return
    end
    self.home = home
    UIManager:show(home, "full")
end

function KindleHome:onShowKindleHome()
    self:showHome()
    return true
end

function KindleHome:addToMainMenu(menu_items)
    menu_items.kindlehome = {
        text = _("Kindle home screen"),
        sorting_hint = "filemanager_settings",
        sub_item_table = {
            {
                text = _("Show home screen now"),
                callback = function(touchmenu_instance)
                    if touchmenu_instance then touchmenu_instance:closeMenu() end
                    self:showHome()
                end,
            },
            {
                text = _("Open home screen with the file browser"),
                checked_func = isEnabled,
                callback = function()
                    G_reader_settings:saveSetting("kindlehome_enabled", not isEnabled())
                end,
                separator = true,
            },
        },
    }
end

function KindleHome:onCloseWidget()
    -- the file browser is closing (e.g. a book is opening): close the home screen too
    self.closed = true
    if self.home then
        local home = self.home
        self.home = nil
        UIManager:close(home)
    end
end

return KindleHome
