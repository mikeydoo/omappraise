import Quickshell
import Quickshell.Wayland
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import qs.Commons
import qs.Commons as Commons
import "lib/Appraise.js" as A

// The price check panel: a layer-shell surface on the overlay layer, so it
// draws above the game without being a window that takes focus. It takes the
// keyboard only when clicked.
//
// Until you press inside it, it closes once the pointer leaves, or after a few
// seconds when the pointer never arrives, so the game is never left covered.
// A press pins it, since refining the search can shrink it out from under the
// cursor; from then on only a press outside closes it. A layer surface never
// sees a press outside itself (and keyboard focus follows the mouse, so losing
// it means nothing), so the surface always covers the screen and its input
// mask decides what it catches: just the card at first, so the game gets every
// other click and hover, and the whole screen once pinned, so a press beside
// the card closes it. Changing the mask, unlike the surface's size, doesn't
// remap it, so pinning doesn't flicker.
PanelWindow {
  id: window

  required property var host
  required property var strings

  // Everything in the card is drawn this much bigger than the shell's own
  // sizes, so prices read at a glance over the game (configurable in Settings).
  readonly property real textScale: host.panelScale
  function px(size) { return Math.round(size * textScale) }
  function sp(size) { return Math.round(Style.space(size) * textScale) }

  readonly property int panelWidth: sp(460)
  readonly property int edge: Style.gapsOut + Style.spacing.lg

  visible: host.opened
  screen: host.targetScreen
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.namespace: "omappraise"
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
  anchors { top: true; left: true; right: true; bottom: true }
  mask: pinned ? null : cardRegion

  Region { id: cardRegion; item: card }

  // The card is never taller than the screen; past that its contents scroll.
  readonly property int maxCardHeight: Math.max(sp(120), host.monitorRect.height - edge * 2)

  // The cursor starts a little inside the card's top-left corner, kept on
  // screen. Pinned, the card stays put while it shrinks, but moves up when it
  // grows (listings arriving, the help shown) so its bottom stays on screen.
  readonly property int cardLeft: Math.max(edge, Math.min(host.anchorPoint.x - host.monitorRect.x - window.sp(28), host.monitorRect.width - panelWidth - edge))
  readonly property int cardTop: Math.max(edge, Math.min(host.anchorPoint.y - host.monitorRect.y - window.sp(28), host.monitorRect.height - card.height - edge))
  property int pinnedLeft: 0
  property int pinnedTop: 0

  function pin() {
    if (pinned) return
    pinnedLeft = cardLeft
    pinnedTop = cardTop
    pinned = true
    closeTimer.stop()
  }

  readonly property color ink: Commons.Color.popups.text
  readonly property color muted: Commons.Color.muted
  readonly property color accent: Commons.Color.accent
  readonly property color raised: Util.alpha(Commons.Color.popups.text, 0.06)
  readonly property string family: Style.font.menuFamily

  function rarityColor(rarity) {
    switch (rarity) {
    case "Normal": return "#c8c8c8"
    case "Magic": return "#8888ff"
    case "Rare": return "#ffff77"
    case "Unique": return "#d2783a"
    case "Gem": return "#1ba29b"
    case "Currency": return "#c9b98f"
    case "Divination Card": return "#7fc8ff"
    default: return ink
    }
  }

  // The game's unit (chaos, or exalted orbs in PoE 2) up to one divine,
  // divines above it, as traders quote them.
  function priceText(chaos) {
    if (chaos < 0) return ""
    if (host.divine > 0 && chaos >= host.divine)
      return strings.t("price.divine").arg(Commons.I18n.formatNumber(chaos / host.divine, 1))
    return strings.t("price." + host.unit).arg(Commons.I18n.formatNumber(chaos, chaos < 10 ? 1 : 0))
  }

  // The averages' three columns, by trade-site id and poe.ninja name.
  readonly property var averageUnits: [
    { id: "exalted", name: "Exalted Orb" },
    { id: "divine", name: "Divine Orb" },
    { id: "chaos", name: "Chaos Orb" }
  ]

  // A value in the game's unit, as a number of the named currency, from
  // poe.ninja's rates; "" before the rate is in.
  function inCurrency(value, name) {
    if (value < 0) return ""
    var rate = name === host.rules.unitName ? 1 : (host.currencyChaos[name] || 0)
    if (rate <= 0) return ""
    var amount = value / rate
    return Commons.I18n.formatNumber(amount, amount < 1 ? 2 : amount < 10 ? 1 : 0)
  }

  function amountNumber(row) {
    return Commons.I18n.formatNumber(row.amount, row.amount % 1 === 0 ? 0 : 1)
  }

  function amountText(row) {
    var number = amountNumber(row)
    if (row.currency === "chaos") return strings.t("price.chaos").arg(number)
    if (row.currency === "exalted") return strings.t("price.exalted").arg(number)
    if (row.currency === "divine") return strings.t("price.divine").arg(number)
    return number + " × " + row.currencyName
  }

  function age(indexed) {
    var minutes = Math.floor((Date.now() - Date.parse(indexed)) / 60000)
    if (!isFinite(minutes)) return ""
    if (minutes < 1) return strings.t("age.now")
    if (minutes < 60) return strings.tn("age.minutes", minutes).arg(minutes)
    if (minutes < 48 * 60) return strings.tn("age.hours", Math.floor(minutes / 60)).arg(Math.floor(minutes / 60))
    return strings.tn("age.days", Math.floor(minutes / 1440)).arg(Math.floor(minutes / 1440))
  }

  function isStale(indexed) {
    var ms = Date.now() - Date.parse(indexed)
    return isFinite(ms) && ms >= 3 * 24 * 60 * 60 * 1000
  }

  function formatNum(v) {
    return Commons.I18n.formatNumber(v, v % 1 === 0 ? 0 : 1)
  }

  function formatBounds(filter) {
    var b = A.filterBounds(filter, window.host.rollTolerance, window.host.rollFactor)
    if (b.max === undefined) return "≥ " + formatNum(b.min)
    if (b.min === b.max) return "= " + formatNum(b.min)
    return formatNum(b.min) + "–" + formatNum(b.max)
  }

  function kindLabel(kind) {
    var known = ["pseudo", "implicit", "crafted", "fractured", "enchant", "augment", "desecrated", "property"]
    return known.indexOf(kind) >= 0 ? strings.t("kind." + kind) : kind
  }

  // A currency icon, once downloaded; takes no room before.
  component CurrencyIcon: Image {
    property string currency: ""
    property int size: window.sp(28)
    readonly property string file: window.host.icons[currency] || ""
    source: file
    visible: file !== "" && status === Image.Ready
    Layout.preferredWidth: visible ? size : 0
    Layout.preferredHeight: size
    sourceSize: Qt.size(size * 2, size * 2)
    fillMode: Image.PreserveAspectFit
    smooth: true
    mipmap: true
    asynchronous: true
  }

  // A section's title, with a rule to its end and an optional note.
  component SectionTitle: RowLayout {
    id: sectionTitle
    property string label: ""
    property string note: ""
    Layout.fillWidth: true
    spacing: Style.spacing.lg
    Text {
      textFormat: Text.PlainText
      text: sectionTitle.label
      color: window.muted
      font.family: window.family
      font.pixelSize: window.px(Style.font.caption)
      font.bold: true
      font.capitalization: Font.AllUppercase
      font.letterSpacing: 1
    }
    Rectangle {
      Layout.fillWidth: true
      implicitHeight: 1
      color: Util.alpha(window.muted, 0.35)
    }
    Text {
      visible: text !== ""
      textFormat: Text.PlainText
      text: sectionTitle.note
      color: window.muted
      font.family: window.family
      font.pixelSize: window.px(Style.font.caption)
    }
  }

  // One row of the averages: where it's from, then the value in each currency.
  component AverageRow: RowLayout {
    id: averageRow
    property string label: ""
    property real value: -1
    property bool strong: false
    Layout.fillWidth: true
    spacing: Style.spacing.lg
    Text {
      Layout.fillWidth: true
      textFormat: Text.PlainText
      text: averageRow.label
      color: window.muted
      font.family: window.family
      font.pixelSize: window.px(Style.font.bodySmall)
      elide: Text.ElideRight
    }
    Repeater {
      model: window.averageUnits
      delegate: RowLayout {
        id: cell
        required property var modelData
        readonly property string amount: window.inCurrency(averageRow.value, modelData.name)
        Layout.preferredWidth: window.sp(96)
        spacing: Style.spacing.sm
        CurrencyIcon { currency: cell.modelData.id; size: window.sp(36) }
        Text {
          Layout.fillWidth: true
          textFormat: Text.PlainText
          text: cell.amount !== "" ? cell.amount : "–"
          color: averageRow.strong ? window.ink : window.muted
          font.family: window.family
          font.pixelSize: window.px(averageRow.strong ? Style.font.heading : Style.font.subtitle)
          font.bold: averageRow.strong
          elide: Text.ElideRight
        }
      }
    }
  }

  // A compact selectable pill for the inline settings drawer.
  component OptionPill: Rectangle {
    id: pill
    property string label: ""
    property bool active: false
    signal chosen()
    implicitWidth: pillText.implicitWidth + Style.spacing.md * 2
    implicitHeight: pillText.implicitHeight + Style.spacing.xs * 2
    radius: Math.min(4, Style.cornerRadius)
    color: pillTap.pressed ? Style.pressedFill
      : pillHover.hovered ? Style.hoverFill
      : pill.active ? Util.alpha(window.accent, 0.22)
      : Commons.Color.popups.background
    border.width: 1
    border.color: pill.active ? window.accent : Util.alpha(window.muted, 0.35)
    Text {
      id: pillText
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: pill.label
      color: pill.active ? window.accent : window.ink
      font.family: window.family
      font.pixelSize: window.px(Style.font.caption)
      font.bold: pill.active
    }
    HoverHandler { id: pillHover; cursorShape: Qt.PointingHandCursor }
    TapHandler { id: pillTap; onTapped: pill.chosen() }
  }

  onVisibleChanged: {
    hovered = false
    everHovered = false
    pinned = false
    helpVisible = false
    settingsVisible = false
    scroller.contentY = 0
    if (visible) closeTimer.restart()
  }

  Connections {
    target: window.host
    function onItemChanged() { scroller.contentY = 0 }
  }

  property bool hovered: false
  property bool everHovered: false
  property bool helpVisible: false
  property bool settingsVisible: false
  property bool pinned: false

  Timer {
    id: closeTimer
    interval: window.everHovered ? 450 : 5000
    onTriggered: if (!window.hovered && !window.pinned) window.host.dismiss()
  }

  // Pinned, the surface covers the screen and a press beside the card closes it.
  MouseArea {
    anchors.fill: parent
    enabled: window.pinned
    acceptedButtons: Qt.AllButtons
    onPressed: window.host.dismiss()
  }

  Rectangle {
    id: card
    x: window.pinned ? window.pinnedLeft : window.cardLeft
    y: window.pinned ? Math.max(window.edge, Math.min(window.pinnedTop, window.host.monitorRect.height - height - window.edge)) : window.cardTop
    width: window.panelWidth
    height: Math.min(content.implicitHeight + Style.spacing.panelPadding * 2, window.maxCardHeight)
    color: Commons.Color.popups.background
    radius: Style.cornerRadius
    border.width: Math.max(1, Style.normalBorderWidth)
    border.color: Commons.Color.popups.border
    focus: true

    opacity: window.visible ? 1 : 0
    scale: window.visible ? 1 : 0.97
    transformOrigin: Item.TopLeft
    Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut } }

    LayoutMirroring.enabled: Commons.I18n.rightToLeft
    LayoutMirroring.childrenInherit: true

    // A press on the card's own background stays on the card, rather than
    // falling through to the pinned catcher behind it and closing the panel.
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }

    HoverHandler {
      onHoveredChanged: {
        window.hovered = hovered
        if (hovered) {
          window.everHovered = true
          closeTimer.stop()
        } else if (!window.pinned) {
          closeTimer.restart()
        }
      }
    }

    Keys.onPressed: function(event) {
      if (event.key === Qt.Key_Escape || event.key === Qt.Key_Q) window.host.dismiss()
      else if (event.key === Qt.Key_Space) {
        if (window.host.status !== "searching" && window.host.rateLimitSeconds === 0) window.host.search()
      }
      else if (event.key === Qt.Key_O) window.host.openTrade()
      else if (event.text === "?") window.helpVisible = !window.helpVisible
      else return
      event.accepted = true
    }
    // Sees every press inside the card, also those a row or button takes.
    PointHandler {
      onActiveChanged: {
        if (!active) return
        window.pin()
        card.forceActiveFocus()
      }
    }

    Flickable {
      id: scroller
      anchors { fill: parent; margins: Style.spacing.panelPadding }
      contentWidth: width
      contentHeight: content.implicitHeight
      interactive: contentHeight > height
      boundsBehavior: Flickable.StopAtBounds
      clip: true
      ScrollIndicator.vertical: ScrollIndicator {}
      onContentYChanged: if (contentY > 0 && window.visible) window.pin()

      ColumnLayout {
        id: content
        width: scroller.width
        spacing: Style.spacing.xl

        // The item.
        ColumnLayout {
          Layout.fillWidth: true
          spacing: Style.spacing.xxs
          visible: window.host.item !== null

          RowLayout {
            Layout.fillWidth: true
            Text {
              Layout.fillWidth: true
              textFormat: Text.PlainText
              text: window.host.item ? ((window.host.item.stackSize > 1 ? window.host.item.stackSize + " × " : "") + (window.host.item.name || window.host.item.baseType)) : ""
              color: window.rarityColor(window.host.item ? window.host.item.rarity : "")
              font.family: window.family
              font.pixelSize: window.px(Style.font.heading)
              font.bold: true
              elide: Text.ElideRight
            }
            Text {
              textFormat: Text.PlainText
              text: window.host.signedIn ? window.strings.t("header.signedIn").arg(window.host.league) : window.host.league
              color: window.muted
              font.family: window.family
              font.pixelSize: window.px(Style.font.caption)
            }
          }
          Text {
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: {
              var item = window.host.item
              if (!item) return ""
              var parts = []
              if (item.name) parts.push(item.baseType)
              if (item.dps > 0) parts.push(window.formatNum(item.dps) + " DPS")
              if (item.armour > 0) parts.push(item.armour + " AR")
              if (item.evasion > 0) parts.push(item.evasion + " EV")
              if (item.energyShield > 0) parts.push(item.energyShield + " ES")
              if (item.sockets > 0) parts.push(item.sockets + "S")
              if (item.mapIir > 0) parts.push("+" + item.mapIir + "% IIR")
              if (item.mapPackSize > 0) parts.push("+" + item.mapPackSize + "% Pack")
              if (item.mapRevives >= 0) parts.push(item.mapRevives + " Rev")
              if (item.itemLevel > 0) parts.push(window.strings.t("item.level").arg(item.itemLevel))
              if (item.corrupted) parts.push(window.strings.t("item.corrupted"))
              return parts.join("  ·  ")
            }
            visible: text !== ""
            color: window.muted
            font.family: window.family
            font.pixelSize: window.px(Style.font.bodySmall)
            elide: Text.ElideRight
          }
        }

        // The average price, in ex, div and c: poe.ninja's when it has one.
        ColumnLayout {
          Layout.fillWidth: true
          spacing: Style.spacing.md
          visible: window.host.quick.found === true || window.host.listingAverage >= 0

          SectionTitle {
            label: window.strings.t("section.averages")
            note: window.host.item !== null && window.host.item.stackSize > 1 && window.host.quick.found
              ? window.strings.t("ninja.stack").arg(window.priceText(window.host.quick.chaos * window.host.item.stackSize)) : ""
          }
          Rectangle {
            Layout.fillWidth: true
            implicitHeight: averageRows.implicitHeight + Style.spacing.lg * 2
            color: window.raised
            radius: Math.min(4, Style.cornerRadius)
            ColumnLayout {
              id: averageRows
              anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: Style.spacing.lg }
              spacing: Style.spacing.md
              AverageRow {
                visible: window.host.quick.found === true
                label: window.host.quick.from ? window.strings.t("ninja.from") : window.strings.t("ninja.label")
                value: window.host.quick.found ? window.host.quick.chaos : -1
                strong: true
              }
              // poe.ninja has no price for rares and magic items, so those
              // fall back to the listings' mean.
              AverageRow {
                visible: !window.host.quick.found && window.host.listingAverage >= 0
                label: window.strings.tn("average.listings", window.host.listings.length).arg(window.host.listings.length)
                value: window.host.listingAverage
                strong: true
              }
            }
          }
        }

        // The cheapest listings, numbered. Currency and cards priced by
        // poe.ninja skip the search, and the section with it.
        ColumnLayout {
          Layout.fillWidth: true
          spacing: Style.spacing.xs
          visible: window.host.listings.length > 0 || window.host.message !== "" || window.host.signInProblem !== ""
            || window.host.status === "copying" || window.host.status === "searching" || window.host.queryId !== ""

          RowLayout {
            Layout.fillWidth: true
            spacing: Style.spacing.md
            SectionTitle {
              Layout.fillWidth: true
              label: window.strings.t("section.trades")
              note: window.host.queryId !== "" ? window.strings.tn("search.listed", window.host.total).arg(Commons.I18n.formatNumber(window.host.total, 0)) : ""
            }
            Rectangle {
              id: buyoutPill
              readonly property bool buyoutOnly: window.host.tradeStatus === "securable"
              readonly property bool canToggle: window.host.status !== "searching" && window.host.rateLimitSeconds === 0
              implicitWidth: buyoutText.implicitWidth + Style.spacing.md * 2
              implicitHeight: buyoutText.implicitHeight + Style.spacing.xs * 2
              radius: Math.min(4, Style.cornerRadius)
              color: buyoutHover.hovered && canToggle ? Style.hoverFill : buyoutOnly ? Util.alpha(window.accent, 0.22) : window.raised
              border.width: 1
              border.color: buyoutOnly ? window.accent : Util.alpha(window.muted, 0.35)
              opacity: canToggle ? 1 : 0.45
              Text {
                id: buyoutText
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: buyoutPill.buyoutOnly ? window.strings.t("trades.buyout") : window.strings.t("trades.all")
                color: buyoutPill.buyoutOnly ? window.accent : window.muted
                font.family: window.family
                font.pixelSize: window.px(Style.font.caption)
                font.bold: true
              }
              HoverHandler { id: buyoutHover; cursorShape: buyoutPill.canToggle ? Qt.PointingHandCursor : Qt.ArrowCursor }
              TapHandler { enabled: buyoutPill.canToggle; onTapped: window.host.toggleTradeStatus() }
            }
          }

          // Warning when 3+ of the cheapest listings come from the same seller.
          Text {
            Layout.fillWidth: true
            visible: window.host.sameSellerCount >= 3
            textFormat: Text.PlainText
            text: "⚠ " + window.strings.t("trades.sameSeller").arg(window.host.sameSellerCount)
            color: Commons.Color.urgent
            font.family: window.family
            font.pixelSize: window.px(Style.font.caption)
          }

          // A sign-in that stopped working, so searches fell back to the
          // signed-out limits.
          Text {
            Layout.fillWidth: true
            visible: window.host.signInProblem !== ""
            textFormat: Text.PlainText
            text: window.host.signInProblem
            color: Commons.Color.urgent
            font.family: window.family
            font.pixelSize: window.px(Style.font.bodySmall)
            wrapMode: Text.Wrap
          }

          // Progress and problems.
          Text {
            Layout.fillWidth: true
            visible: text !== ""
            textFormat: Text.PlainText
            text: window.host.message !== "" ? window.host.message
              : window.host.status === "copying" ? window.strings.t("status.copying")
              : window.host.status === "searching" ? window.strings.t("status.searching")
              : ""
            color: window.host.status === "error" ? Commons.Color.urgent : window.muted
            font.family: window.family
            font.pixelSize: window.px(Style.font.subtitle)
            wrapMode: Text.Wrap
          }

          Repeater {
            model: window.host.listings
            delegate: Rectangle {
              id: trade
              required property var modelData
              required property int index
              Layout.fillWidth: true
              implicitHeight: tradeRow.implicitHeight + Style.spacing.sm * 2
              radius: Math.min(4, Style.cornerRadius)
              color: index % 2 === 0 ? window.raised : "transparent"
              opacity: window.isStale(trade.modelData.indexed) ? 0.55 : 1.0

              RowLayout {
                id: tradeRow
                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: Style.spacing.md; rightMargin: Style.spacing.md }
                spacing: Style.spacing.lg
                Text {
                  Layout.preferredWidth: window.sp(22)
                  textFormat: Text.PlainText
                  text: (trade.index + 1) + "."
                  color: window.muted
                  font.family: window.family
                  font.pixelSize: window.px(Style.font.bodySmall)
                }
                RowLayout {
                  Layout.preferredWidth: window.sp(150)
                  spacing: Style.spacing.sm
                  CurrencyIcon { id: tradeIcon; currency: trade.modelData.currency; size: window.sp(28) }
                  Text {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: tradeIcon.visible ? window.amountNumber(trade.modelData) : window.amountText(trade.modelData)
                    color: window.ink
                    font.family: window.family
                    font.pixelSize: window.px(Style.font.heading)
                    font.bold: true
                    elide: Text.ElideRight
                  }
                }
                Text {
                  Layout.preferredWidth: window.sp(80)
                  textFormat: Text.PlainText
                  text: trade.modelData.currency !== window.host.unit && trade.modelData.chaos >= 0 ? "≈ " + window.priceText(trade.modelData.chaos) : ""
                  color: window.muted
                  font.family: window.family
                  font.pixelSize: window.px(Style.font.bodySmall)
                }
                Text {
                  Layout.fillWidth: true
                  textFormat: Text.PlainText
                  text: (trade.modelData.sellerCount >= 2 ? trade.modelData.sellerCount + "×  ·  " : "") + window.age(trade.modelData.indexed)
                  color: trade.modelData.sellerCount >= 3 ? Commons.Color.urgent : window.muted
                  font.family: window.family
                  font.pixelSize: window.px(Style.font.bodySmall)
                  horizontalAlignment: Text.AlignRight
                }
              }
            }
          }
        }

        // Stats the search can use; click one to switch it on or off.
        ColumnLayout {
          Layout.fillWidth: true
          spacing: 1
          visible: window.host.filters.length > 0

          SectionTitle {
            Layout.bottomMargin: Style.spacing.xs
            label: window.strings.t("section.stats")
          }
          Repeater {
            model: window.host.filters
            delegate: Rectangle {
              id: row
              required property var modelData
              required property int index
              readonly property bool matched: modelData.id !== ""
              Layout.fillWidth: true
              implicitHeight: rowLayout.implicitHeight + Style.spacing.sm * 2
              radius: Math.min(4, Style.cornerRadius)
              color: rowHover.hovered && matched ? window.raised : "transparent"

              HoverHandler { id: rowHover; cursorShape: row.matched ? Qt.PointingHandCursor : Qt.ArrowCursor }
              TapHandler { onTapped: window.host.toggleFilter(row.index) }

              RowLayout {
                id: rowLayout
                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: Style.spacing.md; rightMargin: Style.spacing.md }
                spacing: Style.spacing.lg

                Rectangle {
                  implicitWidth: window.sp(12)
                  implicitHeight: window.sp(12)
                  radius: Math.min(3, Style.cornerRadius)
                  color: row.modelData.enabled ? window.accent : "transparent"
                  border.width: 1.5
                  border.color: row.modelData.enabled ? window.accent : window.muted
                  opacity: row.matched ? 1 : 0
                }
                Text {
                  Layout.fillWidth: true
                  textFormat: Text.PlainText
                  text: row.modelData.line
                  color: !row.matched ? Util.alpha(window.muted, 0.6) : row.modelData.enabled ? window.ink : window.muted
                  font.family: window.family
                  font.pixelSize: window.px(Style.font.subtitle)
                  font.italic: row.modelData.kind === "pseudo"
                  wrapMode: Text.Wrap
                }
                Text {
                  visible: row.modelData.kind !== "explicit"
                  textFormat: Text.PlainText
                  text: window.kindLabel(row.modelData.kind)
                  color: window.muted
                  font.family: window.family
                  font.pixelSize: window.px(Style.font.caption)
                }
                Rectangle {
                  visible: row.modelData.enabled && row.modelData.hasValue && row.modelData.value > 0
                  implicitWidth: boundText.implicitWidth + Style.spacing.sm * 2
                  implicitHeight: boundText.implicitHeight + Style.spacing.xxs * 2
                  radius: Math.min(3, Style.cornerRadius)
                  color: boundHover.hovered ? Style.hoverFill : "transparent"
                  Text {
                    id: boundText
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: parent.visible ? window.formatBounds(row.modelData) : ""
                    color: window.accent
                    font.family: window.family
                    font.pixelSize: window.px(Style.font.bodySmall)
                  }
                  HoverHandler { id: boundHover; cursorShape: Qt.SizeVerCursor }
                  WheelHandler {
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                    onWheel: function(event) {
                      if (event.angleDelta.y === 0) return
                      window.pin()
                      window.host.nudgeFilter(row.index, event.angleDelta.y > 0 ? 1 : -1)
                      event.accepted = true
                    }
                  }
                }
              }
            }
          }

          // Quick roll-range presets + clear button.
          RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: Style.spacing.md
            spacing: Style.spacing.md
            Repeater {
              model: [
                { key: "stats.exact", tolerance: 0 },
                { key: "stats.strict", tolerance: 0.1 },
                { key: "stats.loose", tolerance: 0.2 }
              ]
              delegate: Rectangle {
                id: presetBtn
                required property var modelData
                readonly property bool active: Math.abs(window.host.rollTolerance - modelData.tolerance) < 0.001
                readonly property bool canRun: window.host.status !== "searching" && window.host.rateLimitSeconds === 0
                Layout.fillWidth: true
                implicitHeight: presetText.implicitHeight + Style.spacing.sm * 2
                radius: Math.min(4, Style.cornerRadius)
                color: !canRun ? window.raised
                  : presetTap.pressed ? Style.pressedFill
                  : presetHover.hovered ? Style.hoverFill
                  : active ? Util.alpha(window.accent, 0.22)
                  : window.raised
                border.width: 1
                border.color: active ? window.accent : Util.alpha(window.muted, 0.35)
                opacity: canRun ? 1 : 0.45

                Text {
                  id: presetText
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: window.strings.t(presetBtn.modelData.key)
                  color: presetBtn.active ? window.accent : window.ink
                  font.family: window.family
                  font.pixelSize: window.px(Style.font.bodySmall)
                  font.bold: true
                }
                HoverHandler { id: presetHover; cursorShape: presetBtn.canRun ? Qt.PointingHandCursor : Qt.ArrowCursor }
                TapHandler { id: presetTap; enabled: presetBtn.canRun; onTapped: window.host.applyRollPreset(presetBtn.modelData.tolerance) }
              }
            }
            Rectangle {
              id: clearBtn
              implicitWidth: clearText.implicitWidth + Style.spacing.lg * 2
              implicitHeight: clearText.implicitHeight + Style.spacing.sm * 2
              radius: Math.min(4, Style.cornerRadius)
              color: clearTap.pressed ? Style.pressedFill : clearHover.hovered ? Style.hoverFill : window.raised
              border.width: 1
              border.color: Util.alpha(window.muted, 0.35)
              Text {
                id: clearText
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: window.strings.t("stats.none")
                color: window.muted
                font.family: window.family
                font.pixelSize: window.px(Style.font.bodySmall)
                font.bold: true
              }
              HoverHandler { id: clearHover; cursorShape: Qt.PointingHandCursor }
              TapHandler { id: clearTap; onTapped: window.host.clearFilters() }
            }
          }
        }

        // What you can do next.
        RowLayout {
          Layout.fillWidth: true
          visible: window.host.item !== null
          spacing: Style.spacing.md
          FooterButton {
            label: "⚙ " + window.strings.t("action.settings")
            textScale: window.textScale
            highlighted: window.settingsVisible
            onActivated: {
              window.pin()
              window.settingsVisible = !window.settingsVisible
            }
          }
          FooterButton {
            visible: !window.host.signedIn
            label: window.strings.t("action.signIn")
            textScale: window.textScale
            onActivated: window.host.launchSignIn()
          }
          Item { Layout.fillWidth: true }
          FooterButton {
            label: window.strings.t("action.search")
            textScale: window.textScale
            enabled: window.host.status !== "searching" && window.host.rateLimitSeconds === 0
            highlighted: window.host.filtersDirty && enabled
            onActivated: window.host.search()
          }
          FooterButton {
            label: window.strings.t("action.trade")
            textScale: window.textScale
            enabled: window.host.item !== null && window.host.league !== ""
            onActivated: window.host.openTrade()
          }
        }

        // Persistent defaults drawer (saved to ~/.config/omappraise/config.json).
        Rectangle {
          Layout.fillWidth: true
          visible: window.settingsVisible
          implicitHeight: settingsCol.implicitHeight + Style.spacing.lg * 2
          radius: Math.min(4, Style.cornerRadius)
          color: window.raised
          border.width: 1
          border.color: Util.alpha(window.muted, 0.35)

          ColumnLayout {
            id: settingsCol
            anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: Style.spacing.lg }
            spacing: Style.spacing.md

            SectionTitle { label: window.strings.t("settings.title") }

            // Default rolls preset
            RowLayout {
              Layout.fillWidth: true
              spacing: Style.spacing.sm
              Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: window.strings.t("settings.preset")
                color: window.muted
                font.family: window.family
                font.pixelSize: window.px(Style.font.caption)
              }
              OptionPill {
                label: window.strings.t("settings.presetMin90")
                active: window.host.defaultPreset === "default"
                onChosen: window.host.updateSetting("defaultPreset", "default")
              }
              OptionPill {
                label: window.strings.t("stats.exact")
                active: window.host.defaultPreset === "exact"
                onChosen: window.host.updateSetting("defaultPreset", "exact")
              }
              OptionPill {
                label: "±10%"
                active: window.host.defaultPreset === "strict"
                onChosen: window.host.updateSetting("defaultPreset", "strict")
              }
              OptionPill {
                label: "±20%"
                active: window.host.defaultPreset === "loose"
                onChosen: window.host.updateSetting("defaultPreset", "loose")
              }
            }

            // Default trade type
            RowLayout {
              Layout.fillWidth: true
              spacing: Style.spacing.sm
              Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: window.strings.t("settings.trade")
                color: window.muted
                font.family: window.family
                font.pixelSize: window.px(Style.font.caption)
              }
              OptionPill {
                label: window.strings.t("trades.buyout")
                active: window.host.tradeStatus === "securable"
                onChosen: window.host.updateSetting("status", "securable")
              }
              OptionPill {
                label: window.strings.t("trades.all")
                active: window.host.tradeStatus === "available"
                onChosen: window.host.updateSetting("status", "available")
              }
              OptionPill {
                label: window.strings.t("settings.tradeOnline")
                active: window.host.tradeStatus === "online"
                onChosen: window.host.updateSetting("status", "online")
              }
            }

            // Startup game
            RowLayout {
              Layout.fillWidth: true
              spacing: Style.spacing.sm
              Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: window.strings.t("settings.game")
                color: window.muted
                font.family: window.family
                font.pixelSize: window.px(Style.font.caption)
              }
              OptionPill {
                label: "PoE 2"
                active: window.host.defaultGameSetting === "poe2"
                onChosen: window.host.updateSetting("defaultGame", "poe2")
              }
              OptionPill {
                label: "PoE 1"
                active: window.host.defaultGameSetting === "poe1"
                onChosen: window.host.updateSetting("defaultGame", "poe1")
              }
            }

            // Panel size
            RowLayout {
              Layout.fillWidth: true
              spacing: Style.spacing.sm
              Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: window.strings.t("settings.scale")
                color: window.muted
                font.family: window.family
                font.pixelSize: window.px(Style.font.caption)
              }
              Repeater {
                model: [1.0, 1.15, 1.3, 1.5]
                delegate: OptionPill {
                  required property var modelData
                  label: modelData + "×"
                  active: Math.abs(window.host.panelScale - modelData) < 0.01
                  onChosen: window.host.updateSetting("textScale", modelData)
                }
              }
            }

            // Account sign in / sign out
            RowLayout {
              Layout.fillWidth: true
              spacing: Style.spacing.sm
              Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: window.strings.t("settings.account") + " · " + (window.host.signedIn ? window.strings.t("settings.signedIn") : window.strings.t("settings.signedOut"))
                color: window.muted
                font.family: window.family
                font.pixelSize: window.px(Style.font.caption)
              }
              OptionPill {
                visible: !window.host.signedIn
                label: window.strings.t("action.signIn")
                active: true
                onChosen: window.host.launchSignIn()
              }
              OptionPill {
                visible: window.host.signedIn
                label: window.strings.t("action.signOut")
                active: false
                onChosen: window.host.signOut()
              }
            }
          }
        }

        // Shortcuts, behind ?.
        GridLayout {
          Layout.fillWidth: true
          visible: window.helpVisible
          columns: 2
          columnSpacing: Style.spacing.xxxl
          rowSpacing: Style.spacing.xs
          Repeater {
            model: ["Ctrl+D", "help.clickKey", "help.spaceKey", "O", "Esc", "?"]
            delegate: Text {
              required property var modelData
              required property int index
              Layout.row: index
              Layout.column: 0
              textFormat: Text.PlainText
              text: modelData.indexOf("help.") === 0 ? window.strings.t(modelData) : modelData
              color: window.accent
              font.family: window.family
              font.pixelSize: window.px(Style.font.bodySmall)
            }
          }
          Repeater {
            model: ["help.check", "help.click", "help.search", "help.trade", "help.close", "help.help"]
            delegate: Text {
              required property var modelData
              required property int index
              Layout.row: index
              Layout.column: 1
              Layout.fillWidth: true
              textFormat: Text.PlainText
              text: window.strings.t(modelData)
              color: window.muted
              font.family: window.family
              font.pixelSize: window.px(Style.font.bodySmall)
              wrapMode: Text.Wrap
            }
          }
        }
      }
    }
  }
}
