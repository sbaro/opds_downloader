# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A third-party KOReader plugin (Lua, LuaJIT) that adds bulk downloading of a
whole OPDS category to KOReader. It is a **fork** of KOReader's built-in
`plugins/opds.koplugin`, not a from-scratch client.

## Commands

```sh
tools/run_tests.sh                  # all specs
lua spec/crawler_spec.lua           # a single spec file
tools/check_syntax.sh               # byte-compile every plugin file
tools/install.sh <koreader-dir>     # deploy to a device
```

There is no linter and no KOReader build here. `check_syntax.sh` matters more
than it looks: `PluginLoader:_load` wraps loading in `pcall` and only *logs* a
warning, so a plugin with a syntax error silently fails to appear in KOReader
rather than erroring visibly.

## Reference checkout

`.koreader-src/` is a gitignored sparse shallow clone of koreader/koreader,
kept as an API reference. Grep it before assuming any KOReader API — the
frontend has no published stable API and changes between releases. To widen it:

```sh
git -C .koreader-src sparse-checkout add '/frontend/ui/widget/foo.lua'
```

## Architecture

Three layers, deliberately separated by testability:

- **`main.lua`** — the plugin object (a `WidgetContainer`). Owns settings and
  the menu entry; opens the browser.
- **`opdsdl_browser.lua`** — forked upstream `Menu` subclass. All UI, network
  fetching, feed→item-table conversion, and downloading. ~2100 lines, mostly
  upstream code.
- **`opdsdl_crawler.lua`** — new, and the only interesting new logic. Pure
  traversal: walks feeds, follows pagination, recurses into subcatalogs, emits
  a flat download plan. **Zero KOReader imports** — `fetch`, `getFiletype` and
  `sanitize` are injected — which is what lets `spec/` run under plain `lua`.

Keep it that way. New crawl/planning logic belongs in the crawler with a spec;
only glue belongs in the browser.

### Module names must be globally unique

`pluginloader.lua:284-286` appends *every* plugin directory to one shared
`package.path`, and `require` shares one `package.loaded` cache process-wide.
The built-in `opds` plugin loads before external plugins, so if a file here
were named `opdsbrowser.lua`, `require("opdsbrowser")` would silently return
**upstream's** module instead of ours. Hence the `opdsdl_` prefix on every
module. Never add a file whose basename could collide with another plugin's.

The same applies to anything else registered globally — plugin `name`,
settings file, Dispatcher action, event name, menu key — all are
`opdsdownloader`/`opdsdl_*` so both plugins can coexist.

The menu key must also be registered in `ui/elements/filemanager_menu_order`,
or `MenuSorter` treats it as an orphan and displays it prefixed with "NEW: ".
The generic helper `ui/plugin/insert_menu` appends to "More tools", but the
built-in OPDS catalog lives at the end of the `search` group, so `main.lua`
splices `opds_downloader` in directly after `opds` to keep the two together.
That mutates a shared singleton table, so the splice is idempotent and falls
back to `insert_menu` if upstream ever moves or renames the `opds` key.

### Subprocess constraints

Scanning and downloading run inside `Trapper:dismissableRunInSubprocess`, which
forks and SIGKILLs the child if the user taps to cancel. Two consequences that
drive real code:

- **The child must not touch the UI.** `self.bulk_quiet` guards every
  `UIManager:show` on the fetch and download paths. Set it around any new
  subprocess work.
- **Only the return value survives**, serialized by LuaJIT's `buffer.encode`,
  so it must be plain tables/strings/numbers — no functions or userdata.
  Nothing the child writes to `self` propagates back.

`self.bulk_scan` is the separate "we are crawling" flag: it also skips
per-feed search-template resolution and the `CatalogCache` HEAD request, both
pointless during a crawl (the cache dies with the subprocess) and each worth
one HTTP request per feed.

Because a killed child cannot report how far it got, `runBulkDownload` drives
the loop from the parent and forks **once per book**. That is what makes
per-file progress and exact tallies possible; a single subprocess for the whole
batch would be cheaper but could only report success or nothing. Download paths
are therefore resolved in the parent, so an interrupted transfer leaves a path
we can delete before retrying — otherwise `skip_existing` would mistake the
truncated stub for a finished book.

`updateBulkProgress` repaints the progress InfoMessage in place, padded to the
tallest text seen so far, refreshing only its own rectangle. Recreating the
widget per book would force a full e-ink refresh each time. It reaches into
InfoMessage internals (the idiom is copied from coverbrowser's
`bookinfomanager`), so it runs under `pcall` and latches
`state.plain_repaint` to fall back to plain repaints if those internals ever
move.

### Divergences from upstream

When merging upstream changes, these are the intentional edits inside otherwise
untouched forked code:

- `fetchFeed`, `genItemTableFromURL`, `downloadFile` — `bulk_quiet` guards.
- `genItemTableFromCatalog` — search/facet block also skipped when `bulk_scan`.
- `parseFeed` — early return during `bulk_scan`; tail extracted to `decodeFeed`.
- `updateCatalog` — always installs the `appbar.menu` button. Upstream falls
  back to a bare "add subcatalog" plus icon when a catalog has no facets or
  search, which would make "Download whole catalog" unreachable there.
- `showCatalogMenu`, `onMenuHold` — entry points to the bulk dialog.
- A self-contained bulk-download section sits between `downloadFile` and
  `onMenuSelect`.

## Feed shape

`genItemTableFromURL` returns an array of entries plus an `hrefs` table.
An entry is a **book** if `acquisitions` is non-empty, otherwise a
**subcatalog** if it has `url` — the crawler follows the same rule as
`onMenuSelect` so browsing and crawling agree. `hrefs.next` drives pagination
and is populated for both OPDS 1.x and 2.0.

Feeds in the wild are messy: cycles, self-referential `next` links, entries
offering only `borrow` or page-stream links, the same book in several
categories. The crawler handles each of these and `spec/crawler_spec.lua` pins
that behaviour — check there before "fixing" a guard that looks redundant.

## Testing reality

Specs cover the crawler against synthetic item tables. XML parsing is upstream's
unmodified `opdsdl_parser.lua` and is *not* covered here — it needs `luxl` and
FFI, which only exist in a built KOReader. Anything touching widgets, network,
or the filesystem is likewise only verifiable on a device.
