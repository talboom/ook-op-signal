# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

"Ook op Signal" (Also on Signal) is a client-side web tool that lets users add a language-specific "Also on Signal" badge overlay to their profile picture. The tool encourages people to switch from WhatsApp to Signal. Live at [signalbadge.eu](https://www.signalbadge.eu) / [ookopsignal.eu](https://www.ookopsignal.eu).

## Tech Stack

- Static site with vanilla HTML/CSS/JavaScript (no build system, no bundler, no framework)
- CSS framework: Bulma 0.9.3 (via CDN)
- Icons: Font Awesome 6.5 (via CDN)
- Backend: Single PHP file (`analytics.php`) for page/click analytics with MySQL
- No package manager, no test framework
- Hosting on Scaleway: `Dockerfile` and `nginx.conf` (static files only, no PHP), deployed by GitHub Actions. How to deploy: `docs/DEPLOYMENT.md`; before changing `infra/` or a workflow: `infra/CLAUDE.md`. A new top-level file or directory of the site must be added to the `Dockerfile`

## Development

Open `index.html` directly in a browser or serve with any static file server. No build step required.

## Important: No smart quotes in JavaScript

When editing `javascript/language.js` (or any `.js` file), never use typographic/curly quotes (`'` `'` `"` `"`) — only straight ASCII quotes (`'` `"`). The user's editor may auto-convert quotes on save. After writing to any JS file, verify the output contains only straight quotes. If curly quotes slip in, the entire file will fail to parse and all downstream scripts will break.

## Architecture

**Two pages:**
- `index.html` — Main tool page (upload photo, position crop, select badge, download)
- `waaromSignal.html` — "Why Signal?" informational page

**JavaScript modules (loaded as separate `<script>` tags, order matters):**
1. `javascript/burger.js` — Mobile navbar hamburger menu toggle
2. `javascript/language.js` — i18n system: contains all translations as a `translations` object and the `overlayImages`/`overlayImagesRather` language-to-badge mappings. Reads `?lang=` URL param, falls back to browser language, defaults to `nl`. Exposes global functions (`getLanguageFromUrl`, `setLanguage`, `translatePage`, `badgeOverlay`, `badgeThumbnail`) plus the badge selection state (`currentOverlay`, `selectedBadgeVariant`) used by the other scripts
3. `javascript/upload.js` — Image upload handling, canvas rendering, spotlight (crop area) setup with resize handles. Depends on globals from `language.js` (`overlayImages`, `lang`)
4. `javascript/drag.js` — Makes the spotlight/crop area draggable and resizable (mouse + touch + pinch-to-zoom)
5. `javascript/download.js` — Crops image to spotlight area, composites the selected badge overlay, and triggers PNG download. Depends on globals from `language.js`
6. `javascript/analytics.js` — Sends page_visits/upload_clicks/download_clicks events to `analytics.php`

**Internationalization:**
- 11 languages: cs, de, en, es, fi, fr, it, nl, pl, pt, sv
- All translations live in the `translations` object in `language.js`
- HTML elements use `data-i18n="key"` attributes; `translatePage()` sets innerHTML from translations
- `data-lang-only="nl"` hides/shows content for specific languages (used for NL-only "learn more" links)
- Internal links use `data-internal="true"` and `{{lang}}` placeholder in href, replaced at runtime
- Each language has two badge overlay PNGs in `images/`: the default "Also on Signal" badge (e.g., `alsoonsignal.png`, `ookopsignal.png`) and the alternative "Rather on Signal" badge (e.g., `ratheronsignal.png`, `lieveropsignal.png`). Thumbnails are labelled with the `badge.also`/`badge.rather` translations; new badges are generated with `helpers/generate_badge.py`

**Image processing pipeline (all client-side, no server upload):**
1. User uploads image → drawn to hidden `<canvas>`
2. A draggable/resizable "spotlight" div lets user select the crop area
3. On download: crop area coordinates are mapped back to canvas pixels, cropped to max 800x800, then the selected badge PNG is composited on top
