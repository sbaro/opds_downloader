--[[--
Minimal dependency-free test helper.

KOReader's own test suite needs a full built emulator; these specs deliberately
run under plain lua/luajit so the crawl logic can be exercised on any machine.
--]]

-- Make the plugin's modules requireable from the spec files.
local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
package.path = here .. "../opdsdownloader.koplugin/?.lua;" .. package.path

local H = {
    passed = 0,
    failed = 0,
    current = nil,
}

function H.test(name, fn)
    H.current = name
    local ok, err = pcall(fn)
    if ok then
        H.passed = H.passed + 1
        io.write("  ok   ", name, "\n")
    else
        H.failed = H.failed + 1
        io.write("  FAIL ", name, "\n         ", tostring(err), "\n")
    end
end

local function fail(msg)
    error(msg, 3)
end

function H.eq(actual, expected, what)
    if actual ~= expected then
        fail(string.format("%s: expected %s, got %s",
            what or "value", tostring(expected), tostring(actual)))
    end
end

function H.truthy(value, what)
    if not value then
        fail((what or "value") .. ": expected truthy, got " .. tostring(value))
    end
end

function H.falsy(value, what)
    if value then
        fail((what or "value") .. ": expected falsy, got " .. tostring(value))
    end
end

--- Asserts a plan matches an expected list of "subpath/filename" strings, in order.
function H.planEq(plan, expected)
    local actual = {}
    for i, item in ipairs(plan) do
        actual[i] = (item.subpath ~= "" and item.subpath .. "/" or "") ..
                    (item.filename or "<server>")
    end
    local a, e = table.concat(actual, "\n  "), table.concat(expected, "\n  ")
    if a ~= e then
        fail("plan mismatch:\n  expected:\n  " .. e .. "\n  actual:\n  " .. a)
    end
end

function H.report(suite)
    io.write(string.format("\n%s: %d passed, %d failed\n", suite, H.passed, H.failed))
    if H.failed > 0 then os.exit(1) end
end

--- Builds the deps a Crawler needs, backed by a fixed url -> item_table map.
-- Also records the fetch order so pagination/traversal can be asserted.
function H.fakeDeps(feeds)
    local fetched = {}
    return {
        fetched = fetched,
        fetch = function(url)
            table.insert(fetched, url)
            return feeds[url]
        end,
        -- Mirrors OPDSBrowser.getFiletype closely enough: extension from the
        -- href, else derived from the MIME type.
        getFiletype = function(link)
            local mimes = {
                ["application/epub+zip"] = "epub",
                ["application/pdf"] = "pdf",
                ["application/x-mobipocket-ebook"] = "mobi",
            }
            local ext = link.href and link.href:match("%.(%a+)$")
            local known = { epub = true, pdf = true, mobi = true, cbz = true }
            if ext and known[ext:lower()] then return ext end
            return mimes[link.type]
        end,
        sanitize = function(name)
            return (name:gsub("[/\\%z:%*%?\"<>|]", "_"))
        end,
    }
end

--- Shorthand for a book entry as genItemTableFromCatalog would build it.
function H.book(title, author, links)
    return { title = title, text = title, author = author, acquisitions = links }
end

--- Shorthand for a navigation (subcatalog) entry.
function H.catalog(title, url)
    return { title = title, text = title, url = url, acquisitions = {} }
end

return H
