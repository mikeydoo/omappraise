import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import qs.Commons
import qs.Commons as Commons
import "lib/Appraise.js" as A

// omappraise: Path of Exile 1 and 2 price checks. Ctrl+D in the game summons
// this overlay with the payload "check" (PoE 1) or "check-poe2"; it copies the
// hovered item, prices it on poe.ninja and the trade site, and shows a panel
// under the cursor that the game keeps the keyboard behind and that closes
// when the pointer leaves.
Item {
  id: root

  property var shell: null
  property var manifest: null
  readonly property string pluginId: (manifest && manifest.id) || "io.github.mokk.omappraise"
  readonly property string pluginDir: String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "").replace(/\/+$/, "")
  readonly property string userAgent: "omappraise/1.0 (Omarchy plugin)"

  // Which game is being priced, "poe1" or "poe2"; see A.GAMES. Everything
  // under "What prices it" belongs to this game and is reloaded on a switch.
  property string game: "poe1"
  readonly property var rules: A.gameFor(root.game)
  readonly property string cacheDir: Quickshell.env("HOME") + "/.cache/omappraise" + (rules.cacheDir ? "/" + rules.cacheDir : "")
  readonly property string tradeApi: rules.tradeApi
  readonly property string ninjaApi: rules.ninjaApi
  // The currency prices are counted in: "chaos" or "exalted".
  readonly property string unit: rules.unit

  property bool opened: false

  // What the panel shows.
  property string status: "idle"   // idle, copying, searching, done, error
  property string message: ""
  property var item: null
  property var quick: ({ found: false })
  property var filters: []
  property var listings: []
  property real listingAverage: -1  // The listings' median, in the game's unit.
  property int sameSellerCount: 0
  property int total: 0
  property string queryId: ""
  property bool filtersDirty: false
  property real rollFactor: 0.9
  property real rollTolerance: -1   // -1: default min-only; 0: exact; 0.1: ±10%; 0.2: ±20%
  property string defaultPreset: "default"  // "default" (min 90%), "exact", "strict", "loose"
  property real panelScale: 1.3
  property string defaultGameSetting: "poe2"
  property var userConfig: ({})
  property int rateLimitSeconds: 0
  property string activeRateLimitPolicy: ""

  // What prices it.
  property string league: ""
  property string tradeStatus: "securable"   // Instant buyout by default; toggleable in Trades header or config.json.
  property var statIds: null
  property var ninja: ({})
  property var ninjaBuffer: ({})
  property real divine: 0           // A Divine Orb, in the game's unit.
  property var currencyChaos: ({})  // Currency name to its worth in the game's unit.
  property var currencyNames: ({})
  property var currencyImages: ({}) // Currency id to its icon on the trade site.
  property var icons: ({})          // Currency id to its downloaded icon.
  property var iconsAsked: ({})
  property real ninjaLoaded: 0
  property string pendingText: ""
  property string sessionId: ""
  property bool signedIn: false
  property string signInProblem: ""
  property var blockedUntil: ({})   // By the trade site's rate-limit policy.
  property int requestSeq: 0
  property var gameCache: ({})
  property bool initialized: false

  // Where the panel goes: the cursor and its monitor, in Hyprland's layout.
  property var targetScreen: null
  property point anchorPoint: Qt.point(0, 0)
  property rect monitorRect: Qt.rect(0, 0, 0, 0)

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // ---- Shell entry points ----------------------------------------------------

  function open(payload) {
    var text = String(payload || "")
    if (text === "" || text === "check" || text === "check-poe2") {
      useGame(text === "check-poe2" ? "poe2" : "poe1")
      check()
      return
    }
    // `omarchy-shell shell summon <id> '{"text": "...", "game": "poe2"}'`
    // shows the price check for item text, for trying it without the game.
    try {
      var request = JSON.parse(text)
      if (request && request.text) {
        useGame(String(request.game || "poe1"))
        showText(String(request.text))
      }
    } catch (e) {
      check()
    }
  }

  // Switches to the other game's league, stats and prices, keeping each game's
  // loaded data in memory so switching back doesn't reload everything.
  function useGame(id) {
    id = A.gameFor(id).id
    root.initialized = true
    if (id === root.game) {
      if (root.league === "") loadLeague()
      if (root.statIds === null) loadStats()
      if (Object.keys(root.currencyNames).length === 0) loadCurrencyNames()
      return
    }
    var cache = Object.assign({}, root.gameCache)
    cache[root.game] = {
      league: root.league,
      statIds: root.statIds,
      ninja: root.ninja,
      ninjaBuffer: root.ninjaBuffer,
      divine: root.divine,
      currencyChaos: root.currencyChaos,
      currencyNames: root.currencyNames,
      currencyImages: root.currencyImages,
      icons: root.icons,
      iconsAsked: root.iconsAsked,
      ninjaLoaded: root.ninjaLoaded
    }
    root.gameCache = cache
    root.game = id
    root.requestSeq++
    root.pendingText = ""
    ninjaFlushTimer.stop()
    var saved = cache[id]
    if (saved) {
      root.league = saved.league
      root.statIds = saved.statIds
      root.ninja = saved.ninja
      root.ninjaBuffer = saved.ninjaBuffer
      root.divine = saved.divine
      root.currencyChaos = saved.currencyChaos
      root.currencyNames = saved.currencyNames
      root.currencyImages = saved.currencyImages
      root.icons = saved.icons
      root.iconsAsked = saved.iconsAsked
      root.ninjaLoaded = saved.ninjaLoaded
    } else {
      root.league = ""
      root.statIds = null
      root.ninja = {}
      root.ninjaBuffer = {}
      root.divine = 0
      root.currencyChaos = {}
      root.currencyNames = {}
      root.currencyImages = {}
      root.icons = {}
      root.iconsAsked = {}
      root.ninjaLoaded = 0
    }
    // Remember the last-used game so the next shell start preloads it.
    run(["sh", "-c", 'mkdir -p "$1" && printf "%s" "$2" > "$1/last-game"', "sh", Quickshell.env("HOME") + "/.cache/omappraise", id], "", null)
    if (root.league === "") loadLeague()
    if (root.statIds === null) loadStats()
    if (Object.keys(root.currencyNames).length === 0) loadCurrencyNames()
  }

  // Wraps a callback so it does nothing if the game changed while it waited:
  // a late answer about the other game's prices mustn't land in this one's.
  function forThisGame(done) {
    var game = root.game
    return function(result) { if (root.game === game) done(result) }
  }

  function close() {
    root.opened = false
    root.pendingText = ""
    root.requestSeq++
    stopRateLimitCountdown()
  }

  function dismiss() {
    root.opened = false
    root.pendingText = ""
    root.requestSeq++
    stopRateLimitCountdown()
    if (root.shell && typeof root.shell.hide === "function") root.shell.hide(root.pluginId)
  }

  // `omarchy-shell shell call <id> reloadSession ""`, after omappraise-login.
  function reloadSession() {
    root.sessionId = ""
    root.signedIn = false
    root.signInProblem = ""
    run(["secret-tool", "lookup", "service", "omappraise", "key", "poesessid"], "", function(output) {
      var value = String(output || "").trim()
      if (!A.looksLikeSession(value)) return
      root.sessionId = value
      verifySession()
    })
    return "ok"
  }

  // Opens a native Path of Exile login window that captures POESESSID
  // automatically on sign-in, stores it in the keyring, and reloads the session.
  function launchSignIn() {
    dismiss()
    Quickshell.execDetached([root.pluginDir + "/bin/omappraise-login-gui"])
  }

  function signOut() {
    run([root.pluginDir + "/bin/omappraise-login", "--logout"], "", function() {
      root.sessionId = ""
      root.signedIn = false
      root.signInProblem = ""
    })
  }

  function presetToTolerance(preset) {
    if (preset === "exact") return 0
    if (preset === "strict") return 0.1
    if (preset === "loose") return 0.2
    return -1
  }

  function applySettingsObject(settings) {
    if (!settings || typeof settings !== "object") return
    root.userConfig = settings
    if (settings.status) root.tradeStatus = A.statusOrDefault(String(settings.status))
    if (settings.defaultPreset && ["default", "exact", "strict", "loose"].indexOf(String(settings.defaultPreset)) >= 0) {
      root.defaultPreset = String(settings.defaultPreset)
    }
    if (typeof settings.textScale === "number" && settings.textScale >= 0.8 && settings.textScale <= 2.0) {
      root.panelScale = settings.textScale
    }
    if (settings.defaultGame) {
      root.defaultGameSetting = A.gameFor(String(settings.defaultGame)).id
    }
  }

  function updateSetting(key, value) {
    var next = Object.assign({}, root.userConfig)
    next[key] = value
    root.userConfig = next
    applySettingsObject(next)
    var home = Quickshell.env("HOME")
    var script = 'mkdir -p "$1"; f="$1/config.json"; cat > "$f.part" && mv "$f.part" "$f"'
    run(["sh", "-c", script, "sh", home + "/.config/omappraise"], JSON.stringify(next, null, 2) + "\n", null)
    if (key === "status" && root.item && root.statIds !== null && root.league !== "") search()
    if (key === "defaultPreset" && root.item && root.filters.length > 0) {
      var tol = presetToTolerance(root.defaultPreset)
      if (tol >= 0) applyRollPreset(tol)
      else {
        root.rollTolerance = -1
        search()
      }
    }
  }

  // Pick the default game and saved preferences from config.json (or last-used
  // game on disk) so PoE 2 users don't pay a cold-start reload on first Ctrl+D.
  function initDefaultGame() {
    var home = Quickshell.env("HOME")
    var script = 'cfg=$(cat "$1" 2>/dev/null); last=$(cat "$2" 2>/dev/null); printf "%s\\n---OMAPPRAISE---\\n%s" "$last" "$cfg"'
    run(["sh", "-c", script, "sh", home + "/.config/omappraise/config.json", home + "/.cache/omappraise/last-game"], "", function(output) {
      var parts = String(output || "").split("\n---OMAPPRAISE---\n")
      var last = (parts[0] || "").trim()
      var cfg = parts[1] || ""
      var preferred = ""
      try {
        var settings = JSON.parse(cfg)
        applySettingsObject(settings)
        if (settings && settings.defaultGame) preferred = String(settings.defaultGame)
      } catch (e) {}
      if (!preferred && last) preferred = last
      if (preferred) root.defaultGameSetting = A.gameFor(preferred).id
      if (root.initialized) return
      root.initialized = true
      if (preferred && A.gameFor(preferred).id !== root.game) {
        root.game = A.gameFor(preferred).id
      }
      loadLeague()
      loadStats()
      loadCurrencyNames()
    })
  }

  // The Ctrl+D bind is never written from here: changing the user's Hyprland
  // config takes their say-so, by running bin/omappraise-binds themselves.
  Component.onCompleted: {
    reloadSession()
    initDefaultGame()
  }

  // ---- Processes and HTTP ----------------------------------------------------

  Component {
    id: processComponent
    Process {
      id: process
      property var done: null
      property string input: ""
      property bool streamFinished: false
      stdinEnabled: true
      function finish(output) {
        if (streamFinished) return
        streamFinished = true
        cleanupTimer.stop()
        var callback = process.done
        process.done = null
        if (callback) callback(output)
        process.destroy()
      }
      property Timer cleanupTimer: Timer {
        interval: 500
        onTriggered: process.finish("")
      }
      stdout: StdioCollector {
        onStreamFinished: process.finish(text)
      }
      onStarted: {
        if (input !== "") write(input)
        stdinEnabled = false
      }
      onExited: {
        if (!streamFinished) cleanupTimer.start()
      }
    }
  }

  // Runs a command and hands its stdout to `done`. Arguments are a list, so
  // nothing from the network or the clipboard ever passes through a shell.
  function run(command, input, done) {
    var process = processComponent.createObject(root, { command: command, input: input || "", done: done })
    process.running = true
  }

  // An HTTP request through curl, which unlike QML's XMLHttpRequest may set
  // User-Agent and Cookie. The session cookie goes to curl on stdin, so it
  // never shows in the process list, and only to the trade site itself.
  function http(method, url, body, done) {
    var command = ["curl", "-sS", "-i", "--max-time", "20", "--compressed", "-A", root.userAgent]
    var input = ""
    if (root.sessionId !== "" && url.indexOf("https://www.pathofexile.com/") === 0) {
      command.push("-K", "-")
      input = 'header = "Cookie: POESESSID=' + root.sessionId + '"\n'
    }
    if (method === "POST") command.push("-X", "POST", "-H", "Content-Type: application/json", "--data-binary", body)
    command.push(url)
    run(command, input, function(output) { done(A.splitResponse(output)) })
  }

  // A file kept in ~/.cache/omappraise for `minutes`, downloaded when older.
  // A failed download falls back to the old copy. --fail keeps an error
  // reply (a 429, a Cloudflare page) from being cached as the data for hours.
  function cachedDownload(name, url, minutes, done) {
    var script = 'f="$1/$2"; mkdir -p "$(dirname "$f")"; '
      + 'if [ -z "$(find "$f" -mmin -"$4" 2>/dev/null)" ]; then '
      + 'curl -fsS --max-time 30 --compressed -A "$5" -o "$f.part" "$3" && mv "$f.part" "$f"; rm -f "$f.part"; fi; '
      + 'cat "$f" 2>/dev/null'
    run(["sh", "-c", script, "sh", root.cacheDir, name, url, String(Math.max(1, Math.round(minutes))), root.userAgent], "", forThisGame(done))
  }

  // ---- Loading prices --------------------------------------------------------

  function loadLeague() {
    run(["sh", "-c", 'cat "$1" 2>/dev/null', "sh", Quickshell.env("HOME") + "/.config/omappraise/config.json"], "", forThisGame(function(config) {
      var chosen = ""
      try {
        var settings = JSON.parse(config)
        // "league" is PoE 1's; PoE 2's goes under "poe2": { "league": ... }.
        var own = root.game === "poe1" ? settings : (settings[root.game] || {})
        chosen = String(own.league || "")
        if (settings.status) root.tradeStatus = A.statusOrDefault(String(settings.status))
      } catch (e) {}
      if (chosen !== "") {
        root.league = chosen
        loadNinja()
        priceWhenReady()
        return
      }
      cachedDownload("leagues.json", root.tradeApi + "data/leagues", 360, function(json) {
        root.league = A.pickLeague(json, root.game)
        if (root.league === "") {
          root.message = strings.t("error.league")
          retryLater(loadLeague)
          return
        }
        loadNinja()
        priceWhenReady()
      })
    }))
  }

  function loadStats() {
    cachedDownload("stats.json", root.tradeApi + "data/stats", 1440, function(json) {
      var ids = null
      try { ids = A.indexStats(json) } catch (e) {}
      if (!ids || Object.keys(ids).length === 0) {
        retryLater(loadStats)
        return
      }
      root.statIds = ids
      priceWhenReady()
    })
  }

  function loadCurrencyNames() {
    cachedDownload("static.json", root.tradeApi + "data/static", 1440, function(json) {
      var names = {}
      var images = {}
      try {
        var groups = JSON.parse(json).result || []
        for (var g = 0; g < groups.length; g++)
          for (var e = 0; e < (groups[g].entries || []).length; e++) {
            var entry = groups[g].entries[e]
            names[entry.id] = entry.text
            var image = A.iconPath(entry.id, entry.image)
            if (image !== "") images[entry.id] = image
          }
      } catch (e) {}
      if (Object.keys(names).length === 0) {
        retryLater(loadCurrencyNames)
        return
      }
      root.currencyNames = names
      root.currencyImages = images
      fetchIcons(["exalted", "divine", "chaos"])
    })
  }

  // Currency icons, downloaded once into the cache's icons folder from the
  // trade site's image server. The id and path were checked by A.iconPath.
  function fetchIcons(ids) {
    for (var i = 0; i < ids.length; i++) {
      var id = ids[i]
      var image = root.currencyImages[id]
      if (!image || root.iconsAsked[id]) continue
      var asked = Object.assign({}, root.iconsAsked)
      asked[id] = true
      root.iconsAsked = asked
      var script = 'mkdir -p "$1"; f="$1/$2.png"; '
        + 'if [ ! -s "$f" ]; then curl -fsS --max-time 15 --max-filesize 300000 -A "$4" -o "$f.part" "$3" && mv "$f.part" "$f"; rm -f "$f.part"; fi; '
        + '[ -s "$f" ] && printf "%s" "$f"'
      run(["sh", "-c", script, "sh", root.cacheDir + "/icons", id, "https://web.poecdn.com" + image, root.userAgent], "", forThisGame((function(id) {
        return function(file) {
          if (String(file).indexOf("/") !== 0) return
          var next = Object.assign({}, root.icons)
          next[id] = "file://" + String(file)
          root.icons = next
        }
      })(id)))
    }
  }

  // poe.ninja keeps exchange-traded items (currency, cards, essences) and
  // stash-listed ones (uniques, gems) behind two endpoints. Overviews are
  // cached on disk for 30 min so shell restarts don't re-hit poe.ninja, and
  // merged into ninjaBuffer before flushing once via ninjaFlushTimer.
  readonly property var exchangeTypes: rules.exchangeTypes
  readonly property var stashTypes: rules.stashTypes

  Timer {
    id: ninjaFlushTimer
    interval: 60
    onTriggered: {
      root.ninja = Object.assign({}, root.ninjaBuffer)
    }
  }

  function loadNinja() {
    if (root.league === "") return
    root.ninjaLoaded = Date.now()
    var league = encodeURIComponent(root.league)
    var safeLeague = root.league.replace(/[^A-Za-z0-9_-]/g, "_")
    function fetch(path, type) {
      var url = root.ninjaApi + path + "?league=" + league + "&type=" + type
      cachedDownload("ninja/" + safeLeague + "-" + type + ".json", url, 30, function(body) {
        if (!body || body.trim() === "") {
          // Without currency rates nothing converts; try again in five
          // minutes rather than the usual thirty (see priceItem).
          if (type === "Currency") root.ninjaLoaded = Date.now() - 25 * 60 * 1000
          return
        }
        var lines = A.indexNinja(body, {}, root.unit)
        for (var added in lines) root.ninjaBuffer[added] = lines[added]
        ninjaFlushTimer.restart()
        if (type === "Currency") {
          var chaos = {}
          for (var currency in lines) chaos[currency] = lines[currency][0].chaos
          root.currencyChaos = chaos
          root.divine = chaos["Divine Orb"] || 0
        }
      })
    }
    for (var i = 0; i < exchangeTypes.length; i++) fetch("exchange/current/overview", exchangeTypes[i])
    for (var j = 0; j < stashTypes.length; j++) fetch("stash/current/item/overview", stashTypes[j])
  }

  // Each loader retries on its own timer: with one shared timer, a second
  // failure replaced the first's retry, and that list never loaded.
  Component {
    id: retryComponent
    Timer {
      property var action: null
      property string game: ""
      interval: 30000
      running: true
      onTriggered: {
        if (action && game === root.game) action()
        destroy()
      }
    }
  }
  function retryLater(action) {
    retryComponent.createObject(root, { action: action, game: root.game })
  }

  // A session that has expired (logging out of the website ends it) would
  // otherwise search as signed out without saying so.
  function verifySession() {
    http("GET", "https://www.pathofexile.com/api/profile", "", function(response) {
      var name = ""
      try { name = String(JSON.parse(response.body).name || "") } catch (e) {}
      if (response.status === 200 && name !== "") {
        root.signedIn = true
        root.signInProblem = ""
      } else if (response.status === 401 || response.status === 403) {
        root.sessionId = ""
        root.signedIn = false
        root.signInProblem = strings.t("signin.expired")
      }
    })
  }

  // ---- The price check -------------------------------------------------------

  function resetItem() {
    root.item = null
    root.quick = { found: false }
    root.filters = []
    root.listings = []
    root.listingAverage = -1
    root.sameSellerCount = 0
    root.total = 0
    root.queryId = ""
    root.message = ""
    root.filtersDirty = false
    root.rollTolerance = -1
    stopRateLimitCountdown()
  }

  function check() {
    resetItem()
    root.status = "copying"
    var seq = ++root.requestSeq
    // Run cursor lookup and item copy in parallel so Ctrl+D feels instant.
    placeAtCursor(function() {
      if (seq !== root.requestSeq) return
      root.opened = true
    })
    run([root.pluginDir + "/bin/omappraise-copy"], "", function(text) {
      if (seq !== root.requestSeq) return
      if (String(text).indexOf("Item Class:") !== 0) {
        root.status = "error"
        root.message = strings.t("error.nothingCopied")
        return
      }
      checkText(text, seq)
    })
  }

  function showText(text) {
    resetItem()
    var seq = ++root.requestSeq
    placeAtCursor(function() {
      if (seq !== root.requestSeq) return
      root.opened = true
    })
    checkText(text, seq)
  }

  function checkText(text, seq) {
    resetItem()
    var parsed = A.parseItem(text)
    if (!parsed.valid) {
      root.status = "error"
      root.message = strings.t("error.notAnItem")
      return
    }
    root.item = parsed
    if (root.statIds === null || root.league === "") {
      root.pendingText = text
      root.status = "copying"
      root.message = strings.t("status.loading")
      return
    }
    priceItem(seq)
  }

  function priceWhenReady() {
    if (root.pendingText === "" || root.statIds === null || root.league === "") return
    var text = root.pendingText
    root.pendingText = ""
    checkText(text, root.requestSeq)
  }

  function priceItem(seq) {
    if (Date.now() - root.ninjaLoaded > 30 * 60 * 1000) loadNinja()
    var ninjaData = Object.keys(root.ninjaBuffer).length > 0 ? root.ninjaBuffer : root.ninja
    root.quick = A.quickPrice(ninjaData, root.item, root.divine, root.rules.unitName)
    var baseFilters = A.filtersFor(root.item, root.statIds, root.game)
    var defaultTol = presetToTolerance(root.defaultPreset)
    // Apply saved default preset (Exact / Strict / Loose) on items that have mods,
    // except waystones/maps where mods stay unticked by default.
    if (defaultTol >= 0 && root.item.itemClass !== "Waystones" && root.item.itemClass !== "Maps" && baseFilters.length > 0) {
      root.rollTolerance = defaultTol
      var maxEnabled = root.signedIn ? 99 : 3
      var presetCount = 0
      for (var pi = 0; pi < baseFilters.length; pi++) {
        var bf = baseFilters[pi]
        if (bf.id && !bf.coveredByPseudo) {
          if (root.signedIn || (bf.hasValue && bf.value > 0 && presetCount < maxEnabled)) {
            bf.enabled = true
            presetCount++
          } else {
            bf.enabled = false
          }
        }
      }
    } else if (!root.signedIn) {
      // Signed-out trade API rejects queries with >3-4 filters; cap initial
      // auto-enabled stats to 3 when not signed in (pseudo totals come first).
      var enabledCount = 0
      for (var bi = 0; bi < baseFilters.length; bi++) {
        if (baseFilters[bi].enabled) {
          enabledCount++
          if (enabledCount > 3) baseFilters[bi].enabled = false
        }
      }
    }
    root.filters = baseFilters.concat(A.propertyFiltersFor(root.item))
    // Currency and cards trade in bulk, where poe.ninja's price beats the
    // first few listings, so they don't spend a search.
    if ((root.item.rarity === "Currency" || root.item.rarity === "Divination Card") && root.quick.found) {
      root.status = "done"
      return
    }
    search(seq)
  }

  function toggleFilter(index) {
    if (index < 0 || index >= root.filters.length || !root.filters[index].id) return
    var next = root.filters.slice()
    var changed = Object.assign({}, next[index])
    changed.enabled = !changed.enabled
    next[index] = changed
    root.filters = next
    root.filtersDirty = true
  }

  function applyRollPreset(tolerance) {
    root.rollTolerance = tolerance
    var maxEnabled = root.signedIn ? 99 : 3
    var enabledCount = 0
    var next = []
    for (var i = 0; i < root.filters.length; i++) {
      var f = root.filters[i]
      var copy = Object.assign({}, f)
      delete copy.customMin
      delete copy.customMax
      if (copy.id && !copy.coveredByPseudo && copy.kind !== "property") {
        // When signed in, select all matched mods; when signed out, keep only
        // up to 3 numeric rolls so GGG doesn't reject the query as too complex.
        if (root.signedIn || (copy.hasValue && copy.value > 0 && enabledCount < maxEnabled)) {
          copy.enabled = true
          enabledCount++
        } else {
          copy.enabled = false
        }
      } else if (copy.enabled) {
        enabledCount++
      }
      next.push(copy)
    }
    root.filters = next
    search()
  }

  function clearFilters() {
    root.rollTolerance = -1
    var next = []
    for (var i = 0; i < root.filters.length; i++) {
      var copy = Object.assign({}, root.filters[i])
      copy.enabled = false
      delete copy.customMin
      delete copy.customMax
      next.push(copy)
    }
    root.filters = next
    root.filtersDirty = true
  }

  function nudgeFilter(index, direction) {
    if (index < 0 || index >= root.filters.length) return
    var f = root.filters[index]
    if (!f.id || !f.hasValue || !(f.value > 0)) return
    var b = A.filterBounds(f, root.rollTolerance, root.rollFactor)
    var step = f.minOnly ? 1 : (f.value >= 100 ? 5 : f.value >= 20 ? 1 : 0.5)
    var delta = direction > 0 ? step : -step
    var round = function(v) { return f.minOnly ? Math.max(1, Math.round(v)) : Math.max(0, Math.round(v * 10) / 10) }
    var next = root.filters.slice()
    var copy = Object.assign({}, f)
    copy.enabled = true
    copy.customMin = round(b.min + delta)
    if (typeof b.max === "number") {
      copy.customMax = Math.max(copy.customMin, round(b.max + delta))
    } else {
      delete copy.customMax
    }
    next[index] = copy
    root.filters = next
    root.filtersDirty = true
  }

  function toggleTradeStatus() {
    root.tradeStatus = root.tradeStatus === "securable" ? "available" : "securable"
    if (root.item && root.statIds !== null && root.league !== "") search()
  }

  function remainingWaitSeconds(policy) {
    return Math.max(0, Math.ceil(((root.blockedUntil[policy] || 0) - Date.now()) / 1000))
  }

  function waitMessage(policy) {
    var seconds = remainingWaitSeconds(policy)
    return seconds > 0 ? strings.t("error.rateLimited").arg(seconds) : ""
  }

  function startRateLimitCountdown(policy) {
    var seconds = remainingWaitSeconds(policy)
    if (seconds <= 0) {
      stopRateLimitCountdown()
      return
    }
    root.activeRateLimitPolicy = policy
    root.rateLimitSeconds = seconds
    root.status = "error"
    root.message = strings.t("error.rateLimited").arg(seconds)
    rateLimitTimer.restart()
  }

  function stopRateLimitCountdown() {
    rateLimitTimer.stop()
    root.activeRateLimitPolicy = ""
    root.rateLimitSeconds = 0
  }

  Timer {
    id: rateLimitTimer
    interval: 1000
    repeat: true
    onTriggered: {
      if (!root.activeRateLimitPolicy) {
        stopRateLimitCountdown()
        return
      }
      var seconds = root.remainingWaitSeconds(root.activeRateLimitPolicy)
      if (seconds <= 0) {
        stopRateLimitCountdown()
        if (root.status === "error") {
          root.status = "idle"
          root.message = ""
        }
        return
      }
      root.rateLimitSeconds = seconds
      root.message = strings.t("error.rateLimited").arg(seconds)
    }
  }

  function noteRateLimits(response) {
    var policy = response.headers["x-rate-limit-policy"]
    var wait = A.secondsToWait(response.headers)
    if (!policy || wait <= 0) return
    var next = Object.assign({}, root.blockedUntil)
    next[policy] = Math.max(next[policy] || 0, Date.now() + wait * 1000)
    root.blockedUntil = next
  }

  function search(existingSeq) {
    if (!root.item || root.statIds === null || root.league === "") return
    var wait = waitMessage("trade-search-request-limit")
    if (wait !== "") {
      startRateLimitCountdown("trade-search-request-limit")
      return
    }
    var seq = typeof existingSeq === "number" ? existingSeq : ++root.requestSeq
    stopRateLimitCountdown()
    root.filtersDirty = false
    root.listings = []
    root.listingAverage = -1
    root.sameSellerCount = 0
    root.queryId = ""
    root.message = ""
    root.status = "searching"
    var body = JSON.stringify(A.buildQuery(root.item, root.filters, root.tradeStatus, root.game, root.rollFactor, root.rollTolerance, false, root.signedIn))
    http("POST", A.searchUrl(root.league, root.game), body, forThisGame(function(response) {
      noteRateLimits(response)
      if (seq !== root.requestSeq) return
      var result = null
      try { result = JSON.parse(response.body) } catch (e) {}
      if (response.status === 429) {
        if (remainingWaitSeconds("trade-search-request-limit") > 0) {
          startRateLimitCountdown("trade-search-request-limit")
        } else {
          root.status = "error"
          root.message = strings.t("error.rateLimitedNow")
        }
        return
      }
      if (response.status !== 200 || !result) {
        var detail = result && result.error ? String(result.error.message || "") : ""
        root.status = "error"
        root.message = strings.t("error.searchFailed").arg(detail || (response.status ? "HTTP " + response.status : strings.t("error.offline")))
        return
      }
      root.queryId = String(result.id || "")
      root.total = result.total || 0
      var ids = (result.result || []).slice(0, 10)
      if (ids.length === 0) {
        root.status = "done"
        root.message = strings.t("search.none")
        return
      }
      fetchListings(ids, seq)
    }))
  }

  function fetchListings(ids, seq) {
    var wait = waitMessage("trade-fetch-request-limit")
    if (wait !== "") {
      startRateLimitCountdown("trade-fetch-request-limit")
      return
    }
    http("GET", A.fetchUrl(ids, root.queryId, root.game), "", forThisGame(function(response) {
      noteRateLimits(response)
      if (seq !== root.requestSeq) return
      var parsed = null
      try { parsed = JSON.parse(response.body) } catch (e) {}
      if (response.status === 429) {
        if (remainingWaitSeconds("trade-fetch-request-limit") > 0) {
          startRateLimitCountdown("trade-fetch-request-limit")
        } else {
          root.status = "error"
          root.message = strings.t("error.rateLimitedNow")
        }
        return
      }
      if (response.status !== 200 || !parsed) {
        var detail = parsed && parsed.error ? String(parsed.error.message || "") : ""
        root.status = "error"
        root.message = strings.t("error.searchFailed").arg(detail || (response.status ? "HTTP " + response.status : strings.t("error.offline")))
        return
      }
      var results = parsed.result || []
      var rows = []
      var sellerCounts = {}
      for (var i = 0; i < results.length; i++) {
        var listing = results[i] && results[i].listing
        if (!listing || !listing.price) continue
        var currency = String(listing.price.currency || "")
        var amount = Number(listing.price.amount) || 0
        var each = currency === root.unit ? 1 : (root.currencyChaos[root.currencyNames[currency]] || -1)
        var seller = String((listing.account && listing.account.name) || "")
        if (seller) sellerCounts[seller] = (sellerCounts[seller] || 0) + 1
        rows.push({
          amount: amount,
          currency: currency,
          currencyName: String(root.currencyNames[currency] || currency),
          chaos: each < 0 ? -1 : each * amount,
          indexed: String(listing.indexed || ""),
          seller: seller,
          sellerCount: 0
        })
      }
      var maxSame = 0
      for (var s = 0; s < rows.length; s++) {
        var count = rows[s].seller ? (sellerCounts[rows[s].seller] || 0) : 0
        rows[s].sellerCount = count
        if (count > maxSame) maxSame = count
      }
      root.sameSellerCount = maxSame
      root.listings = rows
      root.listingAverage = A.averageOf(rows)
      var currencies = []
      for (var r = 0; r < rows.length; r++)
        if (currencies.indexOf(rows[r].currency) < 0) currencies.push(rows[r].currency)
      fetchIcons(currencies)
      root.status = "done"
    }))
  }

  // Opens the trade site on the panel's current stats, ticked and unticked
  // alike, rather than on the last search, which may predate a change.
  function openTrade() {
    if (!root.item || root.league === "") return
    Quickshell.execDetached(["xdg-open", A.tradeUrl(root.league, A.buildQuery(root.item, root.filters, root.tradeStatus, root.game, root.rollFactor, root.rollTolerance), root.game)])
  }

  // ---- Placement ---------------------------------------------------------------

  // Asks Hyprland where the cursor is, then opens on that monitor with the
  // cursor just inside the panel's corner, so it's hovered from the start.
  function placeAtCursor(then) {
    run(["sh", "-c", 'printf "{\\"cursor\\":"; hyprctl -j cursorpos; printf ",\\"monitors\\":"; hyprctl -j monitors; printf "}"'], "", function(output) {
      var info = null
      try { info = JSON.parse(output) } catch (e) {}
      var monitors = (info && info.monitors) || []
      var cursor = (info && info.cursor) || null
      var chosen = null
      for (var i = 0; i < monitors.length; i++) {
        var m = monitors[i]
        var rect = logicalRect(m)
        var inside = cursor && cursor.x >= rect.x && cursor.x < rect.x + rect.width && cursor.y >= rect.y && cursor.y < rect.y + rect.height
        if (inside || (!cursor && m.focused)) { chosen = m; break }
      }
      if (!chosen && monitors.length > 0) chosen = monitors[0]
      if (chosen) {
        root.monitorRect = logicalRect(chosen)
        for (var s = 0; s < Quickshell.screens.length; s++)
          if (Quickshell.screens[s].name === chosen.name) root.targetScreen = Quickshell.screens[s]
      }
      root.anchorPoint = cursor ? Qt.point(cursor.x, cursor.y)
        : Qt.point(root.monitorRect.x + root.monitorRect.width / 2, root.monitorRect.y + root.monitorRect.height / 3)
      then()
    })
  }

  function logicalRect(monitor) {
    var scale = monitor.scale || 1
    var width = monitor.width, height = monitor.height
    if ((monitor.transform || 0) % 2 === 1) { var swap = width; width = height; height = swap }
    return Qt.rect(monitor.x, monitor.y, Math.round(width / scale), Math.round(height / scale))
  }

  // ---- The panel ---------------------------------------------------------------

  PricePanel {
    host: root
    strings: strings
  }
}
