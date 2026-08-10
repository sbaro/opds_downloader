--[[--
Recursive OPDS catalog crawler.

Walks an OPDS catalog starting from one feed URL and produces a flat, ordered
*download plan*: one entry per book, each with the acquisition URL it should be
fetched from and the local path it should be written to.

This module deliberately has **no** KOReader dependencies. Everything it needs
from the outside world is injected through `deps`, which keeps the traversal
logic testable offline against saved feed fixtures (see spec/).

    local Crawler = require("opdsdl_crawler")
    local crawler = Crawler:new{
        fetch       = function(url) return browser:genItemTableFromURL(url) end,
        getFiletype = function(link) return browser.getFiletype(link) end,
        sanitize    = function(name) return util.replaceAllInvalidChars(name) end,
    }
    local plan, stats = crawler:scan(start_url, { max_depth = 3 })

`fetch` must return an item table in the shape the OPDS browser builds:
entries carrying `acquisitions` / `url` / `title` / `author`, plus a `hrefs`
table whose `next` key, when present, points at the following page of the feed.
It may return nil or an empty table on a network failure; the crawler treats
that as "nothing here" and keeps going rather than aborting the whole run.
--]]

local Crawler = {}

-- A single scan can touch a lot of feeds; these keep a mistyped catalog URL or
-- a self-referential feed from turning into an unbounded crawl.
local DEFAULT_MAX_DEPTH = 3
local DEFAULT_MAX_BOOKS = 500
local DEFAULT_MAX_PAGES = 200

function Crawler:new(o)
    o = o or {}
    setmetatable(o, self)
    self.__index = self
    return o
end

--- Picks the acquisition link to download for one entry.
-- With `filetypes` set, the earlier a type appears in that list the more it is
-- preferred, so a caller asking for {"epub", "pdf"} gets the EPUB from an entry
-- offering both. Without it, the first link of any supported type wins.
-- Returns link, filetype (or nil when the entry offers nothing usable).
function Crawler:pickAcquisition(entry, filetypes)
    local best_link, best_filetype, best_rank

    for _, link in ipairs(entry.acquisitions or {}) do
        -- "borrow" entries carry no href, and page-stream entries (count) are
        -- meant for streaming rather than downloading; skip both.
        if link.href and not link.count and link.type ~= "borrow" then
            local filetype = self.getFiletype(link)
            if filetype then
                filetype = filetype:lower()
                if not filetypes then
                    return link, filetype -- no preference, first supported wins
                end
                for rank, wanted in ipairs(filetypes) do
                    if filetype == wanted:lower() then
                        if not best_rank or rank < best_rank then
                            best_link, best_filetype, best_rank = link, filetype, rank
                        end
                        break
                    end
                end
            end
        end
    end

    return best_link, best_filetype
end

--- Builds the local filename for an entry, mirroring the built-in plugin's
-- "Author - Title.ext" convention. `raw_names` keeps the server's own filename
-- instead, which the caller resolves later from the download headers.
function Crawler:buildFilename(entry, filetype, raw_names)
    if raw_names then return nil end
    local name = entry.title or entry.text or "Unknown"
    if entry.author then
        name = entry.author .. " - " .. name
    end
    return self.sanitize(name) .. "." .. filetype:lower()
end

--- Walks a catalog and returns the download plan.
--
-- opts:
--   max_depth    how many levels of subcatalog to descend; 0 = current feed
--                only (default 3)
--   max_books    stop after this many books (default 500)
--   max_pages    stop after this many feed requests (default 200)
--   filetypes    ordered list of preferred extensions, e.g. {"epub", "pdf"}
--   mirror       recreate the catalog hierarchy as local subfolders (default true)
--   raw_names    keep server-side filenames instead of "Author - Title.ext"
--   on_progress  function(stats) called after each feed; return false to stop
--
-- Returns plan, stats. Each plan entry is:
--   { url, filename, subpath, title, author, filetype }
-- where `subpath` is the "" -> "Fiction/Sci-Fi" style relative folder the file
-- belongs in, and `filename` may be nil when raw_names is set.
function Crawler:scan(start_url, opts)
    opts = opts or {}
    local max_depth = opts.max_depth or DEFAULT_MAX_DEPTH
    local max_books = opts.max_books or DEFAULT_MAX_BOOKS
    local max_pages = opts.max_pages or DEFAULT_MAX_PAGES
    local mirror = opts.mirror ~= false

    local plan = {}
    local stats = {
        pages = 0,        -- feeds fetched
        books = 0,        -- books added to the plan
        catalogs = 0,     -- subcatalogs descended into
        skipped = 0,      -- entries with no acquisition of a wanted type
        duplicates = 0,   -- entries whose URL we had already planned
        truncated = nil,  -- set to "books"/"pages"/"depth" when a limit bit
        cancelled = nil,  -- set when on_progress asked us to stop
    }

    -- Guards against cycles: OPDS feeds cross-link freely, and a "next" link
    -- that points back at the current page is a real thing in the wild.
    local visited_feeds = {}
    local planned_urls = {}

    -- Explicit stack instead of recursion: depth is user-configurable and a
    -- deep catalog should never risk blowing the Lua C stack.
    local stack = { { url = start_url, depth = 0, subpath = "" } }

    while #stack > 0 do
        local node = table.remove(stack)

        -- Each entry on the stack is the *first* page of a folder; pagination
        -- is followed inline so that every page of one folder shares a subpath.
        local page_url = node.url
        while page_url do
            if visited_feeds[page_url] then break end
            visited_feeds[page_url] = true

            if stats.pages >= max_pages then
                stats.truncated = stats.truncated or "pages"
                break
            end

            local item_table = self.fetch(page_url)
            stats.pages = stats.pages + 1
            if not item_table then break end

            -- Deeper levels are pushed after this folder's own pages are read,
            -- so the plan comes out in a natural top-down order.
            local children = {}

            for _, entry in ipairs(item_table) do
                if entry.acquisitions and #entry.acquisitions > 0 then
                    local link, filetype = self:pickAcquisition(entry, opts.filetypes)
                    if not link then
                        stats.skipped = stats.skipped + 1
                    elseif planned_urls[link.href] then
                        stats.duplicates = stats.duplicates + 1
                    elseif stats.books >= max_books then
                        stats.truncated = stats.truncated or "books"
                    else
                        planned_urls[link.href] = true
                        stats.books = stats.books + 1
                        table.insert(plan, {
                            url      = link.href,
                            filename = self:buildFilename(entry, filetype, opts.raw_names),
                            subpath  = node.subpath,
                            title    = entry.title or entry.text,
                            author   = entry.author,
                            filetype = filetype,
                        })
                    end
                elseif entry.url and not entry.searchable then
                    -- A navigation entry: a subcatalog / category / series.
                    if node.depth < max_depth then
                        local folder = mirror and entry.title and self.sanitize(entry.title) or nil
                        table.insert(children, {
                            url    = entry.url,
                            depth  = node.depth + 1,
                            subpath = folder and (node.subpath == "" and folder
                                                  or node.subpath .. "/" .. folder)
                                      or node.subpath,
                        })
                    else
                        stats.truncated = stats.truncated or "depth"
                    end
                end
            end

            for i = #children, 1, -1 do
                stats.catalogs = stats.catalogs + 1
                table.insert(stack, children[i])
            end

            if opts.on_progress and opts.on_progress(stats) == false then
                stats.cancelled = true
                return plan, stats
            end

            if stats.truncated == "books" then
                return plan, stats
            end

            page_url = item_table.hrefs and item_table.hrefs.next or nil
        end
    end

    return plan, stats
end

return Crawler
