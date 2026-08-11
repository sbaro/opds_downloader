local BD = require("ui/bidi")
local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local Dispatcher = require("dispatcher")
local LuaSettings = require("luasettings")
local OPDSBrowser = require("opdsdl_browser")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template

-- Register our menu key, or MenuSorter treats it as an orphan and shows it
-- prefixed with "NEW: ". The generic way is insert_menu.add(), which appends to
-- "More tools" -- but the built-in OPDS catalog sits at the end of the search
-- tab, and we want to appear directly beneath it, so we splice ourselves in.
local function registerMenuEntry()
    local order = require("ui/elements/filemanager_menu_order")
    if order.search then
        for _, key in ipairs(order.search) do
            if key == "opds_downloader" then return end -- already registered
        end
        for i, key in ipairs(order.search) do
            if key == "opds" then
                table.insert(order.search, i + 1, "opds_downloader")
                return
            end
        end
    end
    -- Upstream moved or renamed that entry: fall back to "More tools" so the
    -- plugin stays reachable rather than vanishing into an orphan heading.
    require("ui/plugin/insert_menu").add("opds_downloader")
end
registerMenuEntry()

local OPDS = WidgetContainer:extend{
    -- Everything user-visible or globally registered (plugin name, settings file,
    -- dispatcher action, event name, menu key) must differ from the built-in
    -- "opds" plugin, so both can be installed side by side without clashing.
    name = "opdsdownloader",
    settings_file = DataStorage:getSettingsDir() .. "/opdsdownloader.lua",
    settings = nil,
    opds_settings = nil,
    servers = nil,
    downloads = nil,
    pending_syncs = nil,
    updated = nil,
    default_servers = {
        {
            title = "Project Gutenberg",
            url = "https://m.gutenberg.org/ebooks.opds/?format=opds",
        },
        {
            title = "Standard Ebooks",
            url = "https://standardebooks.org/feeds/opds",
        },
        {
            title = "ManyBooks",
            url = "http://manybooks.net/opds/index.php",
        },
        {
            title = "Internet Archive",
            url = "https://bookserver.archive.org/",
        },
        {
            title = "textos.info (Spanish)",
            url = "https://www.textos.info/catalogo.atom",
        },
        {
            title = "Gallica (French)",
            url = "https://gallica.bnf.fr/opds",
        },
    },
}

function OPDS:init()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
end

function OPDS:loadSettings()
    if self.settings then return end
    self.settings = LuaSettings:open(self.settings_file)
    if next(self.settings.data) == nil then
        self.updated = true -- first run, force flush
    end
    self.opds_settings = self.settings:readSetting("settings", {})
    self.servers = self.settings:readSetting("servers", self.default_servers)
    self.downloads = self.settings:readSetting("downloads", {})
    self.pending_syncs = self.settings:readSetting("pending_syncs", {})
end

function OPDS:onDispatcherRegisterActions()
    Dispatcher:registerAction("opdsdl_show_catalog",
        {category="none", event="ShowOPDSDownloader", title=_("OPDS downloader"), filemanager=true,}
    )
end

function OPDS:addToMainMenu(menu_items)
    if not self.ui.document then -- FileManager menu only
        menu_items.opds_downloader = {
            text = _("OPDS downloader"),
            callback = function()
                self:onShowOPDSDownloader()
            end,
        }
    end
end

function OPDS:onShowOPDSDownloader()
    self:loadSettings()
    self.opds_browser = OPDSBrowser:new{
        settings = self.opds_settings,
        servers = self.servers,
        downloads = self.downloads,
        pending_syncs = self.pending_syncs,
        title = _("OPDS downloader"),
        is_popout = false,
        is_borderless = true,
        title_bar_fm_style = true,
        _manager = self,
        file_downloaded_callback = function(file)
            self:showFileDownloadedDialog(file)
        end,
        close_callback = function()
            if self.opds_browser.download_list then
                self.opds_browser.download_list.close_callback()
            end
            UIManager:close(self.opds_browser)
            self.opds_browser = nil
            if self.last_downloaded_file then
                if self.ui.file_chooser then
                    local pathname = util.splitFilePathName(self.last_downloaded_file)
                    self.ui.file_chooser:changeToPath(pathname, self.last_downloaded_file)
                end
                self.last_downloaded_file = nil
            end
        end,
    }
    UIManager:show(self.opds_browser)
end

function OPDS:showFileDownloadedDialog(file)
    self.last_downloaded_file = file
    local confirm_box = ConfirmBox:new{
        text = T(_("File saved to:\n%1\nWould you like to read the downloaded book now?"), BD.filepath(file)),
        ok_text = _("Read now"),
        ok_callback = function()
            self.last_downloaded_file = nil
            self.opds_browser.close_callback()
            if self.ui.document then
                self.ui:switchDocument(file)
            else
                self.ui:openFile(file)
            end
        end,
    }
    -- As the InfoMessage "Downloading" is getting closed, show this ConfirmBox on the next UI tick to avoid e-Ink rendering congestion
    UIManager:nextTick(function()
        UIManager:show(confirm_box)
    end)
end

function OPDS:onFlushSettings()
    if self.updated then
        self.settings:flush()
        self.updated = nil
    end
end

return OPDS
