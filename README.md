# omappraise

Path of Exile 1 and 2 price checks for [Omarchy](https://omarchy.org). Hover
an item in the game, press **Ctrl+D**, and a panel opens under the cursor with the
poe.ninja price and the cheapest comparable listings on the official trade
site.

![A price check for a rare ring](preview.png)

## Install

```bash
omarchy plugin add https://github.com/mokk/omappraise --enable
~/.config/omarchy/plugins/io.github.mokk.omappraise/bin/omappraise-binds sync
```

The second command binds Ctrl+D in your Hyprland config (see [the
keybind](#the-keybind)); the plugin never changes your config on its own.
Nothing is compiled. It uses `curl`, `wl-clipboard` and `secret-tool`, which
Omarchy ships.

## Why another price checker

Awakened PoE Trade and friends are Electron apps written for Windows. On
Hyprland they lean on XWayland: a global keyboard hook that only hears keys
while an X11 window has focus, and an overlay window that has to win a focus
fight with the game. omappraise is built for Omarchy instead:

- **The hotkey is a Hyprland bind**, so it works however the game runs
  (Proton, XWayland, fullscreen or windowed). The game never sees Ctrl+D,
  which would close its inventory.
- **The item is copied by sending Ctrl+C through Hyprland**, the way Omarchy's
  own clipboard shortcuts send keys. Your clipboard is put back afterwards.
- **The panel is a layer-shell surface in the Omarchy shell.** It draws above
  the game without taking focus, follows your theme, font and language, and
  closes when you move the mouse away.

## What it prices

| Item | Price from |
| --- | --- |
| Currency, fragments, cards, essences, fossils, oils, omens… | poe.ninja |
| Uniques | poe.ninja, plus the trade site's cheapest listings |
| Gems | poe.ninja for the same level, quality and corruption, plus listings |
| Rares and magic items | The trade site, searching by item category and stats |
| Bases, maps | The trade site |

Both the plain and the advanced item text (Ctrl+Alt+C, or *advanced mod
descriptions* switched on in the game) work.

### Path of Exile 2

The same Ctrl+D works in Path of Exile 2. The bind can tell which game has
focus, and omappraise then uses PoE 2's own trade site, stats and league, and
gives prices in exalted orbs (divines once they're worth more than one).

The panel puts the average price first, in exalted, divine and chaos orbs:
poe.ninja's, or for items poe.ninja doesn't price (rares and magic items) the
mean of the cheapest listings. Then come the listings, numbered, and the stats
the search used.

| Item | Price from |
| --- | --- |
| Currency, runes, soul cores, essences, idols, fragments, uncut and lineage gems… | poe.ninja |
| Uniques, gems, rares and magic items, bases | The trade site |
| Waystones | The trade site, by tier; their mods start switched off |

poe.ninja doesn't price PoE 2 uniques, so they're priced by their listings
alone. Runes and soul cores socketed into an item show as *rune*, and start
switched off like crafted mods; desecrated mods count like any other.
Strength doesn't add to total life on the PoE 2 trade site, so life and
strength are searched as they are.

For rares, resistances search as one **total elemental resistance** and life
plus strength as **total maximum life**, like the trade site's own pseudo
stats. Each stat is searched at 90% of its roll or more. Crafted mods, which
anyone can put back cheaply, start switched off. Click a stat to switch it on
or off, then press **Search** (or Space).

## Shortcuts

| Key | Does |
| --- | --- |
| Ctrl+D (in the game) | Price check the hovered item |
| Click a stat | Use it in the search, or not |
| Space | Search again |
| O | Open the search on the trade site |
| Esc / Q | Close |
| ? | Show the shortcuts |

Space, O and Esc work once you've clicked the panel. Until then the game
keeps the keyboard.

## Sign in for higher rate limits

Signed out, the trade site allows 30 searches per 5 minutes from your IP
address. Signed in to your Path of Exile account it allows 60, locks you out
for 2 minutes instead of 5 when you overdo it, and adds an account limit of 3
searches per 5 seconds, which omappraise follows too.

```bash
~/.config/omarchy/plugins/io.github.mokk.omappraise/bin/omappraise-login            # paste your POESESSID; input is hidden
~/.config/omarchy/plugins/io.github.mokk.omappraise/bin/omappraise-login --logout   # forget it
```

The trade site has no sign-in for tools, so this is the website's session
cookie, `POESESSID`. Find it on pathofexile.com, logged in, under the
browser's developer tools (F12) > Storage > Cookies. It grants the same
access to your account as being logged in, so omappraise checks it against
your profile, keeps it in the desktop keyring (Secret Service) rather than a
file, hands it to curl on stdin rather than a command line, and sends it only
to www.pathofexile.com. Logging out of the website ends the session; the
panel says so.

## The keybind

`omappraise-binds sync` adds one marked block to the end of
`~/.config/hypr/hyprland.lua`, and `omappraise-binds remove` takes it out
again:

```lua
-- >>> omappraise >>>
...
-- <<< omappraise <<<
```

The bind checks prices only while Path of Exile has focus (Steam class
`steam_app_238960`, or a window titled *Path of Exile*; for Path of Exile 2,
`steam_app_2694490` or *Path of Exile 2*) and keeps Ctrl+D from the game. Every other window still gets Ctrl+D, passed on the way
Omarchy's clipboard shortcuts are. It goes at the end so it wins over other
Ctrl+D binds, and it does nothing once the plugin is gone. Your file is backed
up once, as `hyprland.lua.bak-omappraise`, before the first change.

To bind another key, remove the block and call the overlay yourself:

```bash
omarchy-shell shell summon io.github.mokk.omappraise check        # Path of Exile
omarchy-shell shell summon io.github.mokk.omappraise check-poe2   # Path of Exile 2
```

If you installed the bind before PoE 2 support, run `omappraise-binds sync`
again to update it.

## League and sellers

omappraise uses the trade site's current PC league, and counts listings you
can buy instantly as well as those from sellers online to trade in person.
To change either, put it in `~/.config/omappraise/config.json`:

```json
{ "league": "Hardcore Covens", "status": "securable", "poe2": { "league": "Standard" } }
```

`league` is Path of Exile's, and `poe2.league` Path of Exile 2's; `status`
counts for both.

`status` is one of the trade site's options: `available` (instant buyout and
in person, the default), `securable` (instant buyout), `online` (in person),
`onlineleague` (in person, online in the league) or `any`.

## Network

- `pathofexile.com`: the league, stat and currency lists (cached in
  `~/.cache/omappraise`, PoE 2's in `~/.cache/omappraise/poe2`, for 6–24
  hours), trade searches and their listings,
  and your profile once per session when signed in. Searches follow the rate
  limits the trade site sends back and say how long to wait instead of
  getting locked out.
- `web.poecdn.com`: the trade site's currency icons, downloaded once into
  the cache's `icons` folder.
- `poe.ninja`: prices, refreshed at most every 30 minutes, when you price
  check.

Nothing else is sent anywhere, and nothing runs in the background between
price checks.

## Try it without the game

```bash
omarchy-shell shell summon io.github.mokk.omappraise "$(jq -Rs '{text: .}' < item.txt)"
omarchy-shell shell summon io.github.mokk.omappraise "$(jq -Rs '{text: ., game: "poe2"}' < item.txt)"
```

## Develop

```bash
node tests/run.js   # item parsing, stat matching, searches, poe.ninja, rate limits, translations
```

The logic lives in `lib/Appraise.js`, plain functions with no shell or
network, so the tests load it in node. The shell side is `Appraise.qml`
(state, processes, HTTP) and `PricePanel.qml` (the panel).

## Uninstall

Remove the keybind first, then the plugin:

```bash
~/.config/omarchy/plugins/io.github.mokk.omappraise/bin/omappraise-binds remove
~/.config/omarchy/plugins/io.github.mokk.omappraise/bin/omappraise-login --logout
omarchy plugin remove io.github.mokk.omappraise
rm -rf ~/.cache/omappraise
```

Not affiliated with or endorsed by Grinding Gear Games. Prices come from
[poe.ninja](https://poe.ninja) and the
[Path of Exile trade site](https://www.pathofexile.com/trade).
