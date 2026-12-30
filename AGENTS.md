# omappraise (mikeydoo fork) — Agent Notes & Planned Improvements

## Project Context
- **Repo:** `~/.config/omarchy/plugins/io.github.mokk.omappraise`
- **Remotes:** `origin` = `https://github.com/mikeydoo/omappraise.git` (fork), `upstream` = `https://github.com/mokk/omappraise`.
- **Plugin ID:** stays `io.github.mokk.omappraise` (Hyprland `Ctrl+D` bind sends `check-poe2` for PoE 2 and `check` for PoE 1).
- **Tests:** `node tests/run.js` (25 tests covering PoE 1 & PoE 2 parsing, stats, queries, poe.ninja, rate limits).
- **Testing caveats:**
  - Don't hammer `poe.ninja` (~40 quick requests triggers a ~5-minute `429`).
  - Edits to `Appraise.qml` (and QML layout changes) require a shell restart to take effect.
- **Current repo state:** `PricePanel.qml` has an uncommitted scrolling/height-cap edit; local `poe2` branch is behind `origin/poe2` (`dbc362a`).

---

## Completed Improvements
- [x] **Guard against rapid `Ctrl+D` / re-search race conditions (`Appraise.qml`):** monotonic `requestSeq` counter guards `placeAtCursor`, `omappraise-copy`, `search()`, and `fetchListings()` callbacks, and increments on `dismiss()`/`close()`.
- [x] **Handle HTTP errors & 429s in `fetchListings()` (`Appraise.qml`):** mirrors `search()` error and 429 handling.
- [x] **Retry `loadCurrencyNames()` on failure (`Appraise.qml`):** calls `retryLater(loadCurrencyNames)` if `static.json` fails or parses empty.
- [x] **Reset scroll position in `PricePanel.qml`:** resets `scroller.contentY = 0` on visibility and item changes.
- [x] **Timeout `wl-paste` and guard `Process` cleanup (`bin/omappraise-copy`, `Appraise.qml`):** wraps `wl-paste` with `timeout 0.5` and adds an `onExited` cleanup timer in `processComponent`.
- [x] **Eliminate PoE 2 cold-start penalty (`Appraise.qml`):** reads `defaultGame` from `~/.config/omappraise/config.json` or `~/.cache/omappraise/last-game` on startup, and caches loaded game state in memory (`gameCache`) when switching games.
- [x] **Disk-cache `poe.ninja` overviews & avoid O(N²) merging (`Appraise.qml`):** caches `poe.ninja` responses under `~/.cache/omappraise/<game>/ninja/` (30-min TTL) and batches merges into `ninjaBuffer` flushed via `ninjaFlushTimer`.
- [x] **Parallelize `placeAtCursor()` and `omappraise-copy` + tighten poll (`Appraise.qml`, `bin/omappraise-copy`):** launches copy concurrently with cursor lookup, 30ms Ctrl+C hold, 20ms poll.
- [x] **Outlier-resistant average (`lib/Appraise.js`):** `averageOf()` uses the median so price-fixers and outliers don't skew estimates.
- [x] **Pin panel on mouse-wheel scroll (`PricePanel.qml`):** pins the card when `scroller.contentY > 0`.
- [x] **Dirty-filter indicator & roll-threshold control (`PricePanel.qml`, `FooterButton.qml`, `Appraise.qml`):** highlights **Search** when filters change and adds a clickable `Min 90%` / `Min 80%` / `Exact` pill on the Stats header.
- [x] **Stale listing indicator & live rate-limit countdown (`PricePanel.qml`, `Appraise.qml`):** dims listings ≥ 3 days old and ticks rate-limit wait seconds down live.
