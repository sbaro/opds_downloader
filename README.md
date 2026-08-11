# OPDS downloader — a KOReader plugin

This is a simple fork of KOReader's OPDS plugin, enhanced to allow multiple 
downloads.

Browse an OPDS catalog and download **a whole category in one go**, following
pagination to the end and optionally descending into subcategories, recreating
the catalog's structure as local folders.

KOReader's built-in OPDS plugin can queue books one at a time, or sync the
newest entries from a server root — but it cannot take the category you are
currently looking at and fetch all of it. That is what this plugin adds.

## Install

Copy `opdsdownloader.koplugin/` into your KOReader `plugins/` folder:

```sh
tools/install.sh /Volumes/KOBOeReader/.adds/koreader
```

Restart KOReader, then enable it under
*Menu → Tools → More tools → Plugin management → OPDS downloader*.

It appears as **OPDS downloader** in the file manager's search tab (the
magnifying glass), directly below the built-in **OPDS catalog**. Both can be
installed at once; they keep separate catalog lists and settings. If you'd
rather use only this one, disable the built-in `opds` plugin in Plugin
management — this entry stays where it is either way.

## Use

Open a catalog and browse to the category you want. Then either:

- tap the **menu icon** (top left) → **Download whole catalog**, or
- **long-press** any category in the list to grab it without opening it.

You get a settings sheet first:

| Setting | Meaning |
| --- | --- |
| Subcatalog depth | How many levels to descend. `0` = only the feed you're viewing. |
| Maximum books | Hard stop, so a huge catalog can't run away. |
| File types | Comma-separated preference order, e.g. `epub, pdf`. Empty = any supported type. |
| Folders | Mirror the catalog structure locally, or put everything in one folder. |
| Existing files | Skip files already on the device (makes a run resumable), or re-download. |
| Destination | Where books are written. |

Choosing **Download this catalog** scans first and reports what it found —
book count, subcatalogs searched, anything skipped, and explicitly whether a
limit cut the scan short — before downloading anything.

The download then shows per-book progress (`Downloading 12 of 340…` with the
title). A tap pauses and offers to abort; aborting keeps everything already
downloaded, discards the partial file it was in the middle of, and tells you
where it stopped. With *Existing files: skip* left on, re-running the same
download picks up where you left off.

## Development

```sh
tools/run_tests.sh      # crawl logic specs, plain lua, no device needed
tools/check_syntax.sh   # byte-compile every plugin file
```

See `CLAUDE.md` for architecture and the constraints that shape the code.

## Relationship to upstream

`opdsdl_browser.lua`, `opdsdl_parser.lua` and `opdsdl_pse.lua` are forked from
KOReader's `plugins/opds.koplugin` (upstream `c6709f8`, 2026-08-09), with the
bulk-download feature added. `opdsdl_crawler.lua` is new. Upstream is
GPLv3-licensed; so is this.
