--[[-- Specs for the recursive catalog crawler. --]]

local H = require("spec.helper")
local Crawler = require("opdsdl_crawler")

local function crawler(feeds)
    local deps = H.fakeDeps(feeds)
    local c = Crawler:new{
        fetch = deps.fetch,
        getFiletype = deps.getFiletype,
        sanitize = deps.sanitize,
    }
    return c, deps
end

local epub = function(href) return { { href = href, type = "application/epub+zip" } } end

io.write("crawler_spec\n")

H.test("collects every book in a flat feed", function()
    local c = crawler{
        ["/root"] = {
            H.book("Dune", "Herbert", epub("/d.epub")),
            H.book("Emma", "Austen", epub("/e.epub")),
        },
    }
    local plan, stats = c:scan("/root")
    H.eq(stats.books, 2, "books")
    H.eq(stats.pages, 1, "pages")
    H.planEq(plan, { "Herbert - Dune.epub", "Austen - Emma.epub" })
end)

H.test("follows rel=next to the end of a paginated feed", function()
    local c = crawler{
        ["/p1"] = { H.book("A", nil, epub("/a.epub")), hrefs = { next = "/p2" } },
        ["/p2"] = { H.book("B", nil, epub("/b.epub")), hrefs = { next = "/p3" } },
        ["/p3"] = { H.book("C", nil, epub("/c.epub")) },
    }
    local plan, stats = c:scan("/p1")
    H.eq(stats.pages, 3, "pages")
    H.planEq(plan, { "A.epub", "B.epub", "C.epub" })
end)

H.test("descends into subcatalogs and mirrors them as folders", function()
    local c = crawler{
        ["/root"] = { H.catalog("Fiction", "/fic"), H.catalog("Sci-Fi", "/sf") },
        ["/fic"]  = { H.book("Emma", "Austen", epub("/e.epub")) },
        ["/sf"]   = { H.book("Dune", "Herbert", epub("/d.epub")) },
    }
    local plan, stats = c:scan("/root")
    H.eq(stats.catalogs, 2, "catalogs")
    H.planEq(plan, { "Fiction/Austen - Emma.epub", "Sci-Fi/Herbert - Dune.epub" })
end)

H.test("nests subpaths for deep hierarchies", function()
    local c = crawler{
        ["/root"] = { H.catalog("Fiction", "/fic") },
        ["/fic"]  = { H.catalog("Sci-Fi", "/sf") },
        ["/sf"]   = { H.book("Dune", "Herbert", epub("/d.epub")) },
    }
    local plan = c:scan("/root", { max_depth = 3 })
    H.planEq(plan, { "Fiction/Sci-Fi/Herbert - Dune.epub" })
end)

H.test("max_depth=0 stays in the starting feed", function()
    local c = crawler{
        ["/root"] = { H.book("Top", nil, epub("/t.epub")), H.catalog("Fiction", "/fic") },
        ["/fic"]  = { H.book("Emma", "Austen", epub("/e.epub")) },
    }
    local plan, stats = c:scan("/root", { max_depth = 0 })
    H.eq(stats.truncated, "depth", "truncated")
    H.planEq(plan, { "Top.epub" })
end)

H.test("mirror=false flattens everything into one folder", function()
    local c = crawler{
        ["/root"] = { H.catalog("Fiction", "/fic") },
        ["/fic"]  = { H.book("Emma", "Austen", epub("/e.epub")) },
    }
    local plan = c:scan("/root", { mirror = false })
    H.planEq(plan, { "Austen - Emma.epub" })
end)

H.test("terminates on a self-referential next link", function()
    local c = crawler{
        ["/loop"] = { H.book("A", nil, epub("/a.epub")), hrefs = { next = "/loop" } },
    }
    local plan, stats = c:scan("/loop")
    H.eq(stats.pages, 1, "pages")
    H.eq(#plan, 1, "plan size")
end)

H.test("terminates when subcatalogs form a cycle", function()
    local c = crawler{
        ["/a"] = { H.catalog("B", "/b") },
        ["/b"] = { H.catalog("A", "/a"), H.book("Dune", nil, epub("/d.epub")) },
    }
    local plan, stats = c:scan("/a", { max_depth = 10 })
    H.eq(#plan, 1, "plan size")
    H.truthy(stats.pages <= 3, "pages bounded, got " .. stats.pages)
end)

H.test("plans a repeated acquisition URL only once", function()
    local c = crawler{
        ["/root"] = { H.catalog("New", "/new"), H.catalog("All", "/all") },
        ["/new"]  = { H.book("Dune", "Herbert", epub("/d.epub")) },
        ["/all"]  = { H.book("Dune", "Herbert", epub("/d.epub")) },
    }
    local plan, stats = c:scan("/root")
    H.eq(stats.duplicates, 1, "duplicates")
    H.eq(#plan, 1, "plan size")
end)

H.test("honours the filetype preference order", function()
    local links = {
        { href = "/b.pdf",  type = "application/pdf" },
        { href = "/b.epub", type = "application/epub+zip" },
    }
    local c = crawler{ ["/root"] = { H.book("Dune", nil, links) } }

    local plan = c:scan("/root", { filetypes = { "epub", "pdf" } })
    H.planEq(plan, { "Dune.epub" })

    local c2 = crawler{ ["/root"] = { H.book("Dune", nil, links) } }
    local plan2 = c2:scan("/root", { filetypes = { "pdf", "epub" } })
    H.planEq(plan2, { "Dune.pdf" })
end)

H.test("skips entries offering no wanted filetype", function()
    local c = crawler{
        ["/root"] = {
            H.book("OnlyPdf", nil, { { href = "/b.pdf", type = "application/pdf" } }),
            H.book("HasEpub", nil, epub("/g.epub")),
        },
    }
    local plan, stats = c:scan("/root", { filetypes = { "epub" } })
    H.eq(stats.skipped, 1, "skipped")
    H.planEq(plan, { "HasEpub.epub" })
end)

H.test("ignores borrow-only and page-stream entries", function()
    local c = crawler{
        ["/root"] = {
            H.book("Borrowed", nil, { { type = "borrow" } }),
            H.book("Streamed", nil, { { href = "/s", type = "image/jpeg", count = 120 } }),
            H.book("Real", nil, epub("/r.epub")),
        },
    }
    local plan, stats = c:scan("/root")
    H.eq(stats.skipped, 2, "skipped")
    H.planEq(plan, { "Real.epub" })
end)

H.test("stops at max_books and reports truncation", function()
    local entries = {}
    for i = 1, 10 do
        entries[i] = H.book("Book" .. i, nil, epub("/b" .. i .. ".epub"))
    end
    local c = crawler{ ["/root"] = entries }
    local plan, stats = c:scan("/root", { max_books = 3 })
    H.eq(#plan, 3, "plan size")
    H.eq(stats.truncated, "books", "truncated")
end)

H.test("survives a feed that fails to fetch", function()
    local c = crawler{
        ["/root"] = { H.catalog("Broken", "/broken"), H.catalog("Good", "/good") },
        -- "/broken" intentionally absent: fetch returns nil, as on a network error
        ["/good"] = { H.book("Dune", nil, epub("/d.epub")) },
    }
    local plan = c:scan("/root")
    H.planEq(plan, { "Good/Dune.epub" })
end)

H.test("stops when on_progress returns false", function()
    local c = crawler{
        ["/p1"] = { H.book("A", nil, epub("/a.epub")), hrefs = { next = "/p2" } },
        ["/p2"] = { H.book("B", nil, epub("/b.epub")) },
    }
    local plan, stats = c:scan("/p1", { on_progress = function() return false end })
    H.truthy(stats.cancelled, "cancelled")
    H.eq(#plan, 1, "plan size")
end)

H.test("sanitizes titles that would break a path", function()
    local c = crawler{
        ["/root"] = { H.catalog("Sci-Fi / Fantasy", "/sf") },
        ["/sf"]   = { H.book("What: A Story?", "A/B", epub("/w.epub")) },
    }
    local plan = c:scan("/root")
    H.planEq(plan, { "Sci-Fi _ Fantasy/A_B - What_ A Story_.epub" })
end)

H.test("raw_names leaves the filename for the download step to resolve", function()
    local c = crawler{ ["/root"] = { H.book("Dune", "Herbert", epub("/d.epub")) } }
    local plan = c:scan("/root", { raw_names = true })
    H.falsy(plan[1].filename, "filename")
    H.eq(plan[1].url, "/d.epub", "url")
end)

H.report("crawler_spec")
