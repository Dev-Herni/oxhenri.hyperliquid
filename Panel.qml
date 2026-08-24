import QtQuick
import QtQuick.Controls
import Quickshell
import qs.Ui
import qs.Commons
import "Hyperliquid.js" as Hl

Panel {
  id: root
  moduleName: "oxhenri.hyperliquid"
  manageIpc: false

  readonly property var service: bar && bar.shell ? bar.shell.serviceFor("oxhenri.hyperliquid") : null
  readonly property bool serviceReady: !!service
  readonly property bool hasKey: serviceReady && service.keyPresent === true
  readonly property color fg: bar ? bar.foreground : Color.foreground
  readonly property color barFg: bar ? bar.barForeground : Color.foreground
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property color up: "#4ade80"
  readonly property color down: "#f87171"
  readonly property color dim: Qt.darker(fg, 1.4)
  readonly property var spotRows: serviceReady ? Hl.visibleSpot(service.spotBalances) : []

  function pnlColor(v) {
    if (v > 0) return up
    if (v < 0) return down
    return fg
  }

  function barText() {
    if (!serviceReady || !service.ready) return "HL"
    return "HL " + Hl.fmtSignedUsd(service.totalPnl)
  }

  function refresh() {
    if (serviceReady) service.sendCommand({ cmd: "refresh", interval: service.refreshSeconds })
  }

  onOpenedChanged: if (opened) refresh()

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.barText()
    foreground: root.hasKey && root.service.ready && root.service.totalPnl !== 0
      ? root.pnlColor(root.service.totalPnl)
      : root.barFg
    fontSize: Style.font.caption
    horizontalMargin: 5
    tooltipText: root.hasKey && root.service.ready
      ? "Hyperliquid · " + Hl.fmtUsd(root.service.accountValue) + " USD"
      : "Hyperliquid — click to connect"
    onPressed: function(b) { root.toggle() }
    onWheelMoved: function(delta) { root.refresh() }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(400))
    contentHeight: panel.fittedContentHeight(Math.max(Style.space(280), panelColumn.implicitHeight), Style.space(620))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      blocked: keyInput.activeFocus || addrInput.activeFocus || masterInput.activeFocus
        || coinField.activeFocus || sizeField.activeFocus || priceField.activeFocus
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Flickable {
        id: panelFlick
        anchors.fill: parent
        contentWidth: width
        contentHeight: panelColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: panelColumn
          width: panelFlick.width
          spacing: Style.space(12)

          PanelHero {
            width: parent.width
            title: "Hyperliquid"
            meta: !root.hasKey ? "Not connected"
              : (root.service.agentDetected ? "API wallet" : "Account")
            detail: root.hasKey ? Hl.shortAddress(root.service.accountAddress) : ""
            foreground: root.fg
            fontFamily: root.fontFamily
            iconComponent: Component {
              BorderSurface {
                implicitWidth: Style.font.display + Style.space(4)
                implicitHeight: Style.font.display + Style.space(4)
                color: Style.normalFillFor(root.fg, Color.accent)
                borderSpec: Border.controlSpec("normal", root.fg, Color.accent)
                radius: Style.cornerRadius
                Text {
                  anchors.centerIn: parent
                  text: "HL"
                  color: Color.accent
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }
            }
            trailingControl: Component {
              Button {
                visible: root.hasKey
                text: ""
                iconText: "↻"
                iconSpinning: root.serviceReady && root.service.busy
                foreground: root.fg
                fontFamily: root.fontFamily
                onClicked: root.refresh()
                PanelToolTip {
                  visible: parent.hot
                  text: "Refresh"
                  fontFamily: root.fontFamily
                }
              }
            }
          }

          Text {
            width: parent.width
            visible: root.serviceReady && root.service && (root.service.lastAction !== "" || root.service.lastError !== "")
            text: !root.service ? ""
              : (root.service.lastError !== "" ? root.service.lastError : root.service.lastAction)
            color: root.service && root.service.lastError !== "" ? Color.urgent : root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.WordWrap
          }

          // -------------------- connect --------------------
          Column {
            width: parent.width
            spacing: Style.space(10)
            visible: !root.hasKey

            Text {
              width: parent.width
              text: "Create an API wallet at app.hyperliquid.xyz/API (trade only). Paste its key and the account address from the site header."
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              wrapMode: Text.WordWrap
            }

            TextField {
              id: keyInput
              width: parent.width
              placeholderText: "API wallet key (0x…)"
              password: true
              foreground: root.fg
              onAccepted: addrInput.forceActiveFocus()
            }

            TextField {
              id: addrInput
              width: parent.width
              placeholderText: "Account address (0x…) from the site"
              foreground: root.fg
              onAccepted: if (root.serviceReady) {
                root.service.storeKey(keyInput.text, addrInput.text)
                keyInput.text = ""
              }
            }

            Button {
              width: parent.width
              text: "Connect"
              selected: true
              foreground: root.fg
              fontFamily: root.fontFamily
              iconSpinning: root.serviceReady && root.service.busy
              onClicked: if (root.serviceReady) {
                root.service.storeKey(keyInput.text, addrInput.text)
                keyInput.text = ""
              }
            }
          }

          // -------------------- account --------------------
          Column {
            width: parent.width
            spacing: Style.space(10)
            visible: root.hasKey

            Column {
              width: parent.width
              spacing: Style.spacing.labelGap
              StatRow { label: "Perps"; value: "$" + Hl.fmtUsd(root.serviceReady ? root.service.accountValue : 0) }
              StatRow { label: "Spot"; value: "$" + Hl.fmtUsd(root.serviceReady ? root.service.spotTotalUsd : 0) }
              StatRow { label: "Margin"; value: "$" + Hl.fmtUsd(root.serviceReady ? root.service.marginUsed : 0) }
              StatRow {
                label: "Unrealized"
                value: Hl.fmtSignedUsd(root.serviceReady ? root.service.totalPnl : 0)
                valueColor: root.pnlColor(root.serviceReady ? root.service.totalPnl : 0)
              }
            }

            CursorSurface {
              width: parent.width
              visible: root.serviceReady && root.service.accountValue === 0 && !root.service.agentDetected
              implicitHeight: emptyHint.implicitHeight + Style.spacing.xl
              foreground: root.fg
              fill: Util.alpha(Color.urgent, 0.08)

              Text {
                id: emptyHint
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Style.space(10)
                anchors.rightMargin: Style.space(10)
                text: "This key’s own address is empty. Paste the address from the Hyperliquid header below if you connected an API wallet."
                color: Color.urgent
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.WordWrap
              }
            }

            PanelSeparator { foreground: root.fg }

            Column {
              width: parent.width
              spacing: Style.space(8)

              PanelSectionHeader {
                text: "POSITIONS"
                foreground: root.fg
                fontFamily: root.fontFamily
              }

              Text {
                width: parent.width
                visible: !root.serviceReady || root.service.positions.length === 0
                text: "No open perps"
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                horizontalAlignment: Text.AlignHCenter
              }

              Repeater {
                model: root.serviceReady ? root.service.positions : []

                CursorSurface {
                  required property var modelData
                  property bool confirmClose: false
                  width: panelColumn.width
                  implicitHeight: posCol.implicitHeight + Style.spacing.xl
                  foreground: root.fg
                  fill: Util.alpha(root.fg, 0.08)

                  Timer {
                    id: closeArm
                    interval: 4000
                    onTriggered: confirmClose = false
                  }

                  Column {
                    id: posCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Style.space(10)
                    anchors.rightMargin: Style.space(10)
                    spacing: Style.space(4)

                    Item {
                      width: parent.width
                      implicitHeight: Math.max(posTitle.implicitHeight, posPnl.implicitHeight)

                      Text {
                        id: posTitle
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.coin + "  "
                          + (modelData.szi > 0 ? "+" : "") + Hl.fmtSize(modelData.szi)
                          + "  ·  " + Hl.leverageText(modelData.levType, modelData.levValue)
                        color: modelData.szi > 0 ? root.up : root.down
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.body
                        font.bold: true
                      }

                      Text {
                        id: posPnl
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: Hl.fmtSignedUsd(modelData.unrealizedPnl)
                          + "  " + Hl.fmtPct(modelData.returnOnEquity)
                        color: root.pnlColor(modelData.unrealizedPnl)
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.body
                        font.bold: true
                      }
                    }

                    Item {
                      width: parent.width
                      implicitHeight: Math.max(posMeta.implicitHeight, closeBtn.implicitHeight)

                      Text {
                        id: posMeta
                        width: parent.width - closeBtn.width - Style.space(8)
                        anchors.verticalCenter: parent.verticalCenter
                        text: "entry " + Hl.fmtPrice(modelData.entryPx)
                          + "  →  mark " + Hl.fmtPrice(modelData.markPx)
                          + (modelData.liquidationPx > 0 ? "  ·  liq " + Hl.fmtPrice(modelData.liquidationPx) : "")
                        color: root.dim
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                        elide: Text.ElideRight
                      }

                      Button {
                        id: closeBtn
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: confirmClose ? "CONFIRM" : "CLOSE"
                        foreground: confirmClose ? Color.urgent : root.fg
                        fontFamily: root.fontFamily
                        enabled: !(root.serviceReady && root.service.busy)
                        onClicked: {
                          if (confirmClose) {
                            confirmClose = false
                            if (root.serviceReady) root.service.closePosition(modelData.coin)
                          } else {
                            confirmClose = true
                            closeArm.restart()
                          }
                        }
                      }
                    }
                  }
                }
              }
            }

            Column {
              width: parent.width
              spacing: Style.space(6)
              visible: root.serviceReady && root.service.openOrders.length > 0

              PanelSectionHeader {
                text: "OPEN ORDERS"
                foreground: root.fg
                fontFamily: root.fontFamily
              }

              Repeater {
                model: root.serviceReady ? root.service.openOrders : []

                CursorSurface {
                  required property var modelData
                  width: panelColumn.width
                  implicitHeight: orderRow.implicitHeight + Style.spacing.lg
                  foreground: root.fg
                  fill: Util.alpha(root.fg, 0.08)

                  Item {
                    id: orderRow
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Style.space(10)
                    anchors.rightMargin: Style.space(10)
                    implicitHeight: Math.max(orderTxt.implicitHeight, cancelBtn.implicitHeight)

                    Text {
                      id: orderTxt
                      width: parent.width - cancelBtn.width - Style.space(8)
                      anchors.verticalCenter: parent.verticalCenter
                      text: (modelData.side === "B" ? "BUY " : "SELL ")
                        + Hl.fmtSize(modelData.sz) + " " + modelData.coin
                        + " @ " + Hl.fmtPrice(modelData.limitPx)
                        + (modelData.reduceOnly ? "  ·  reduce" : "")
                      color: modelData.side === "B" ? root.up : root.down
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: true
                      elide: Text.ElideRight
                    }

                    Button {
                      id: cancelBtn
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      text: "X"
                      foreground: Color.urgent
                      fontFamily: root.fontFamily
                      enabled: !(root.serviceReady && root.service.busy)
                      onClicked: if (root.serviceReady) root.service.cancelOrder(modelData.coin, modelData.oid)
                    }
                  }
                }
              }
            }

            PanelSeparator { foreground: root.fg }

            // -------------------- ticket --------------------
            Column {
              id: ticket
              width: parent.width
              spacing: Style.space(8)

              property string coin: ""
              property bool isBuy: true
              property bool isMarket: false
              property bool reduceOnly: false
              property bool armed: false
              property int leverage: 3
              readonly property real szVal: parseFloat(sizeField.text) || 0
              readonly property real pxVal: isMarket
                ? (root.serviceReady ? root.service.midFor(coin) : 0)
                : (parseFloat(priceField.text) || 0)
              readonly property real notional: szVal * pxVal
              readonly property var meta: root.serviceReady ? root.service.coinMeta(coin) : null
              readonly property var existing: root.serviceReady ? root.service.positionFor(coin) : null

              Timer {
                id: armTimer
                interval: 4000
                onTriggered: ticket.armed = false
              }

              function applyCoin(raw) {
                ticket.coin = String(raw || "").toUpperCase().trim()
                if (ticket.existing && ticket.existing.levValue > 0)
                  ticket.leverage = Math.round(ticket.existing.levValue)
              }

              function bumpLev(delta) {
                var maxLev = ticket.meta ? ticket.meta.maxLeverage : 40
                ticket.leverage = Math.max(1, Math.min(maxLev, ticket.leverage + delta))
                if (ticket.coin !== "" && root.serviceReady)
                  root.service.setLeverage(ticket.coin, ticket.leverage, true)
              }

              PanelSectionHeader {
                text: "ORDER"
                foreground: root.fg
                fontFamily: root.fontFamily
              }

              TextField {
                id: coinField
                width: parent.width
                placeholderText: "Coin  ·  BTC  ETH  SOL"
                foreground: root.fg
                onAccepted: ticket.applyCoin(text)
                onFocusChanged: if (!focus) ticket.applyCoin(text)
              }

              Text {
                width: parent.width
                visible: ticket.coin !== ""
                text: ticket.meta
                  ? "mark " + Hl.fmtPrice(root.serviceReady ? root.service.midFor(ticket.coin) : 0)
                    + "  ·  max " + ticket.meta.maxLeverage + "x"
                    + (ticket.existing ? "  ·  pos " + (ticket.existing.szi > 0 ? "+" : "") + Hl.fmtSize(ticket.existing.szi) : "")
                  : "Unknown coin"
                color: ticket.meta ? root.dim : Color.urgent
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }

              Row {
                width: parent.width
                spacing: Style.space(8)
                Button {
                  width: parent.width / 2 - Style.space(4)
                  text: "Long"
                  selected: ticket.isBuy
                  foreground: ticket.isBuy ? root.up : root.fg
                  fontFamily: root.fontFamily
                  onClicked: { ticket.isBuy = true; ticket.armed = false }
                }
                Button {
                  width: parent.width / 2 - Style.space(4)
                  text: "Short"
                  selected: !ticket.isBuy
                  foreground: !ticket.isBuy ? root.down : root.fg
                  fontFamily: root.fontFamily
                  onClicked: { ticket.isBuy = false; ticket.armed = false }
                }
              }

              Row {
                width: parent.width
                spacing: Style.space(8)
                Button {
                  width: parent.width / 2 - Style.space(4)
                  text: "Limit"
                  selected: !ticket.isMarket
                  foreground: root.fg
                  fontFamily: root.fontFamily
                  onClicked: ticket.isMarket = false
                }
                Button {
                  width: parent.width / 2 - Style.space(4)
                  text: "Market"
                  selected: ticket.isMarket
                  foreground: root.fg
                  fontFamily: root.fontFamily
                  onClicked: ticket.isMarket = true
                }
              }

              Row {
                width: parent.width
                spacing: Style.space(8)
                TextField {
                  id: sizeField
                  width: parent.width / 2 - Style.space(4)
                  placeholderText: "Size"
                  foreground: root.fg
                }
                TextField {
                  id: priceField
                  width: parent.width / 2 - Style.space(4)
                  placeholderText: ticket.coin !== ""
                    ? Hl.fmtPrice(root.serviceReady ? root.service.midFor(ticket.coin) : 0)
                    : "Limit USD"
                  foreground: root.fg
                  enabled: !ticket.isMarket
                }
              }

              Row {
                width: parent.width
                spacing: Style.space(8)

                Text {
                  text: "Reduce only"
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  anchors.verticalCenter: parent.verticalCenter
                }

                ToggleSwitch {
                  checked: ticket.reduceOnly
                  foreground: root.fg
                  anchors.verticalCenter: parent.verticalCenter
                  onToggled: ticket.reduceOnly = !ticket.reduceOnly
                }

                Item { width: Style.space(8); height: 1 }

                Text {
                  text: ticket.leverage + "x"
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  anchors.verticalCenter: parent.verticalCenter
                }

                Button {
                  text: "−"
                  foreground: root.fg
                  fontFamily: root.fontFamily
                  horizontalPadding: Style.space(8)
                  onClicked: ticket.bumpLev(-1)
                }

                Button {
                  text: "+"
                  foreground: root.fg
                  fontFamily: root.fontFamily
                  horizontalPadding: Style.space(8)
                  onClicked: ticket.bumpLev(1)
                }
              }

              Text {
                width: parent.width
                text: ticket.notional > 0
                  ? "Notional  $" + Hl.fmtUsd(ticket.notional)
                    + "  ·  margin  $" + Hl.fmtUsd(ticket.notional / Math.max(1, ticket.leverage))
                  : " "
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }

              Button {
                width: parent.width
                selected: !ticket.armed
                foreground: ticket.armed ? Color.urgent : (ticket.isBuy ? root.up : root.down)
                fontFamily: root.fontFamily
                text: ticket.armed
                  ? "Confirm " + (ticket.isBuy ? "long" : "short") + " "
                    + Hl.fmtSize(ticket.szVal) + " " + ticket.coin
                    + (ticket.isMarket ? " market" : " @ " + Hl.fmtPrice(ticket.pxVal))
                  : "Review " + (ticket.isBuy ? "long" : "short")
                enabled: ticket.coin !== "" && ticket.szVal > 0
                  && (ticket.isMarket || ticket.pxVal > 0)
                  && !(root.serviceReady && root.service.busy)
                onClicked: {
                  if (ticket.armed) {
                    ticket.armed = false
                    if (root.serviceReady)
                      root.service.placeOrder(ticket.coin, ticket.isBuy, ticket.szVal, ticket.pxVal,
                        ticket.isMarket ? "market" : "limit", ticket.reduceOnly)
                  } else {
                    ticket.armed = true
                    armTimer.restart()
                  }
                }
              }
            }

            Column {
              width: parent.width
              spacing: Style.space(6)
              visible: root.spotRows.length > 0

              PanelSeparator { foreground: root.fg }

              PanelSectionHeader {
                text: "SPOT"
                foreground: root.fg
                fontFamily: root.fontFamily
              }

              Repeater {
                model: root.spotRows

                CursorSurface {
                  required property var modelData
                  width: panelColumn.width
                  implicitHeight: spotInner.implicitHeight + Style.spacing.lg
                  foreground: root.fg
                  fill: Util.alpha(root.fg, 0.08)

                  Item {
                    id: spotInner
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Style.space(10)
                    anchors.rightMargin: Style.space(10)
                    implicitHeight: Math.max(spotCoin.implicitHeight, spotUsd.implicitHeight)

                    Text {
                      id: spotCoin
                      anchors.left: parent.left
                      anchors.verticalCenter: parent.verticalCenter
                      text: modelData.coin + "  " + Hl.fmtCoinQty(modelData.total)
                      color: root.fg
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.body
                    }

                    Text {
                      id: spotUsd
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      text: "$" + Hl.fmtUsd(modelData.usdValue)
                      color: root.fg
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.body
                    }
                  }
                }
              }
            }

            PanelSeparator { foreground: root.fg }

            Column {
              width: parent.width
              spacing: Style.space(8)

              PanelSectionHeader {
                text: "ACCOUNT"
                foreground: root.fg
                fontFamily: root.fontFamily
              }

              Text {
                width: parent.width
                text: root.service.agentDetected
                  ? "Signing " + Hl.shortAddress(root.service.signerAddress)
                    + "  ·  account " + Hl.shortAddress(root.service.accountAddress)
                  : "Queries " + Hl.shortAddress(root.service.accountAddress)
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.WordWrap
              }

              TextField {
                id: masterInput
                width: parent.width
                placeholderText: "Use a different account address"
                foreground: root.fg
                onAccepted: if (root.serviceReady) root.service.setAccount(text)
              }

              Row {
                spacing: Style.space(8)

                Button {
                  text: "Set address"
                  foreground: root.fg
                  fontFamily: root.fontFamily
                  iconSpinning: root.serviceReady && root.service.busy
                  onClicked: if (root.serviceReady) root.service.setAccount(masterInput.text)
                }

                Button {
                  text: "Disconnect"
                  foreground: Color.urgent
                  fontFamily: root.fontFamily
                  onClicked: if (root.serviceReady) root.service.clearKey()
                }
              }
            }
          }
        }
      }
    }
  }

  component StatRow: Item {
    property string label: ""
    property string value: ""
    property color valueColor: root.fg
    width: parent.width
    implicitHeight: Math.max(statLabel.implicitHeight, statValue.implicitHeight)

    Text {
      id: statLabel
      text: label.toUpperCase()
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      font.bold: true
      font.letterSpacing: 1.0
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
    }

    Text {
      id: statValue
      text: value
      color: valueColor
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
      font.bold: true
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
    }
  }
}
