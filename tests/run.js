// node tests/run.js — checks lib/Appraise.js against copied items and small
// slices of the PoE 1 and PoE 2 trade sites' stat lists.
"use strict"
const assert = require("assert/strict")
const fs = require("fs")
const path = require("path")
const A = require("../lib/Appraise.js")

const item = name => fs.readFileSync(path.join(__dirname, "items", name), "utf8")

const stats = JSON.stringify({ result: [
    { id: "explicit", entries: [
        { id: "explicit.life", text: "+# to maximum Life", type: "explicit" },
        { id: "explicit.fire", text: "+#% to Fire Resistance", type: "explicit" },
        { id: "explicit.cold", text: "+#% to Cold Resistance", type: "explicit" },
        { id: "explicit.lightning", text: "+#% to Lightning Resistance", type: "explicit" },
        { id: "explicit.chaos", text: "+#% to Chaos Resistance", type: "explicit" },
        { id: "explicit.str", text: "+# to Strength", type: "explicit" },
        { id: "explicit.mana_regen", text: "#% increased Mana Regeneration Rate", type: "explicit" },
        { id: "explicit.local_phys", text: "Adds # to # Physical Damage (Local)", type: "explicit" },
        { id: "explicit.phys", text: "Adds # to # Physical Damage", type: "explicit" },
        { id: "explicit.cost", text: "#% increased Mana Cost of Skills", type: "explicit" },
        { id: "explicit.flask", text: "#% increased Flask Effect Duration", type: "explicit" },
        { id: "explicit.dot", text: "+#% to Damage over Time Multiplier", type: "explicit" },
        { id: "explicit.allocates", text: "Allocates #", type: "explicit", option: { options: [] } }
    ]},
    { id: "implicit", entries: [{ id: "implicit.fire", text: "+#% to Fire Resistance", type: "implicit" }] },
    { id: "crafted", entries: [{ id: "crafted.mana_regen", text: "#% increased Mana Regeneration Rate", type: "crafted" }] }
]})
const ids = A.indexStats(stats)

const tests = {
    "parses a rare ring"() {
        const ring = A.parseItem(item("rare-ring.txt"))
        assert.ok(ring.valid)
        assert.equal(ring.itemClass, "Rings")
        assert.equal(ring.name, "Dusk Loop")
        assert.equal(ring.baseType, "Ruby Ring")
        assert.equal(ring.itemLevel, 80)
        assert.ok(ring.corrupted)
        assert.equal(ring.lines.length, 6)
        assert.deepEqual(ring.lines[0], { text: "+29% to Fire Resistance", kind: "implicit" })
    },

    "parses the advanced copy like the plain one"() {
        const plain = A.parseItem(item("rare-ring.txt"))
        const advanced = A.parseItem(item("rare-ring-advanced.txt"))
        assert.equal(advanced.lines.length, 7)
        for (let i = 0; i < 5; i++) assert.deepEqual(advanced.lines[i], plain.lines[i])
        assert.deepEqual(advanced.lines[5], { text: "12% increased Mana Regeneration Rate", kind: "crafted" })
        assert.equal(advanced.lines[6].text, "-12% to Chaos Resistance")

        const jewel = A.parseItem(item("magic-jewel-advanced.txt"))
        assert.equal(jewel.rarity, "Magic")
        assert.equal(jewel.itemLevel, 55)
        assert.equal(jewel.lines[0].text, "6% increased Flask Effect Duration")
        assert.equal(jewel.lines[1].text, "+6% to Damage over Time Multiplier")
    },

    "parses currency stacks, gems and items without a rarity"() {
        const divine = A.parseItem(item("divine.txt"))
        assert.equal(divine.baseType, "Divine Orb")
        assert.equal(divine.stackSize, 3)

        const gem = A.parseItem(item("gem.txt"))
        assert.equal(gem.baseType, "Vaal Grace")
        assert.equal(gem.gemLevel, 20)
        assert.equal(gem.quality, 20)
        assert.ok(gem.corrupted)

        const viscera = A.parseItem("Item Class: Viscera\nLesser Noble's Head\n--------\nHead\n")
        assert.ok(viscera.valid)
        assert.equal(viscera.baseType, "Lesser Noble's Head")

        const base = A.parseItem("Item Class: Rings\nRarity: Normal\nSuperior Ruby Ring\n--------\nItem Level: 84\n")
        assert.equal(base.baseType, "Ruby Ring")
    },

    "rejects text that isn't an item"() {
        assert.ok(!A.parseItem("hello").valid)
        assert.ok(!A.parseItem("").valid)
        assert.ok(!A.parseItem(null).valid)
    },

    "matches stats by template"() {
        assert.equal(A.templateOf("Adds 10 to 20 Physical Damage").text, "Adds # to # Physical Damage")
        const life = A.matchStat(ids, "+52 to maximum Life", "explicit", false)
        assert.equal(life.id, "explicit.life")
        assert.equal(life.value, 52)
        const local = A.matchStat(ids, "Adds 10 to 20 Physical Damage", "explicit", true)
        assert.equal(local.id, "explicit.local_phys")
        assert.equal(local.value, 15)
        assert.equal(A.matchStat(ids, "Adds 10 to 20 Physical Damage", "explicit", false).id, "explicit.phys")
        const chaos = A.matchStat(ids, "-12% to Chaos Resistance", "explicit", false)
        assert.equal(chaos.id, "explicit.chaos")
        assert.equal(chaos.value, -12)
        assert.equal(A.matchStat(ids, "8% reduced Mana Cost of Skills", "explicit", false).value, -8)
        assert.ok(!A.matchStat(ids, "Something no trade stat says", "explicit", false).matched)
        assert.ok(!("explicit\nAllocates #" in ids))
    },

    "totals resistances and life on rares"() {
        const filters = A.filtersFor(A.parseItem(item("rare-ring-advanced.txt")), ids)
        assert.equal(filters[0].id, "pseudo.pseudo_total_life")
        assert.equal(filters[0].value, 64)  // 52 life + 24 strength / 2
        assert.equal(filters[1].id, "pseudo.pseudo_total_elemental_resistance")
        assert.equal(filters[1].value, 98)  // 29 + 38 + 31, implicit included
        for (const f of filters) {
            if (["explicit.life", "explicit.str", "explicit.cold"].includes(f.id) || f.kind === "implicit" || f.kind === "crafted")
                assert.ok(!f.enabled, f.line + " should start off")
        }
        // The chaos drawback is listed but not searched for.
        assert.ok(filters.some(f => f.line === "-12% to Chaos Resistance" && !f.enabled))
    },

    "leaves instructions and gem text out of the stats"() {
        const jewel = A.filtersFor(A.parseItem(item("magic-jewel-advanced.txt")), ids)
        assert.ok(jewel.every(f => !/\.$/.test(f.line)))
        assert.ok(jewel.every(f => f.enabled))
        assert.deepEqual(A.filtersFor(A.parseItem(item("gem.txt")), ids), [])
    },

    "builds a rare search by category"() {
        const ring = A.parseItem(item("rare-ring.txt"))
        const query = A.buildQuery(ring, A.filtersFor(ring, ids)).query
        assert.equal(query.filters.type_filters.filters.category.option, "accessory.ring")
        assert.ok(!("type" in query))
        // All matched stats are listed; only the ticked ones are active.
        const stats = query.stats[0].filters
        assert.equal(stats.length, 8)
        assert.equal(stats.filter(s => !s.disabled).length, 3)
        assert.deepEqual(stats[0], { id: "pseudo.pseudo_total_life", disabled: false, value: { min: 57.6 } })
        assert.ok(stats.some(s => s.id === "explicit.str" && s.disabled))
    },

    "defaults to instant buyout unless told otherwise"() {
        const ring = A.parseItem(item("rare-ring.txt"))
        assert.equal(A.buildQuery(ring, []).query.status.option, "securable")
        assert.equal(A.buildQuery(ring, [], "available").query.status.option, "available")
        assert.equal(A.buildQuery(ring, [], "nonsense").query.status.option, "securable")
    },

    "links the trade site to the panel's stats"() {
        const ring = A.parseItem(item("rare-ring.txt"))
        const filters = A.filtersFor(ring, ids)
        const before = A.tradeUrl("Hardcore Covens", A.buildQuery(ring, filters))
        assert.ok(before.startsWith("https://www.pathofexile.com/trade/search/Hardcore%20Covens?q="))
        const parsed = JSON.parse(decodeURIComponent(before.split("?q=")[1]))
        assert.deepEqual(parsed, A.buildQuery(ring, filters))

        // Ticking a stat in the panel ticks it in the link.
        const strength = filters.findIndex(f => f.id === "explicit.str")
        filters[strength] = Object.assign({}, filters[strength], { enabled: true })
        const after = JSON.parse(decodeURIComponent(A.tradeUrl("Covens", A.buildQuery(ring, filters)).split("?q=")[1]))
        assert.equal(after.query.stats[0].filters.find(s => s.id === "explicit.str").disabled, false)
    },

    "builds unique and gem searches"() {
        const belt = A.buildQuery(A.parseItem(item("unique-belt.txt")), []).query
        assert.equal(belt.name, "Headhunter")
        assert.equal(belt.type, "Leather Belt")
        assert.equal(belt.filters.misc_filters.filters.corrupted.option, "false")

        const gem = A.buildQuery(A.parseItem(item("gem.txt")), []).query
        assert.equal(gem.type, "Vaal Grace")
        assert.deepEqual(gem.filters.misc_filters.filters, { gem_level: { min: 20 } })
    },

    "picks the league"() {
        assert.equal(A.pickLeague('{"result":[{"id":"Covens","realm":"xbox"},{"id":"Covens","realm":"pc"}]}'), "Covens")
        assert.equal(A.pickLeague("{}"), "")
        assert.equal(A.pickLeague("not json"), "")
    },

    "reads both poe.ninja formats"() {
        const ninja = {}
        A.indexNinja('{"items":[{"id":"divine","name":"Divine Orb"}],"lines":[{"id":"divine","primaryValue":143.7}]}', ninja)
        A.indexNinja(JSON.stringify({ lines: [
            { name: "Headhunter", chaosValue: 31614 },
            { name: "Tabula Rasa", chaosValue: 40, links: 6 },
            { name: "Tabula Rasa", chaosValue: 8 },
            { name: "Vaal Grace", chaosValue: 99, gemLevel: 20, gemQuality: 20, corrupted: true },
            { name: "Vaal Grace", chaosValue: 5, gemLevel: 1, corrupted: true }
        ]}), ninja)
        assert.equal(ninja["Divine Orb"][0].chaos, 143.7)
        const belt = A.quickPrice(ninja, A.parseItem(item("unique-belt.txt")), 143.7)
        assert.equal(belt.chaos, 31614)
        assert.ok(Math.abs(belt.divine - 220) < 0.1)
        assert.equal(A.quickPrice(ninja, A.parseItem(item("gem.txt")), 143.7).chaos, 99)
        assert.ok(!A.quickPrice(ninja, A.parseItem(item("rare-ring.txt")), 143.7).found)
        assert.deepEqual(A.indexNinja("not json", {}), {})
    },

    "splits curl output and waits out the tightest rate limit"() {
        const response = A.splitResponse("HTTP/2 200\r\nX-Rate-Limit-Rules: Ip\r\nX-Rate-Limit-Ip: 5:10:60\r\nX-Rate-Limit-Ip-State: 1:10:0\r\n\r\n{\"id\":\"x\"}")
        assert.equal(response.status, 200)
        assert.equal(response.body, '{"id":"x"}')
        assert.equal(A.secondsToWait(response.headers), 0)

        assert.equal(A.secondsToWait({
            "x-rate-limit-rules": "Account,Ip",
            "x-rate-limit-account": "3:5:60", "x-rate-limit-account-state": "3:5:0",
            "x-rate-limit-ip": "8:10:60,15:60:120", "x-rate-limit-ip-state": "3:10:0,3:60:0"
        }), 5)
        assert.equal(A.secondsToWait({
            "x-rate-limit-rules": "Ip", "x-rate-limit-ip": "5:10:60", "x-rate-limit-ip-state": "6:10:57", "retry-after": "60"
        }), 60)
    },

    "checks the session cookie's shape"() {
        assert.ok(A.looksLikeSession("0123456789abcdef0123456789ABCDEF"))
        assert.ok(!A.looksLikeSession("POESESSID=0123456789abcdef0123456789abcdef"))
        assert.ok(!A.looksLikeSession(""))
    },

    "keeps every translation complete and well-formed"() {
        const dir = path.join(__dirname, "..", "i18n")
        const english = JSON.parse(fs.readFileSync(path.join(dir, "en.json"), "utf8"))
        for (const file of fs.readdirSync(dir)) {
            const strings = JSON.parse(fs.readFileSync(path.join(dir, file), "utf8"))
            for (const key of Object.keys(strings)) assert.ok(key in english, `${file}: ${key} isn't in en.json`)
        }
    }
}

// A slice of the PoE 2 trade site's stat list, which leaves the sign off.
const stats2 = JSON.stringify({ result: [
    { id: "explicit", entries: [
        { id: "explicit.stat_3299347043", text: "# to maximum Life", type: "explicit" },
        { id: "explicit.stat_4080418644", text: "# to Strength", type: "explicit" },
        { id: "explicit.stat_4220027924", text: "#% to Cold Resistance", type: "explicit" },
        { id: "explicit.stat_2923486259", text: "#% to Chaos Resistance", type: "explicit" },
        { id: "explicit.stat_2901986750", text: "#% to all Elemental Resistances", type: "explicit" },
        { id: "explicit.stat_1940865751", text: "Adds # to # Physical Damage", type: "explicit" },
        { id: "explicit.stat_local_phys", text: "Adds # to # Physical Damage (Local)", type: "explicit" },
        { id: "explicit.stat_1509134228", text: "#% increased Physical Damage", type: "explicit" },
        { id: "explicit.stat_681332047", text: "#% increased Attack Speed", type: "explicit" },
        { id: "explicit.stat_attack_speed_local", text: "#% increased Attack Speed (Local)", type: "explicit" },
        { id: "explicit.stat_803737631", text: "# to Accuracy Rating", type: "explicit" },
        { id: "explicit.stat_691932474", text: "# to Accuracy Rating (Local)", type: "explicit" },
        { id: "explicit.stat_armour_local", text: "# to Armour (Local)", type: "explicit" }
    ]},
    { id: "implicit", entries: [{ id: "implicit.stat_2901986750", text: "#% to all Elemental Resistances", type: "implicit" }] },
    { id: "desecrated", entries: [{ id: "desecrated.stat_2923486259", text: "#% to Chaos Resistance", type: "desecrated" }] },
    { id: "rune", entries: [{ id: "rune.stat_1509134228", text: "#% increased Physical Damage", type: "augment" }] }
]})
const ids2 = A.indexStats(stats2)

Object.assign(tests, {
    "falls back to PoE 1 for an unknown game"() {
        assert.equal(A.gameFor("nonsense").id, "poe1")
        assert.equal(A.gameFor("poe2").unit, "exalted")
    },

    "matches PoE 2 stats, which have no sign"() {
        assert.equal(A.matchStat(ids2, "+61 to maximum Life", "explicit", false).id, "explicit.stat_3299347043")
        const chaos = A.matchStat(ids2, "-9% to Chaos Resistance", "explicit", false)
        assert.equal(chaos.id, "explicit.stat_2923486259")
        assert.equal(chaos.value, -9)
        assert.equal(A.matchStat(ids2, "Adds 24 to 51 Physical Damage", "explicit", true).id, "explicit.stat_local_phys")
        // Accuracy is global on helmets/armour, local on weapons; Armour is local on armour.
        assert.equal(A.matchStat(ids2, "+280 to Accuracy Rating", "explicit", "armour.helmet").id, "explicit.stat_803737631")
        assert.equal(A.matchStat(ids2, "+280 to Accuracy Rating", "explicit", "weapon.crossbow").id, "explicit.stat_691932474")
        assert.equal(A.matchStat(ids2, "+50 to Armour", "explicit", "armour.helmet").id, "explicit.stat_armour_local")
        assert.equal(A.matchStat(ids2, "10% increased Attack Speed", "explicit", "armour.gloves").id, "explicit.stat_681332047")
        assert.equal(A.matchStat(ids2, "10% increased Attack Speed", "explicit", "weapon.crossbow").id, "explicit.stat_attack_speed_local")
    },

    "parses PoE 2 runes, desecrated mods and the fractured flag"() {
        const bow = A.parseItem(item("poe2-crossbow.txt"))
        assert.ok(bow.valid && bow.corrupted)
        assert.equal(bow.quality, 20)
        assert.equal(bow.itemLevel, 80)
        assert.deepEqual(bow.lines[0], { text: "18% increased Physical Damage", kind: "augment" })
        assert.ok(!bow.lines.some(l => /Fractured Item|Grants Skill|Requires|Sockets/.test(l.text)))
        assert.equal(A.matchStat(ids2, bow.lines[0].text, "augment", true).id, "rune.stat_1509134228")

        const ring = A.parseItem(item("poe2-rare-ring-advanced.txt"))
        assert.deepEqual(ring.lines[ring.lines.length - 1], { text: "+13% to Chaos Resistance", kind: "desecrated" })
    },

    "totals PoE 2 resistances, without life from strength"() {
        const filters = A.filtersFor(A.parseItem(item("poe2-rare-ring-advanced.txt")), ids2, "poe2")
        assert.ok(!filters.some(f => f.id === "pseudo.pseudo_total_life"))
        const elemental = filters.find(f => f.id === "pseudo.pseudo_total_elemental_resistance")
        assert.equal(elemental.value, 41)  // 9 × 3 + 14
        assert.equal(filters.find(f => f.id === "pseudo.pseudo_total_chaos_resistance").value, 13)
        assert.ok(filters.find(f => f.id === "explicit.stat_3299347043").enabled)
        assert.ok(filters.find(f => f.id === "explicit.stat_4080418644").enabled)
        assert.ok(!filters.find(f => f.id === "desecrated.stat_2923486259").enabled)  // Counted in the chaos total.
    },

    "builds PoE 2 searches and addresses"() {
        const bow = A.parseItem(item("poe2-crossbow.txt"))
        const filters = A.filtersFor(bow, ids2, "poe2")
        assert.ok(!filters.find(f => f.kind === "augment").enabled)  // A rune anyone can socket.
        assert.ok(filters.find(f => f.id === "explicit.stat_attack_speed_local").enabled)
        const body = A.buildQuery(bow, filters, "available", "poe2")
        assert.equal(body.query.filters.type_filters.filters.category.option, "weapon.crossbow")

        const base = A.buildQuery(A.parseItem("Item Class: Rings\nRarity: Normal\nPrismatic Ring\n--------\nItem Level: 82\n"), [], "available", "poe2")
        assert.deepEqual(base.query.filters.type_filters.filters.ilvl, { min: 82 })
        assert.ok(!base.query.filters.misc_filters)

        const waystone = A.parseItem(item("poe2-waystone.txt"))
        const waystoneFilters = A.filtersFor(waystone, ids2, "poe2")
        assert.ok(waystoneFilters.every(f => !f.enabled))
        assert.equal(A.buildQuery(waystone, waystoneFilters, "available", "poe2").query.type, "Waystone (Tier 15)")

        assert.equal(A.searchUrl("Conquerors of Wraeclast", "poe2"), "https://www.pathofexile.com/api/trade2/search/poe2/Conquerors%20of%20Wraeclast")
        assert.equal(A.searchUrl("Covens", "poe1"), "https://www.pathofexile.com/api/trade/search/Covens")
        assert.equal(A.fetchUrl(["a", "b"], "q1", "poe2"), "https://www.pathofexile.com/api/trade2/fetch/a,b?query=q1&realm=poe2")
        assert.equal(A.fetchUrl(["a"], "q1"), "https://www.pathofexile.com/api/trade/fetch/a?query=q1")
        assert.ok(A.tradeUrl("Standard", body, "poe2").startsWith("https://www.pathofexile.com/trade2/search/poe2/Standard?q="))
    },

    "picks the PoE 2 league"() {
        const leagues = '{"result":[{"id":"Conquerors of Wraeclast","realm":"poe2"},{"id":"Standard","realm":"poe2"}]}'
        assert.equal(A.pickLeague(leagues, "poe2"), "Conquerors of Wraeclast")
        assert.equal(A.pickLeague(leagues, "poe1"), "")
    },

    "prices PoE 2 exchange items in exalted orbs"() {
        const ninja = {}
        A.indexNinja(JSON.stringify({
            core: { primary: "divine", rates: { exalted: 250, chaos: 20 }, items: [
                { id: "divine", name: "Divine Orb" }, { id: "exalted", name: "Exalted Orb" }, { id: "chaos", name: "Chaos Orb" }
            ]},
            items: [{ id: "uncut-19", name: "Uncut Skill Gem (Level 19)" }, { id: "alch", name: "Orb of Alchemy" }],
            lines: [{ id: "uncut-19", primaryValue: 0.2 }, { id: "alch", primaryValue: 0.004 }]
        }), ninja, "exalted")
        assert.equal(ninja["Divine Orb"][0].chaos, 250)
        assert.equal(ninja["Exalted Orb"][0].chaos, 1)
        assert.equal(ninja["Chaos Orb"][0].chaos, 12.5)
        assert.equal(ninja["Orb of Alchemy"][0].chaos, 1)
        const uncut = A.quickPrice(ninja, A.parseItem(item("poe2-uncut-gem.txt")), 250, "Exalted Orb")
        assert.ok(uncut.found)
        assert.equal(uncut.chaos, 50)
        assert.equal(uncut.divine, 0.2)

        // PoE 1's exchange is in chaos already.
        const poe1 = A.indexNinja('{"core":{"primary":"chaos","rates":{"divine":0.007},"items":[{"id":"chaos","name":"Chaos Orb"}]},"items":[{"id":"x","name":"Orb of Fusing"}],"lines":[{"id":"x","primaryValue":0.5}]}', {}, "chaos")
        assert.equal(poe1["Orb of Fusing"][0].chaos, 0.5)
        assert.equal(poe1["Chaos Orb"][0].chaos, 1)
    }
})

Object.assign(tests, {
    "averages listings with a known rate"() {
        assert.equal(A.averageOf([{ chaos: 10 }, { chaos: 20 }, { chaos: -1 }]), 15)
        assert.equal(A.averageOf([{ chaos: 1 }, { chaos: 10 }, { chaos: 12 }, { chaos: 14 }, { chaos: 500 }]), 12)
        assert.equal(A.averageOf([{ chaos: 1 }, { chaos: 10 }, { chaos: 14 }, { chaos: 500 }]), 12)
        assert.equal(A.averageOf([{ chaos: 42 }]), 42)
        assert.equal(A.averageOf([{ chaos: -1 }]), -1)
        assert.equal(A.averageOf([]), -1)
    },

    "supports configurable roll threshold factor and ± bounds"() {
        assert.equal(A.minimumFor(100), 90)
        assert.equal(A.minimumFor(100, 0.8), 80)
        assert.equal(A.minimumFor(100, 1.0), 100)
        assert.deepEqual(A.boundsFor(61, -1, 0.9), { min: 54.9 })
        assert.deepEqual(A.boundsFor(61, 0), { min: 61, max: 61 })
        assert.deepEqual(A.boundsFor(61, 0.1), { min: 54.9, max: 67.1 })
        assert.deepEqual(A.boundsFor(61, 0.2), { min: 48.8, max: 73.2 })
        const ring = A.parseItem(item("rare-ring.txt"))
        const filters = A.filtersFor(ring, ids)
        const qExact = A.buildQuery(ring, filters, "available", "poe1", 0.9, 0).query
        assert.deepEqual(qExact.stats[0].filters[0].value, { min: 64, max: 64 })
        const qStrict = A.buildQuery(ring, filters, "available", "poe1", 0.9, 0.1).query
        assert.deepEqual(qStrict.stats[0].filters[0].value, { min: 57.6, max: 70.4 })
        const qLoose = A.buildQuery(ring, filters, "available", "poe1", 0.9, 0.2).query
        assert.deepEqual(qLoose.stats[0].filters[0].value, { min: 51.2, max: 76.8 })
    },

    "parses weapon DPS, armour defences, sockets, and builds equipment filters"() {
        const bow = A.parseItem(item("poe2-crossbow.txt"))
        assert.equal(bow.pdps, 259)
        assert.equal(bow.dps, 259)
        assert.equal(bow.sockets, 2)

        const props = A.propertyFiltersFor(bow)
        assert.ok(props.every(f => !f.enabled))
        assert.ok(props.some(f => f.id === "equip.dps" && f.value === 259))
        assert.ok(props.some(f => f.id === "prop.sockets" && f.value === 2))
        assert.ok(props.some(f => f.id === "prop.ilvl" && f.value === 80))

        // Enabling DPS, sockets, and ilvl puts them in PoE 2 equipment_filters / type_filters.
        const enabled = props.map(f => Object.assign({}, f, { enabled: true }))
        const q2 = A.buildQuery(bow, enabled, "securable", "poe2", 0.9, 0.1).query
        assert.equal(q2.status.option, "securable")
        assert.deepEqual(q2.filters.equipment_filters.filters.dps, { min: 233.1, max: 284.9 })
        assert.deepEqual(q2.filters.equipment_filters.filters.rune_sockets, { min: 2 })
        assert.deepEqual(q2.filters.type_filters.filters.ilvl, { min: 80 })
        assert.equal(q2.stats[0].filters.length, 0)

        // Multi-element weapon + armour defences + PoE 1 filter groups + customMin/customMax.
        const chest = A.parseItem("Item Class: Body Armours\nRarity: Rare\nSoul Shroud\nExpert Waxed Jacket\n--------\nArmour: 620 (augmented)\nEvasion Rating: 480 (augmented)\nEnergy Shield: 310 (augmented)\n--------\nSockets: R-G-B-B G\n--------\nItem Level: 82\n")
        assert.equal(chest.armour, 620)
        assert.equal(chest.evasion, 480)
        assert.equal(chest.energyShield, 310)
        assert.equal(chest.sockets, 5)
        const chestFilters = A.propertyFiltersFor(chest).map(f => Object.assign({}, f, { enabled: true }))
        chestFilters[0].customMin = 600
        chestFilters[0].customMax = 650
        const q1 = A.buildQuery(chest, chestFilters, "available", "poe1").query
        assert.deepEqual(q1.filters.armour_filters.filters.ar, { min: 600, max: 650 })
        assert.deepEqual(q1.filters.armour_filters.filters.ev, { min: 432 })
        assert.deepEqual(q1.filters.armour_filters.filters.es, { min: 279 })
        assert.deepEqual(q1.filters.socket_filters.filters.sockets, { min: 5 })
        assert.deepEqual(q1.filters.misc_filters.filters.ilvl, { min: 82 })
    },

    "prices PoE 2 waystones with rarity, corruption, and optional map filters"() {
        const ws = A.parseItem(item("poe2-waystone.txt"))
        assert.equal(ws.mapRevives, 2)
        assert.equal(ws.mapPackSize, 9)
        const props = A.propertyFiltersFor(ws)
        assert.ok(props.every(f => !f.enabled))
        assert.ok(props.find(f => f.id === "map.map_revives" && f.value === 2))
        assert.ok(props.find(f => f.id === "map.map_packsize" && f.value === 9))

        const q = A.buildQuery(ws, props, "available", "poe2", 0.9, -1, false).query
        assert.equal(q.type, "Waystone (Tier 15)")
        assert.equal(q.filters.type_filters.filters.rarity.option, "rare")
        assert.equal(q.filters.misc_filters.filters.corrupted.option, "false")
        assert.ok(!q.filters.map_filters)
        assert.ok(!("stats" in q))

        // Enabling map_iir and map_revives serializes them into map_filters.
        const juiced = A.parseItem("Item Class: Waystones\nRarity: Rare\nDoom Path\nWaystone (Tier 15)\n--------\nMonster Level: 79\nRevives Available: 2 (augmented)\nItem Rarity: +85% (augmented)\nPack Size: +24% (augmented)\nWaystone Drop Chance: +180% (augmented)\n--------\nItem Level: 82\n")
        const jProps = A.propertyFiltersFor(juiced)
        assert.ok(jProps.every(f => !f.enabled))
        const jEnabled = jProps.map(f => (f.id === "map.map_iir" || f.id === "map.map_revives") ? Object.assign({}, f, { enabled: true }) : f)
        const jq = A.buildQuery(juiced, jEnabled, "securable", "poe2").query
        assert.deepEqual(jq.filters.map_filters.filters.map_iir, { min: 76.5 })
        assert.deepEqual(jq.filters.map_filters.filters.map_revives, { min: 2 })

        // Normal waystone sets rarity=normal and does not send ilvl.
        const white = A.parseItem("Item Class: Waystones\nRarity: Normal\nWaystone (Tier 15)\n--------\nItem Level: 82\n")
        const wq = A.buildQuery(white, [], "available", "poe2").query
        assert.equal(wq.filters.type_filters.filters.rarity.option, "normal")
        assert.ok(!wq.filters.type_filters.filters.ilvl)
    },

    "keeps only the trade site's own icon paths"() {
        const real = "/gen/image/WzI1LDE0LHsiZiI6IjJESXRlbXMvQ3VycmVuY3kvQ3VycmVuY3lNb2RWYWx1ZXMiLCJzY2FsZSI6MX1d/ec48896769/CurrencyModValues.png"
        assert.equal(A.iconPath("divine", real), real)
        assert.equal(A.iconPath("divine", "https://example.invalid/x.png"), "")
        assert.equal(A.iconPath("divine", "/gen/image/../../etc/x.png"), "")
        assert.equal(A.iconPath("../divine", real), "")
        assert.equal(A.iconPath("divine", "/gen/image/a b/x.png"), "")
    }
})

let failed = 0
for (const [name, test] of Object.entries(tests)) {
    try {
        test()
        console.log("ok   " + name)
    } catch (error) {
        failed++
        console.log("FAIL " + name + "\n     " + error.message)
    }
}
console.log(failed ? `${failed} failed` : `${Object.keys(tests).length} passed`)
process.exit(failed ? 1 : 0)
