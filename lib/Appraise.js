// The parts of a price check that need no shell, display or network: reading
// the item the game copies, matching its lines to trade stats, building the
// trade search, and reading poe.ninja and the trade site's rate limits.
// Plain functions, so tests/run.js can load this file in node as well.

// ---- Games ------------------------------------------------------------------

// Path of Exile 1 and 2 share one website and one item text format, but each
// has its own trade API, stat list, item classes and poe.ninja economy.
// "unit" is the currency prices are counted in: chaos in PoE 1, exalted orbs
// in PoE 2, where they are what traders quote small prices in.
var GAMES = {
    poe1: {
        id: "poe1",
        tradeApi: "https://www.pathofexile.com/api/trade/",
        tradeSite: "https://www.pathofexile.com/trade/search/",
        realm: "",          // Searches and fetches name no realm: PC is the default.
        leagueRealm: "pc",  // The realm the league list files PC leagues under.
        cacheDir: "",       // Under ~/.cache/omappraise, as before PoE 2 support.
        ninjaApi: "https://poe.ninja/poe1/api/economy/",
        exchangeTypes: ["Currency", "Fragment", "DivinationCard", "Essence", "Fossil", "Oil", "Omen", "Tattoo", "Resonator", "DeliriumOrb", "Artifact", "Scarab"],
        stashTypes: ["UniqueWeapon", "UniqueArmour", "UniqueAccessory", "UniqueFlask", "UniqueJewel", "UniqueMap", "UniqueTincture", "UniqueRelic", "SkillGem", "Incubator", "Invitation", "Memory", "Beast", "Vial", "Map"],
        unit: "chaos", unitName: "Chaos Orb",
        lifePerStrength: 0.5,
        qualityAndLevelUnder: "misc_filters"
    },
    poe2: {
        id: "poe2",
        tradeApi: "https://www.pathofexile.com/api/trade2/",
        tradeSite: "https://www.pathofexile.com/trade2/search/poe2/",
        realm: "poe2",
        leagueRealm: "poe2",
        cacheDir: "poe2",
        ninjaApi: "https://poe.ninja/poe2/api/economy/",
        // poe.ninja prices PoE 2's exchange items only; uniques and gems that
        // aren't uncut or lineage gems are priced by their trade listings.
        exchangeTypes: ["Currency", "Fragments", "Runes", "Essences", "SoulCores", "Idols", "Abyss", "Expedition", "Delirium", "Breach", "Ritual", "Verisium", "UncutGems", "LineageSupportGems"],
        stashTypes: [],
        unit: "exalted", unitName: "Exalted Orb",
        // Strength doesn't count towards total life on the PoE 2 trade site.
        lifePerStrength: 0,
        qualityAndLevelUnder: "type_filters"
    }
}

function gameFor(id) { return GAMES[id] || GAMES.poe1 }

// ---- Item text --------------------------------------------------------------

var FLAGS = ["Corrupted", "Mirrored", "Unidentified", "Split", "Fractured Item"]
// PoE 2 tags a socketed rune's or soul core's stats "(rune)"; the trade site
// files them under "augment".
var TAG = /\s*\((implicit|crafted|fractured|enchant|scourge|crucible|rune|desecrated)\)$/
var RANGE = /\((-?\d+(?:\.\d+)?)-(-?\d+(?:\.\d+)?)\)/g
var PROPERTY = /^[A-Z][A-Za-z' ]{1,40}: /

function leadingNumber(text) {
    var match = /(\d[\d,.\s]*)/.exec(text || "")
    return match ? parseInt(match[1].replace(/[,.\s]/g, ""), 10) || 0 : 0
}

function leadingFloat(text) {
    var match = /(\d+(?:\.\d+)?)/.exec(text || "")
    return match ? parseFloat(match[1]) || 0 : 0
}

function damageAverage(text) {
    var total = 0
    var re = /(\d+(?:\.\d+)?)-(\d+(?:\.\d+)?)/g
    var m
    while ((m = re.exec(text || "")) !== null) {
        total += (parseFloat(m[1]) + parseFloat(m[2])) / 2
    }
    return total
}

function countSockets(text) {
    var matches = String(text || "").match(/[RGBWAS]/g)
    return matches ? matches.length : 0
}

function afterColon(line) {
    var index = line.indexOf(":")
    return index < 0 ? "" : line.slice(index + 1).trim()
}

// Parses what the game puts on the clipboard for Ctrl+C over an item, in the
// plain form or the advanced one (Ctrl+Alt+C, or advanced mod descriptions
// switched on), which adds "{ Prefix Modifier ... }" headers and roll ranges.
function parseItem(raw) {
    var item = {
        valid: false, itemClass: "", rarity: "", name: "", baseType: "",
        itemLevel: 0, quality: 0, gemLevel: 0, mapTier: 0, stackSize: 1,
        sockets: 0, dps: 0, pdps: 0, edps: 0, armour: 0, evasion: 0, energyShield: 0,
        mapPackSize: 0, mapIir: 0, mapBonus: 0, mapRevives: -1, mapMonsterRarity: 0, mapMonsterEff: 0,
        corrupted: false, mirrored: false, unidentified: false, lines: []
    }
    var physAvg = 0, eleAvg = 0, chaosAvg = 0, aps = 0
    var sections = [[]]
    var rows = String(raw || "").replace(/\r\n/g, "\n").split("\n")
    for (var r = 0; r < rows.length; r++) {
        var row = rows[r].trim()
        if (row === "--------") sections.push([])
        else if (row !== "") sections[sections.length - 1].push(row)
    }

    // The header: item class, rarity (some items, Viscera for one, have
    // none), then the name and base type.
    var header = sections[0]
    if (header.length < 2 || header[0].indexOf("Item Class:") !== 0) return item
    item.itemClass = afterColon(header[0])
    var hasRarity = header[1].indexOf("Rarity:") === 0
    item.rarity = hasRarity ? afterColon(header[1]) : ""
    var names = header.slice(hasRarity ? 2 : 1)
    if (names.length === 0) return item
    if ((item.rarity === "Rare" || item.rarity === "Unique") && names.length >= 2) {
        item.name = names[0]
        item.baseType = names[1]
    } else {
        item.baseType = names[0]
    }
    if (item.rarity === "Normal") item.baseType = item.baseType.replace(/^(Superior|Synthesised) /, "")

    for (var s = 1; s < sections.length; s++) {
        var section = sections[s]
        if (section.length === 0) continue
        var first = section[0]
        if (/^(Requirements|Note):/.test(first)) continue
        if (first.indexOf("Sockets:") === 0) {
            item.sockets = countSockets(afterColon(first))
            continue
        }
        if (section.length === 1 && FLAGS.indexOf(first) >= 0) {
            if (first === "Corrupted") item.corrupted = true
            if (first === "Mirrored") item.mirrored = true
            if (first === "Unidentified") item.unidentified = true
            continue
        }

        var properties = false
        for (var p = 0; p < section.length; p++) {
            var line = section[p]
            if (line.indexOf("Item Level:") === 0) { item.itemLevel = leadingNumber(afterColon(line)); properties = true }
            else if (line.indexOf("Quality:") === 0) { item.quality = leadingNumber(afterColon(line)); properties = true }
            else if (line.indexOf("Stack Size:") === 0) { item.stackSize = Math.max(1, leadingNumber(afterColon(line).split("/")[0])); properties = true }
            else if (line.indexOf("Map Tier:") === 0) { item.mapTier = leadingNumber(afterColon(line)); properties = true }
            else if (line.indexOf("Level:") === 0 && item.rarity === "Gem") { item.gemLevel = leadingNumber(afterColon(line)); properties = true }
            else if (line.indexOf("Physical Damage:") === 0) { physAvg = damageAverage(afterColon(line)); properties = true }
            else if (line.indexOf("Elemental Damage:") === 0) { eleAvg = damageAverage(afterColon(line)); properties = true }
            else if (line.indexOf("Chaos Damage:") === 0) { chaosAvg = damageAverage(afterColon(line)); properties = true }
            else if (line.indexOf("Attacks per Second:") === 0) { aps = leadingFloat(afterColon(line)); properties = true }
            else if (line.indexOf("Armour:") === 0) { item.armour = leadingNumber(afterColon(line)); properties = true }
            else if (line.indexOf("Evasion Rating:") === 0) { item.evasion = leadingNumber(afterColon(line)); properties = true }
            else if (line.indexOf("Energy Shield:") === 0) { item.energyShield = leadingNumber(afterColon(line)); properties = true }
            else if (line.indexOf("Pack Size:") === 0 || line.indexOf("Monster Pack Size:") === 0) { item.mapPackSize = leadingNumber(afterColon(line)); properties = true }
            else if (line.indexOf("Item Rarity:") === 0) { item.mapIir = leadingNumber(afterColon(line)); properties = true }
            else if (line.indexOf("Waystone Drop Chance:") === 0) { item.mapBonus = leadingNumber(afterColon(line)); properties = true }
            else if (line.indexOf("Revives Available:") === 0) { item.mapRevives = leadingNumber(afterColon(line)); properties = true }
            else if (line.indexOf("Monster Rarity:") === 0) { item.mapMonsterRarity = leadingNumber(afterColon(line)); properties = true }
            else if (line.indexOf("Monster Effectiveness:") === 0) { item.mapMonsterEff = leadingNumber(afterColon(line)); properties = true }
            else if (PROPERTY.test(line)) properties = true
        }
        if (properties) continue

        // In the advanced copy a header says what kind the lines under it are.
        var headerKind = "explicit"
        for (var l = 0; l < section.length; l++) {
            var text = section[l]
            if (text.charAt(0) === "{") {
                headerKind = text.indexOf("Implicit Modifier") >= 0 ? "implicit"
                    : text.indexOf("Crafted") >= 0 ? "crafted"
                    : text.indexOf("Enchant") >= 0 ? "enchant"
                    : text.indexOf("Fractured") >= 0 ? "fractured"
                    : text.indexOf("Desecrated") >= 0 ? "desecrated"
                    : "explicit"
                continue
            }
            // Reminder text, "(Chaos Resistance reduces Chaos Damage taken)".
            if (text.charAt(0) === "(" && text.charAt(text.length - 1) === ")") continue
            var kind = headerKind
            var tag = TAG.exec(text)
            if (tag) {
                kind = tag[1] === "rune" ? "augment" : tag[1]
                text = text.slice(0, tag.index)
            }
            text = text.replace(RANGE, "").replace(" — Unscalable Value", "")
            item.lines.push({ text: text, kind: kind })
        }
    }
    if (aps > 0) {
        if (physAvg > 0) item.pdps = Math.round(physAvg * aps * 10) / 10
        if (eleAvg > 0) item.edps = Math.round(eleAvg * aps * 10) / 10
        var totalAvg = physAvg + eleAvg + chaosAvg
        if (totalAvg > 0) item.dps = Math.round(totalAvg * aps * 10) / 10
    }
    item.valid = true
    return item
}

function title(item) { return item.name || item.baseType }
function isRareOrMagic(item) { return item.rarity === "Rare" || item.rarity === "Magic" }

// ---- Trade stats -------------------------------------------------------------

// The trade site's stat list (api/trade/data/stats) as { "kind\ntext": id }.
function indexStats(json) {
    var ids = {}
    var groups = (JSON.parse(json) || {}).result || []
    for (var g = 0; g < groups.length; g++) {
        var entries = groups[g].entries || []
        for (var e = 0; e < entries.length; e++) {
            var entry = entries[e]
            // Stats that pick an option ("Allocates #") need its id, not a number.
            if (entry.option) continue
            var key = entry.type + "\n" + entry.text
            if (!(key in ids)) ids[key] = entry.id
        }
    }
    return ids
}

function templateOf(line) {
    var values = []
    var text = String(line).replace(/\d+(?:\.\d+)?/g, function(number) {
        values.push(parseFloat(number))
        return "#"
    })
    return { text: text, values: values }
}

// Whether a stat's "(Local)" variant applies to this item category.
// Weapons use local offensive stats (damage, attack speed, accuracy, crit);
// armour uses local defensive stats only (Armour, Evasion, Energy Shield, Block)
// — never weapon-local stats like Accuracy or Attack Speed on helmets/gloves.
// Quivers have no local stats at all.
function isLocalStatFor(categoryOrBool, text) {
    if (typeof categoryOrBool === "boolean") return categoryOrBool
    var cat = String(categoryOrBool || "")
    if (cat.indexOf("weapon.") === 0) return !/Armour|Evasion|Energy Shield|Block/i.test(text)
    if (cat.indexOf("armour.") === 0 && cat !== "armour.quiver") return /Armour|Evasion|Energy Shield|Block/i.test(text)
    return false
}

// Matches one item line to a trade stat. Weapons and armour prefer the
// "(Local)" variant only for stats that are actually local on that slot.
// Ranged stats search for the average.
function matchStat(ids, line, kind, preferLocal) {
    var template = templateOf(line)
    var value = 0
    for (var v = 0; v < template.values.length; v++) value += template.values[v]
    if (template.values.length) value /= template.values.length

    // "-10% to Chaos Resistance" is filed under "+#%", and "reduced" under
    // "increased", with the value negated.
    var candidates = [{ text: template.text, sign: 1 }]
    if (template.text.indexOf("-#") === 0) candidates.push({ text: "+" + template.text.slice(1), sign: -1 })
    var opposites = [["reduced", "increased"], ["less", "more"]]
    for (var o = 0; o < opposites.length; o++) {
        if (template.text.indexOf(" " + opposites[o][0] + " ") >= 0)
            candidates.push({ text: template.text.replace(" " + opposites[o][0] + " ", " " + opposites[o][1] + " "), sign: -1 })
    }
    // PoE 2's stat list leaves the sign off: "+52 to maximum Life" is "# to maximum Life".
    for (var n = candidates.length - 1; n >= 0; n--) {
        if (candidates[n].text.charAt(0) === "+")
            candidates.splice(n + 1, 0, { text: candidates[n].text.slice(1), sign: candidates[n].sign })
    }

    for (var c = 0; c < candidates.length; c++) {
        var useLocal = isLocalStatFor(preferLocal, candidates[c].text)
        var texts = useLocal ? [candidates[c].text + " (Local)", candidates[c].text] : [candidates[c].text]
        for (var t = 0; t < texts.length; t++) {
            var id = ids[kind + "\n" + texts[t]]
            if (!id) continue
            return { matched: true, id: id, text: texts[t], value: value * candidates[c].sign, hasValue: template.values.length > 0 }
        }
    }
    return { matched: false, id: "", text: "", value: 0, hasValue: false }
}

// ---- Trade search ------------------------------------------------------------

var CATEGORIES = {
    "Rings": "accessory.ring", "Amulets": "accessory.amulet", "Belts": "accessory.belt",
    "Trinkets": "accessory.trinket", "Helmets": "armour.helmet", "Body Armours": "armour.chest",
    "Gloves": "armour.gloves", "Boots": "armour.boots", "Shields": "armour.shield",
    "Quivers": "armour.quiver", "Jewels": "jewel.base", "Abyss Jewels": "jewel.abyss",
    "Bows": "weapon.bow", "Claws": "weapon.claw", "Daggers": "weapon.basedagger",
    "Rune Daggers": "weapon.runedagger", "One Hand Axes": "weapon.oneaxe",
    "One Hand Swords": "weapon.basesword", "Thrusting One Hand Swords": "weapon.rapier",
    "One Hand Maces": "weapon.basemace", "Sceptres": "weapon.sceptre", "Staves": "weapon.basestaff",
    "Warstaves": "weapon.warstaff", "Two Hand Axes": "weapon.twoaxe", "Two Hand Maces": "weapon.twomace",
    "Two Hand Swords": "weapon.twosword", "Wands": "weapon.wand", "Fishing Rods": "weapon.rod",
    "Life Flasks": "flask", "Mana Flasks": "flask", "Hybrid Flasks": "flask", "Utility Flasks": "flask",
    "Tinctures": "tincture", "Maps": "map"
}

// PoE 2's item classes and trade categories. Waystones aren't here: their
// base type, "Waystone (Tier 15)", already says the tier.
var CATEGORIES2 = {
    "Rings": "accessory.ring", "Amulets": "accessory.amulet", "Belts": "accessory.belt",
    "Helmets": "armour.helmet", "Body Armours": "armour.chest", "Gloves": "armour.gloves", "Boots": "armour.boots",
    "Quivers": "armour.quiver", "Shields": "armour.shield", "Bucklers": "armour.buckler", "Foci": "armour.focus",
    "Jewels": "jewel", "Claws": "weapon.claw", "Daggers": "weapon.dagger", "One Hand Swords": "weapon.onesword",
    "One Hand Axes": "weapon.oneaxe", "One Hand Maces": "weapon.onemace", "Spears": "weapon.spear",
    "Flails": "weapon.flail", "Two Hand Swords": "weapon.twosword", "Two Hand Axes": "weapon.twoaxe",
    "Two Hand Maces": "weapon.twomace", "Quarterstaves": "weapon.warstaff", "Talismans": "weapon.talisman",
    "Bows": "weapon.bow", "Crossbows": "weapon.crossbow", "Wands": "weapon.wand", "Sceptres": "weapon.sceptre",
    "Staves": "weapon.staff", "Traps": "weapon.trap", "Fishing Rods": "weapon.rod",
    "Life Flasks": "flask.life", "Mana Flasks": "flask.mana", "Charms": "flask.charm",
    "Tablet": "map.tablet", "Relics": "sanctum.relic"
}

function categoryFor(item, game) {
    if (gameFor(game).id === "poe2") return CATEGORIES2[item.itemClass] || ""
    if (/Cluster Jewel$/.test(item.baseType)) return "jewel.cluster"
    return CATEGORIES[item.itemClass] || ""
}

function usesLocalStats(item, game) {
    var category = categoryFor(item, game)
    return category.indexOf("weapon.") === 0 || category.indexOf("armour.") === 0
}

// Search for at least `factor` (default 90%) of a roll, so slightly worse copies count.
function minimumFor(value, factor) {
    var scale = typeof factor === "number" && factor > 0 ? factor : 0.9
    return Math.floor(value * scale * 10) / 10
}

// Bounds for a stat value: when `tolerance` is >= 0 (0 = exact, 0.1 = ±10%,
// 0.2 = ±20%), returns both min and max; otherwise min-only at `rollFactor`.
function boundsFor(value, tolerance, rollFactor) {
    if (typeof tolerance === "number" && tolerance >= 0) {
        if (tolerance === 0) return { min: value, max: value }
        return {
            min: Math.floor(value * (1 - tolerance) * 10 + 1e-9) / 10,
            max: Math.ceil(value * (1 + tolerance) * 10 - 1e-9) / 10
        }
    }
    return { min: minimumFor(value, rollFactor) }
}

// How much each resistance line adds to the fire, cold, lightning, chaos totals.
var RESISTANCES = {
    "+#% to Fire Resistance": [1, 0, 0, 0],
    "+#% to Cold Resistance": [0, 1, 0, 0],
    "+#% to Lightning Resistance": [0, 0, 1, 0],
    "+#% to Chaos Resistance": [0, 0, 0, 1],
    "+#% to all Elemental Resistances": [1, 1, 1, 0],
    "+#% to Fire and Cold Resistances": [1, 1, 0, 0],
    "+#% to Fire and Lightning Resistances": [1, 0, 1, 0],
    "+#% to Cold and Lightning Resistances": [0, 1, 1, 0],
    "+#% to Fire and Chaos Resistances": [1, 0, 0, 1],
    "+#% to Cold and Chaos Resistances": [0, 1, 0, 1],
    "+#% to Lightning and Chaos Resistances": [0, 0, 1, 1]
}

// A stat's text with its sign, as PoE 1 writes it, so one table fits both games.
function signed(text) {
    return /^#%? to /.test(text) ? "+" + text : text
}

function strengthFrom(text, value) {
    text = signed(text)
    return text === "+# to Strength" || text === "+# to all Attributes" || text.indexOf("+# to Strength and ") === 0 ? value : 0
}

// Matches the item's lines to trade stats and switches on the ones worth
// searching: explicit and fractured mods, not crafted ones anyone can put back
// cheaply. Resistances search as one elemental total and life with strength
// as total life, like the trade site's own pseudo stats.
function filtersFor(item, ids, game) {
    var filters = []
    var rules = gameFor(game)
    if (item.rarity === "Gem") return filters  // Its text is a description, not stats.
    var local = categoryFor(item, game)
    // A waystone or map sells for its tier, rarity, and map properties; its mods start unticked.
    var searchStats = isRareOrMagic(item) && item.itemClass !== "Waystones" && item.itemClass !== "Maps"
    var resist = [0, 0, 0, 0], resistanceLines = 0, resistanceRows = []
    var life = 0, strength = 0, lifeRow = -1, strengthRows = []

    for (var i = 0; i < item.lines.length; i++) {
        var line = item.lines[i]
        var match = matchStat(ids, line.text, line.kind, local)
        // Unmatched lines outside a rare's stats are flavour text, and
        // sentences ("Place into an allocated Jewel Socket.") are instructions.
        if (!match.matched && line.kind === "explicit" && !searchStats) continue
        if (!match.matched && /\.$/.test(line.text)) continue

        if (match.matched) {
            var stat = signed(match.text)
            var share = RESISTANCES[stat]
            if (share) {
                for (var k = 0; k < 4; k++) resist[k] += share[k] * match.value
                resistanceLines++
                resistanceRows.push(filters.length)
            }
            if (stat === "+# to maximum Life") { life += match.value; lifeRow = filters.length }
            var str = rules.lifePerStrength > 0 ? strengthFrom(stat, match.value) : 0
            if (str > 0) { strength += str; strengthRows.push(filters.length) }
        }
        filters.push({
            line: line.text, kind: line.kind, id: match.id, value: match.value, hasValue: match.hasValue,
            enabled: searchStats && match.matched && (line.kind === "explicit" || line.kind === "fractured" || line.kind === "desecrated")
        })
    }
    if (!searchStats) return filters

    var totals = []
    function total(text, id, value) {
        totals.push({ line: text, kind: "pseudo", id: id, value: value, hasValue: true, enabled: true })
    }
    if (lifeRow >= 0 && strength > 0) {
        for (var f = 0; f < filters.length; f++)
            if (filters[f].id && / to maximum Life$/.test(filters[f].line)) {
                filters[f].enabled = false
                filters[f].coveredByPseudo = true
            }
        for (var s = 0; s < strengthRows.length; s++) {
            filters[strengthRows[s]].enabled = false
            filters[strengthRows[s]].coveredByPseudo = true
        }
        var totalLife = life + Math.floor(strength * rules.lifePerStrength)
        total("+" + totalLife + " total maximum Life", "pseudo.pseudo_total_life", totalLife)
    }
    var elemental = resist[0] + resist[1] + resist[2]
    if (resistanceLines >= 2 && elemental > 0) {
        for (var r = 0; r < resistanceRows.length; r++) {
            filters[resistanceRows[r]].enabled = false
            filters[resistanceRows[r]].coveredByPseudo = true
        }
        total("+" + elemental + "% total Elemental Resistance", "pseudo.pseudo_total_elemental_resistance", elemental)
        if (resist[3] > 0)
            total("+" + resist[3] + "% total to Chaos Resistance", "pseudo.pseudo_total_chaos_resistance", resist[3])
    }
    return totals.concat(filters)
}

// Which sellers count: the trade site's status options. Defaults to instant
// buyout ("securable") so in-person price-fixers don't skew prices.
var STATUSES = ["securable", "available", "onlineleague", "online", "any"]

function statusOrDefault(status) {
    return STATUSES.indexOf(status) >= 0 ? status : "securable"
}

// Optional equipment, waystone & base property filter rows (DPS, defences,
// map properties, ilvl, sockets), all unticked by default for 1-click toggling.
function propertyFiltersFor(item) {
    var extra = []
    if (!item || item.rarity === "Gem" || item.rarity === "Currency" || item.rarity === "Divination Card")
        return extra
    function add(line, id, value, minOnly) {
        extra.push({ line: line, kind: "property", id: id, value: value, hasValue: true, enabled: false, minOnly: !!minOnly })
    }
    if (item.itemClass === "Waystones") {
        if (item.rarity === "Normal") return extra
        if (item.mapRevives > 0) add("Revives Available: " + item.mapRevives, "map.map_revives", item.mapRevives, true)
        if (item.mapIir > 0) add("Item Rarity: +" + item.mapIir + "%", "map.map_iir", item.mapIir, false)
        if (item.mapPackSize > 0) add("Pack Size: +" + item.mapPackSize + "%", "map.map_packsize", item.mapPackSize, false)
        if (item.mapMonsterRarity > 0) add("Monster Rarity: +" + item.mapMonsterRarity + "%", "map.map_rare_monsters", item.mapMonsterRarity, false)
        if (item.mapMonsterEff > 0) add("Monster Effectiveness: +" + item.mapMonsterEff + "%", "map.map_magic_monsters", item.mapMonsterEff, false)
        if (item.mapBonus > 0) add("Waystone Drop Chance: +" + item.mapBonus + "%", "map.map_bonus", item.mapBonus, false)
        return extra
    }
    if (item.itemClass === "Maps") return extra
    if (item.dps > 0) add(item.dps + " Total DPS", "equip.dps", item.dps, false)
    if (item.pdps > 0 && item.pdps !== item.dps) add(item.pdps + " Physical DPS", "equip.pdps", item.pdps, false)
    if (item.edps > 0 && item.edps !== item.dps) add(item.edps + " Elemental DPS", "equip.edps", item.edps, false)
    if (item.armour > 0) add(item.armour + " Armour", "equip.ar", item.armour, false)
    if (item.evasion > 0) add(item.evasion + " Evasion", "equip.ev", item.evasion, false)
    if (item.energyShield > 0) add(item.energyShield + " Energy Shield", "equip.es", item.energyShield, false)
    if (item.sockets > 0) add(item.sockets + " Sockets", "prop.sockets", item.sockets, true)
    if (item.itemLevel > 0 && isRareOrMagic(item)) add("Item Level " + item.itemLevel, "prop.ilvl", item.itemLevel, true)
    return extra
}

// Resolves a filter's effective { min, max } bounds, respecting manual wheel
// nudges (`customMin`/`customMax`), `minOnly` integer properties, and presets.
function filterBounds(filter, rollTolerance, rollFactor) {
    if (typeof filter.customMin === "number") {
        var out = { min: filter.customMin }
        if (typeof filter.customMax === "number") out.max = filter.customMax
        return out
    }
    if (filter.minOnly) return { min: filter.value }
    return boundsFor(filter.value, rollTolerance, rollFactor)
}

// The body of a POST to api/trade/search/<league>. When `includeDisabled` is
// false (used for API searches), unticked stats and an empty stats group are
// omitted so they don't count against GGG's signed-out filter complexity limit.
// When `signedIn` is false and stats are enabled on a Unique, `misc_filters.corrupted`
// is omitted too because GGG's signed-out limit rejects `misc_filters` + `stats` together.
function buildQuery(item, filters, status, game, rollFactor, rollTolerance, includeDisabled, signedIn) {
    var keepDisabled = includeDisabled !== false
    var loggedIn = signedIn !== false
    var rules = gameFor(game)
    var query = { status: { option: statusOrDefault(status) } }
    var typeFilters = {}, miscFilters = {}, mapFilters = {}
    var equipmentFilters = {}, weaponFilters = {}, armourFilters = {}, socketFilters = {}

    if (item.rarity === "Unique") {
        if (item.name) query.name = item.name
        query.type = item.baseType
    } else if (item.itemClass === "Waystones" || item.itemClass === "Maps") {
        query.type = item.baseType
        var r = item.rarity.toLowerCase()
        if (r === "normal" || r === "magic" || r === "rare") typeFilters.rarity = { option: r }
    } else if (isRareOrMagic(item)) {
        var category = categoryFor(item, game)
        if (category) typeFilters.category = { option: category }
        else query.type = item.baseType
        if (item.unidentified) query.type = item.baseType
    } else {
        query.type = item.baseType
    }
    // PoE 2 files item level and quality with the item's type, PoE 1 under misc.
    var levelFilters = rules.qualityAndLevelUnder === "type_filters" ? typeFilters : miscFilters
    if (item.rarity === "Normal" && item.itemLevel > 0 && item.itemClass !== "Waystones" && item.itemClass !== "Maps")
        levelFilters.ilvl = { min: item.itemLevel }

    if (item.rarity === "Gem") {
        if (item.gemLevel > 0) miscFilters.gem_level = { min: item.gemLevel }
        // Quality up to 20 is a cheap fix for the buyer; only more is worth paying for.
        if (item.quality > 20) levelFilters.quality = { min: item.quality }
    }
    // Corrupted uniques, gems, and waystones sell very differently from uncorrupted ones.
    if ((item.rarity === "Unique" || item.rarity === "Gem") && !item.corrupted)
        miscFilters.corrupted = { option: "false" }
    if (item.itemClass === "Waystones")
        miscFilters.corrupted = { option: item.corrupted ? "true" : "false" }
    if (item.mapTier > 0) mapFilters.map_tier = { min: item.mapTier, max: item.mapTier }

    // Every stat the trade site knows goes in, the unticked ones switched
    // off, so the search opened on the trade site lists all of the item's
    // stats and ticking one there is the same as ticking it in the panel.
    // Equipment/property/map rows (`equip.*`, `prop.*`, `map.*`) map to their native filter groups.
    var stats = []
    for (var i = 0; i < filters.length; i++) {
        var filter = filters[i]
        if (!filter.id) continue
        if (filter.id.indexOf("equip.") === 0 || filter.id.indexOf("prop.") === 0 || filter.id.indexOf("map.") === 0) {
            if (!filter.enabled) continue
            var b = filterBounds(filter, rollTolerance, rollFactor)
            if (filter.id === "prop.ilvl") {
                levelFilters.ilvl = { min: Math.round(b.min) }
            } else if (filter.id === "prop.sockets") {
                if (rules.id === "poe2") equipmentFilters.rune_sockets = { min: Math.round(b.min) }
                else socketFilters.sockets = { min: Math.round(b.min) }
            } else if (filter.id.indexOf("map.") === 0) {
                var mkey = filter.id.slice(4)
                mapFilters[mkey] = mkey === "map_revives" ? { min: Math.round(b.min) } : b
            } else {
                var key = filter.id.slice(6)  // dps, pdps, edps, ar, ev, es
                if (rules.id === "poe2") equipmentFilters[key] = b
                else if (key === "dps" || key === "pdps" || key === "edps") weaponFilters[key] = b
                else armourFilters[key] = b
            }
            continue
        }
        if (!keepDisabled && !filter.enabled) continue
        var stat = { id: filter.id, disabled: !filter.enabled }
        // A negative roll is a drawback, so any amount of it is comparable.
        if (filter.hasValue && filter.value > 0) stat.value = filterBounds(filter, rollTolerance, rollFactor)
        stats.push(stat)
    }

    if (!loggedIn && !keepDisabled && item.rarity === "Unique" && stats.length > 0) {
        delete miscFilters.corrupted
    }

    var groups = {}
    if (Object.keys(typeFilters).length) groups.type_filters = { filters: typeFilters }
    if (Object.keys(miscFilters).length) groups.misc_filters = { filters: miscFilters }
    if (Object.keys(mapFilters).length) groups.map_filters = { filters: mapFilters }
    if (Object.keys(equipmentFilters).length) groups.equipment_filters = { filters: equipmentFilters }
    if (Object.keys(weaponFilters).length) groups.weapon_filters = { filters: weaponFilters }
    if (Object.keys(armourFilters).length) groups.armour_filters = { filters: armourFilters }
    if (Object.keys(socketFilters).length) groups.socket_filters = { filters: socketFilters }
    if (Object.keys(groups).length) query.filters = groups

    if (keepDisabled || stats.length > 0) query.stats = [{ type: "and", filters: stats }]
    return { query: query, sort: { price: "asc" } }
}

// The trade site's search page for a query, with the query in the address so
// it shows exactly the panel's stats without spending a search.
function tradeUrl(league, body, game) {
    return gameFor(game).tradeSite + encodeURIComponent(league)
        + "?q=" + encodeURIComponent(JSON.stringify(body))
}

// The trade API's search and fetch addresses; PoE 2's name its realm.
function searchUrl(league, game) {
    var rules = gameFor(game)
    return rules.tradeApi + "search/" + (rules.realm ? rules.realm + "/" : "") + encodeURIComponent(league)
}

function fetchUrl(ids, queryId, game) {
    var rules = gameFor(game)
    return rules.tradeApi + "fetch/" + ids.join(",") + "?query=" + encodeURIComponent(queryId)
        + (rules.realm ? "&realm=" + rules.realm : "")
}

// ---- Leagues, poe.ninja and rate limits --------------------------------------

// The trade site's first league on the game's PC realm, which is the current
// softcore league.
function pickLeague(json, game) {
    var realm = gameFor(game).leagueRealm
    try {
        var leagues = JSON.parse(json).result || []
        for (var i = 0; i < leagues.length; i++)
            if ((leagues[i].realm || "pc") === realm) return leagues[i].id
    } catch (e) {}
    return ""
}

// Adds a poe.ninja overview to `into` ({ name: [lines] }), in the game's
// unit (see GAMES). Exchange overviews (currency, cards) list names under
// "items" and values under "lines", joined by id, in the "core" currency
// named "primary": chaos in PoE 1, divines in PoE 2, with "rates" saying what
// one primary is worth in the others. Stash overviews (uniques, gems) are one
// list, in chaos.
function indexNinja(json, into, unit) {
    var root
    try { root = JSON.parse(json) } catch (e) { return into }
    var lines = root.lines || []
    if (root.items) {
        unit = unit || "chaos"
        var core = root.core || { primary: unit, rates: {}, items: [] }
        var rates = core.rates || {}
        var perPrimary = core.primary === unit ? 1 : (rates[unit] || 0)
        if (perPrimary <= 0) return into  // Can't be put in the game's unit.
        var names = {}
        for (var i = 0; i < root.items.length; i++) names[root.items[i].id] = root.items[i].name
        var priced = {}
        var add = function(name, value) {
            priced[name] = true
            ;(into[name] = into[name] || []).push({ chaos: value * perPrimary, links: 0, gemLevel: 0, gemQuality: 0, corrupted: false, count: 0, exchange: true })
        }
        for (var j = 0; j < lines.length; j++) {
            var name = names[lines[j].id]
            if (name) add(name, lines[j].primaryValue || 0)
        }
        // The core currencies have no line of their own: the primary is
        // worth one, the others one over their rate.
        var coreItems = core.items || []
        for (var c = 0; c < coreItems.length; c++) {
            var item = coreItems[c]
            if (!item.name || priced[item.name] || into[item.name]) continue
            if (item.id === core.primary) add(item.name, 1)
            else if (rates[item.id] > 0) add(item.name, 1 / rates[item.id])
        }
        return into
    }
    for (var k = 0; k < lines.length; k++) {
        var line = lines[k]
        ;(into[line.name] = into[line.name] || []).push({
            chaos: line.chaosValue || 0, links: line.links || 0, gemLevel: line.gemLevel || 0,
            gemQuality: line.gemQuality || 0, corrupted: !!line.corrupted, count: line.count || 0
        })
    }
    return into
}

// poe.ninja's price for an item, in the game's unit ("chaos" holds it, whatever
// the unit is), and in divines.
function quickPrice(ninja, item, divine, unitName) {
    var price = { found: false, chaos: 0, divine: 0, from: false }
    if (isRareOrMagic(item) || item.rarity === "Normal") return price
    if (title(item) === (unitName || "Chaos Orb")) return { found: true, chaos: 1, divine: divine > 0 ? 1 / divine : 0, from: false }

    var lines = ninja[title(item)] || []
    var candidates = []
    if (item.rarity === "Gem") {
        // Gems are priced per level, quality and corruption; take the closest
        // listing that isn't better than this gem.
        var best = -1
        for (var i = 0; i < lines.length; i++) {
            var line = lines[i]
            // PoE 2's lineage gems trade on the exchange, one price per gem.
            if (line.exchange) { candidates = [line]; break }
            if (line.corrupted !== item.corrupted || line.gemLevel !== item.gemLevel || line.gemQuality > item.quality) continue
            if (line.gemQuality > best) { best = line.gemQuality; candidates = [line] }
        }
    } else {
        // Five- and six-linked uniques sell for their links.
        for (var j = 0; j < lines.length; j++) if (lines[j].links < 5) candidates.push(lines[j])
    }
    if (candidates.length === 0) return price
    var chaos = candidates[0].chaos
    for (var c = 1; c < candidates.length; c++) chaos = Math.min(chaos, candidates[c].chaos)
    return { found: true, chaos: chaos, divine: divine > 0 ? chaos / divine : 0, from: candidates.length > 1 }
}

// curl -i output, split into lower-cased headers and the body. Only the last
// response counts, so a redirect or "100 Continue" before it is skipped.
function splitResponse(output) {
    var text = String(output || "").replace(/\r\n/g, "\n")
    var headers = {}, status = 0, body = text
    while (/^HTTP\/[\d.]+ \d+/.test(body)) {
        var end = body.indexOf("\n\n")
        var head = end < 0 ? body : body.slice(0, end)
        body = end < 0 ? "" : body.slice(end + 2)
        var rows = head.split("\n")
        status = parseInt(rows[0].split(" ")[1], 10) || 0
        headers = {}
        for (var i = 1; i < rows.length; i++) {
            var colon = rows[i].indexOf(":")
            if (colon > 0) headers[rows[i].slice(0, colon).trim().toLowerCase()] = rows[i].slice(colon + 1).trim()
        }
    }
    return { status: status, headers: headers, body: body }
}

// How long to wait before the next request. "X-Rate-Limit-Rules: Account,Ip"
// names the rules; each has limits ("5:10:60" is five requests per ten
// seconds, else a minute's lockout) and their use ("X-Rate-Limit-Ip-State").
// Waiting out a full window is kinder than being locked out.
function secondsToWait(headers) {
    var wait = 0
    var rules = String(headers["x-rate-limit-rules"] || "").split(",")
    for (var r = 0; r < rules.length; r++) {
        var rule = rules[r].trim().toLowerCase()
        if (!rule) continue
        var limits = String(headers["x-rate-limit-" + rule] || "").split(",")
        var states = String(headers["x-rate-limit-" + rule + "-state"] || "").split(",")
        for (var i = 0; i < Math.min(limits.length, states.length); i++) {
            var limit = limits[i].split(":"), state = states[i].split(":")
            if (limit.length < 2 || state.length < 3) continue
            wait = Math.max(wait, parseInt(state[2], 10) || 0)
            if ((parseInt(state[0], 10) || 0) >= (parseInt(limit[0], 10) || 1)) wait = Math.max(wait, parseInt(limit[1], 10) || 0)
        }
    }
    return Math.max(wait, parseInt(headers["retry-after"], 10) || 0)
}

function looksLikeSession(value) {
    return /^[0-9a-fA-F]{32}$/.test(String(value || ""))
}

// The median of the listings' prices in the game's unit, leaving out those in a
// currency without a known rate; -1 when none has one. Using the median keeps
// price-fixers and high outliers from skewing the estimate.
function averageOf(rows) {
    var values = []
    for (var i = 0; i < (rows || []).length; i++) {
        if (!(rows[i].chaos >= 0)) continue
        values.push(rows[i].chaos)
    }
    if (values.length === 0) return -1
    values.sort(function(a, b) { return a - b })
    var mid = Math.floor(values.length / 2)
    return values.length % 2 === 1 ? values[mid] : (values[mid - 1] + values[mid]) / 2
}

// A currency's icon path from the trade site's static list, kept only when it
// is one of the site's own generated images, so a strange reply can't point
// the download anywhere else.
function iconPath(id, image) {
    id = String(id || "")
    image = String(image || "")
    if (!/^[a-z0-9-]{1,40}$/.test(id)) return ""
    if (image.length > 400 || image.indexOf("..") >= 0) return ""
    return /^\/gen\/image\/[A-Za-z0-9_=\/-]+\/[A-Za-z0-9_-]+\.png$/.test(image) ? image : ""
}

if (typeof module !== "undefined") {
    module.exports = {
        GAMES: GAMES, gameFor: gameFor, searchUrl: searchUrl, fetchUrl: fetchUrl,
        parseItem: parseItem, title: title, indexStats: indexStats, templateOf: templateOf, matchStat: matchStat,
        categoryFor: categoryFor, minimumFor: minimumFor, boundsFor: boundsFor, filterBounds: filterBounds, propertyFiltersFor: propertyFiltersFor, filtersFor: filtersFor, buildQuery: buildQuery, tradeUrl: tradeUrl, statusOrDefault: statusOrDefault,
        pickLeague: pickLeague, indexNinja: indexNinja, quickPrice: quickPrice, splitResponse: splitResponse,
        secondsToWait: secondsToWait, looksLikeSession: looksLikeSession, averageOf: averageOf, iconPath: iconPath
    }
}
