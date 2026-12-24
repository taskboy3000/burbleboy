# Burbleboy / taskboy3000 Manual

Burbleboy is a fork of Plerd, a static blog generator focused on incremental publishing. Rebuild only what changed instead of reprocessing 1200+ files.

## Overview

Burbleboy generates a static site from Markdown posts and plain-text notes. It uses Template Toolkit for layout, Text::MultiMarkdown for Markdown, and a per-file JSON meta system for incremental builds.

Key features:
- Incremental publishing via `--publish-new`
- Per-file `.meta.json` state in `_burbleboy/` subdirectory
- Plain Perl functions, no Moo/OOP
- Whitelist HTML sanitizer
- File locking to prevent concurrent runs
- Cron-driven CLI

## Installation

```bash
git clone https://github.com/jjohn/burbleboy_taskboy3000.git
cd burbleboy_taskboy3000
cpanm --installdeps .
```

Run from checkout directory. No system-wide install required.

Verify:
```bash
make test
```

## Configuration

Create config with:
```bash
bin/burbleboycmd --init
```

Creates `~/.burbleboy.conf` and `~/burbleboy/source` + `~/burbleboy/docroot`.

Config file is YAML. Example:
```yaml
base_uri: https://www.example.com/
title: My Blog
author_name: Your Name
author_email: you@example.com
source_path: /home/you/Dropbox/burbleboy/source
publication_path: /home/you/Sites/www
show_max_posts: 5
```

Required keys:
- `base_uri` — must start with http:// or https://
- `title`
- `author_name`
- `author_email`
- `source_path` — directory with .md posts
- `publication_path` — output directory

Optional keys:
- `source_notes_path` — defaults to `<source_path>/notes`
- `show_max_posts` — default 5
- `webmention_endpoint`
- `enable_replies` — true to show webmention UI
- `site_description`
- `jumbotron_image` — URL for front page banner
- `template_path` — custom TT templates

Backward compatibility: `_path` suffix auto-mapped to `_directory`.

View config:
```bash
bin/burbleboycmd --show-conf
```

## First Run

```bash
bin/burbleboycmd --init
bin/burbleboycmd --publish-all
```

## Source Formats

### Posts .md

Filename: `YYYYymmDDd_HHhMMmSS-slug.md` or legacy `YYYY-MM-DD-slug.md`

Headers at top, blank line before body:
```markdown
title: My Post Title
tags: perl, blogging, web
time: 2024-01-15 10:30:00
guid: optional-explicit-guid
published_filename: optional-custom-output-filename.html
publish_at: 2024-01-20 09:00:00

Body in Markdown...
```

Supported metadata: `title`, `time`, `tags`, `guid`, `published_filename`, `publish_at`.

`time` uses W3CDTF or `YYYY-MM-DD HH:MM:SS`. Falls back to filename timestamp then file mtime.

`publish_at` is a publish deadline in local time. Accepted forms: `YYYY-MM-DD`,
`YYYY-MM-DD HH:MM[:SS]`, month names (`2026-Dec-23 09:30`, `Dec 23, 2026 09:30`,
`23 Dec 2026`), optional AM/PM; date-only means start of day. Invalid or impossible
dates are rejected and the post is skipped. A post is held until the clock passes the
deadline, then the next publish run publishes it without any file change. `--force`
does not override the deadline.

`publish_at: draft` (case-insensitive) marks the post as a draft: it is never
published, no HTML or meta file is written, so it cannot leak into aggregates or
feeds. `--force` and `--republish` refuse drafts; `--preview` still renders them.
To un-draft, remove the header or set a real date — the post publishes on the next
run.

Markdown: Text::MultiMarkdown with fenced code blocks ```perl ...```. Typography: straight quotes → curly, --- → em-dash, -- → en-dash, ... → ellipsis.

HTML is sanitized via whitelist.

Unicode is preserved.

### Notes .txt

No headers. Body starts on line 1.

```
-> https://example.com/original-post
^ https://example.com/liked-post

Note body with #hashtags and https://autolinked.urls
```

- `->` line = in-reply-to URL
- `^` line = like-of URL
- Bare URLs auto-linked
- `#hashtags` → tag links
- Newlines → `<br>`
- Timestamp = file mtime

Output goes to `notes/` subdirectory.

## Publishing Commands

```bash
bin/burbleboycmd --publish-all          # full rebuild
bin/burbleboycmd --publish-new          # incremental, mtime based
bin/burbleboycmd --publish-only-posts
bin/burbleboycmd --publish-only-notes
bin/burbleboycmd --force                # ignore mtimes
bin/burbleboycmd --dryrun               # preview only
bin/burbleboycmd --verbose
bin/burbleboycmd --prune                # remove orphans
bin/burbleboycmd --republish FILE
bin/burbleboycmd --unpublish FILE
```

Preview what a source file will render to (read-only — writes no HTML, no meta):

```bash
bin/burbleboycmd --preview ~/burbleboy/source/2024y01m15d_12h00m00s-post.md
bin/burbleboycmd --preview draft.md --out draft.html   # write to a file
bin/burbleboycmd --preview draft.md --open             # temp file + browser
```

`--preview` works on both posts (.md) and notes (.txt), renders through the
same templates and sanitizer as publishing, and needs no lock — safe to run
while a cron publish is in flight. A post with a future `publish_at`, or marked
`publish_at: draft`, still renders (with a note that publishing is holding it);
an unparseable source dies with the parse error.

### Unpublishing a post or note

`--unpublish FILE` pulls a published post (.md) or note (.txt) back down:

```bash
bin/burbleboycmd --unpublish ~/burbleboy/source/2024y01m15d_12h00m00s-post.md
bin/burbleboycmd --unpublish FILE --dryrun   # preview: changes nothing
```

It deletes the published HTML and its meta file, regenerates every aggregate
(front page, archive, tags, atom/JSON feeds, notes roll), and MOVEs the source
file to `<source_dir>/_unpublished/`, preserving the basename. The source is
never destroyed — restore it by moving the file back into the source tree;
the next `--publish-new` (or `--publish-all`) run republishes it automatically.

If `_unpublished/<basename>` already exists, the command dies BEFORE deleting
anything, so the live site stays intact. A source that was never published can
still be moved aside (nothing to delete). `--prune` remains the tool for
sources that were deleted outright.

Incremental workflow:
- Source mtime > published HTML mtime → republish
- Meta files written to `_burbleboy/*.meta.json`
- Aggregates rebuilt after changes

Typical rename:
```bash
mv old.txt new.txt
bin/burbleboycmd --prune
bin/burbleboycmd --publish-new
```

## Cron

Run every 5-10 minutes to catch Dropbox sync:
```cron
*/5 * * * * cd /path/to/burbleboy_taskboy3000 && bin/burbleboycmd --publish-new --verbose >> /tmp/burbleboy.log 2>&1
```

Lock file `.burbleboycmd.lock` prevents concurrent runs.

## Output

- `BASENAME.html` — individual post
- `NOTENAME.html` — individual note
- `blog.html` — front page
- `index.html` — symlink to blog.html
- `archive.html` — all posts
- `tags.html` — tag index
- `notes_roll.html` — notes roll
- `atom.xml` — Atom feed
- `feed.json` — JSON Feed
- `recent_notes.json` — notes feed
- `css/site.css` — stylesheet
- `js/site.js` — JavaScript

Web server must follow symlinks.

## Customizing Appearance

Stylesheet generated from `lib/Burbleboy/Template/site_css.tt`. Primary color via CSS custom property `--info`.

Edit template for persistent changes, or edit generated `publication_path/css/site.css` for one-off.

Jumbotron image set via `jumbotron_image` config key.

## Migration from Previous Install

1. Backup old install and site
2. Clone repo, install deps
3. Existing `~/.burbleboy.conf` works as-is
4. .md and .txt files compatible
5. Copy custom templates if any
6. `bin/burbleboycmd --publish-all --verbose`
7. Set up cron for `--publish-new`

## CLI Reference

Flags:
- `--init` — create config + dirs
- `--show-conf` — display config
- `--publish-all` — full rebuild
- `--publish-new` — incremental
- `--publish-only-posts`
- `--publish-only-notes`
- `--prune` — remove orphaned published files
- `--republish FILE` — republish single source
- `--unpublish FILE` — remove a published post/note and move its source to `_unpublished/`; aggregates regenerated; supports `--dryrun`
- `--preview FILE` — show the HTML FILE would render to; writes nothing
- `--out FILE` — with `--preview`: write rendered HTML to FILE
- `--open` — with `--preview`: temp file + open in browser
- `--force` — ignore mtimes
- `--dryrun` — preview
- `--verbose`
- `--version`
- `--help`
- `--manual` — show this manual

## Troubleshooting

- Lock error: another instance running
- Posts not appearing: check `publish_at` (future deadline, or `draft` keyword)
- Missing notes: ensure `source_notes_path` correct
- Symlink issues: enable FollowSymLinks in Apache/nginx

For full details see README.md and AGENTS.md.
