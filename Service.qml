import QtQuick
import Quickshell
import Quickshell.Io
import "Hyperliquid.js" as Hl

// Hyperliquid trading service for the oxhenri.hyperliquid plugin. All API
// traffic and signing live in hl-sidecar.py (official hyperliquid-python-sdk)
// run as a long-lived daemon Process: commands are line-delimited JSON on
// stdin, state events and command replies stream back on stdout. The private
// key is only ever stored in the OS keyring (secret-tool); the sidecar has
// no transfer or withdrawal code path.
Item {
  id: root

  visible: false
  width: 0
  height: 0

  property var shell: null
  property var manifest: null
  property var pluginRegistry: null

  readonly property string pluginId: manifest && manifest.id
    ? String(manifest.id) : "oxhenri.hyperliquid"
  readonly property string pluginDir: manifest && manifest.__sourceDir
    ? String(manifest.__sourceDir)
    : Quickshell.env("HOME") + "/.config/omarchy/plugins/oxhenri.hyperliquid"
  readonly property string venvDir: Quickshell.env("HOME")
    + "/.local/share/omarchy-hyperliquid/venv"
  readonly property string pythonPath: venvDir + "/bin/python"

  // ---------------------------------------------------------------- settings

  property var settings: ({
    refreshSeconds: 20
  })

  readonly property int refreshSeconds: Math.max(5, Math.min(600, Math.floor(Number(settings.refreshSeconds) || 20)))

  function configuredEntry() {
    var config = shell && shell.shellConfig ? shell.shellConfig : null
    if (!config) return null
    var candidates = []
    if (config.bar && config.bar.layout) {
      var layout = config.bar.layout
      var sections = ["left", "center", "right"]
      for (var s = 0; s < sections.length; s++) {
        var rows = Array.isArray(layout[sections[s]]) ? layout[sections[s]] : []
        for (var i = 0; i < rows.length; i++)
          if (rows[i] && String(rows[i].id || "") === pluginId) candidates.push(rows[i])
      }
    }
    if (Array.isArray(config.plugins)) {
      for (var p = 0; p < config.plugins.length; p++)
        if (config.plugins[p] && String(config.plugins[p].id || "") === pluginId)
          candidates.push(config.plugins[p])
    }
    return candidates.length > 0 ? candidates[0] : null
  }

  function applyEntrySettings() {
    var entry = configuredEntry()
    if (!entry) return
    var merged = ({})
    for (var existing in settings) merged[existing] = settings[existing]
    for (var key in entry) {
      if (key === "id" || key === "type" || key === "walletAddress") continue
      merged[key] = entry[key]
    }
    settings = merged
  }

  function persistSettings(values) {
    var merged = ({})
    for (var existing in settings) merged[existing] = settings[existing]
    var source = values || {}
    for (var key in source) merged[key] = source[key]
    if (JSON.stringify(merged) !== JSON.stringify(settings)) settings = merged
    if (shell && typeof shell.updateEntryInline === "function")
      shell.updateEntryInline(pluginId, {
        refreshSeconds: merged.refreshSeconds
      })
  }

  onShellChanged: applyEntrySettings()

  property Timer startupKick: Timer {
    interval: 1500
    running: true
    repeat: false
    onTriggered: root.applyEntrySettings()
  }

  // ---------------------------------------------------------------- live state

  property bool daemonOnline: false
  property bool keyPresent: false          // trading key configured
  property string accountAddress: ""
  property string signerAddress: ""
  property string accountRole: ""
  property bool agentDetected: false
  property var positions: []
  property var openOrders: []
  property var spotBalances: []
  property var mids: ({})
  property var universe: []
  property real accountValue: 0
  property real marginUsed: 0
  property real withdrawable: 0
  property real spotTotalUsd: 0
  property real totalPnl: 0
  property bool busy: false                // an action is in flight
  property string lastError: ""
  property string lastAction: ""           // human summary of last order/cancel result
  property date lastUpdated: new Date(0)

  readonly property bool ready: daemonOnline && keyPresent
  readonly property real totalEquity: accountValue + spotTotalUsd

  function midFor(coin) {
    return Hl.num(mids[coin])
  }

  function coinMeta(coin) {
    var u = universe
    for (var i = 0; i < u.length; i++)
      if (u[i].coin === coin) return u[i]
    return null
  }

  function positionFor(coin) {
    var p = positions
    for (var i = 0; i < p.length; i++)
      if (p[i].coin === coin) return p[i]
    return null
  }

  // ---------------------------------------------------------------- daemon

  // First run on a fresh machine: build the virtualenv and install the SDK
  // before the sidecar can start. Later runs take the fast path (venv exists
  // and hyperliquid imports) and go straight to the daemon.
  function prepareAndStart() {
    if (daemonProc.running || setupProc.running) return
    lastError = "Checking Python environment..."
    setupProc.running = true
  }

  property Process setupProc: Process {
    id: setupProc
    command: ["bash", "-c",
      "set -e\n" +
      "PY=" + JSON.stringify(root.venvDir + "/bin/python") + "\n" +
      "if [ ! -x \"$PY\" ]; then\n" +
      "  echo \"status: Creating Python environment...\"\n" +
      "  python3 -m venv " + JSON.stringify(root.venvDir) + "\n" +
      "fi\n" +
      "if ! \"$PY\" -c \"import hyperliquid\" >/dev/null 2>&1; then\n" +
      "  echo \"status: Installing Hyperliquid SDK (first run)...\"\n" +
      "  \"$PY\" -m pip install --quiet --disable-pip-version-check -r " +
        JSON.stringify(root.pluginDir + "/requirements.txt") + "\n" +
      "fi\n" +
      "echo ok"]

    stdout: SplitParser {
      splitMarker: "\n"
      onRead: function(data) {
        var line = String(data).trim()
        if (line.indexOf("status:") === 0) root.lastError = line.substring(8).trim()
      }
    }
    stderr: SplitParser {
      splitMarker: "\n"
      onRead: function(data) { console.warn(root.pluginId + " setup:", data) }
    }

    onExited: function(exitCode, exitStatus) {
      if (exitCode === 0) {
        root.daemonProc.running = true
      } else {
        root.lastError = "Python environment setup failed - see journalctl --user for details"
      }
    }
  }

  property string pendingRestart: ""

  function sendCommand(obj, callback) {
    if (!daemonProc.running) {
      if (callback) callback(false, "sidecar not running")
      return
    }
    obj.id = nextId
    if (callback) pendingCallbacks[obj.id] = callback
    nextId += 1
    try {
      daemonProc.write(JSON.stringify(obj) + "\n")
    } catch (e) {
      console.warn(pluginId + ": daemon write failed:", e)
      delete pendingCallbacks[obj.id]
      if (callback) callback(false, "daemon write failed")
    }
  }

  property var pendingCallbacks: ({})
  property int nextId: 1

  function handleLine(line) {
    var msg = Hl.safeParse(line, null)
    if (!msg) return

    if (msg.id !== undefined && msg.id !== null) {
      var cb = pendingCallbacks[msg.id]
      if (cb) {
        delete pendingCallbacks[msg.id]
        cb(msg.ok === true, msg.result !== undefined ? msg.result : (msg.error || "error"))
      }
      return
    }

    var ev = msg.ev
    if (ev === "boot") {
      daemonOnline = true
    } else if (ev === "key") {
      applyKeyEvent(msg)
    } else if (ev === "state") {
      applyState(msg)
    } else if (ev === "error") {
      lastError = String(msg.msg || "unknown error")
    } else if (ev === "fatal") {
      lastError = String(msg.msg || "fatal error")
    }
  }

  function applyKeyEvent(msg) {
    keyPresent = msg.present === true
    if (msg.address !== undefined) accountAddress = String(msg.address)
    if (msg.signer !== undefined) signerAddress = String(msg.signer)
    if (msg.role !== undefined) accountRole = String(msg.role)
    if (msg.agentDetected !== undefined) agentDetected = msg.agentDetected === true
    if (!keyPresent) {
      signerAddress = ""
      accountRole = ""
      agentDetected = false
      positions = []
      openOrders = []
      spotBalances = []
      totalPnl = 0
      accountValue = 0
      spotTotalUsd = 0
    }
  }

  function applyState(s) {
    if (s.address !== undefined) accountAddress = String(s.address)
    if (s.signer !== undefined) signerAddress = String(s.signer)
    if (s.role !== undefined) accountRole = String(s.role)
    if (s.agentDetected !== undefined) agentDetected = s.agentDetected === true
    if (s.positions !== undefined) positions = s.positions
    if (s.openOrders !== undefined) openOrders = s.openOrders
    if (s.spotBalances !== undefined) spotBalances = s.spotBalances
    if (s.mids !== undefined) mids = s.mids
    if (s.universe !== undefined) universe = s.universe
    if (s.accountValue !== undefined) accountValue = Hl.num(s.accountValue)
    if (s.marginUsed !== undefined) marginUsed = Hl.num(s.marginUsed)
    if (s.withdrawable !== undefined) withdrawable = Hl.num(s.withdrawable)
    if (s.spotTotalUsd !== undefined) spotTotalUsd = Hl.num(s.spotTotalUsd)
    if (s.totalPnl !== undefined) totalPnl = Hl.num(s.totalPnl)
    if (s.ts !== undefined) lastUpdated = new Date(Number(s.ts))
    lastError = ""
  }

  property Process daemonProc: Process {
    id: daemonProc
    command: [root.pythonPath, root.pluginDir + "/hl-sidecar.py"]

    stdout: SplitParser {
      splitMarker: "\n"
      onRead: function(data) { root.handleLine(data) }
    }
    stderr: SplitParser {
      splitMarker: "\n"
      onRead: function(data) { console.warn(pluginId + " daemon:", data) }
    }

    onExited: function(exitCode, exitStatus) {
      root.daemonOnline = false
      root.keyPresent = false
      if (root.pendingRestart !== "stop") restartDelay.restart()
    }

    Component.onCompleted: root.prepareAndStart()
  }

  property Timer restartDelay: Timer {
    interval: 3000
    onTriggered: root.prepareAndStart()
  }

  // Sync the poll interval once whenever the daemon (re)connects or the
  // setting changes - NOT on a repeating timer, which would hammer the API.
  property Timer intervalSync: Timer {
    interval: 1200
    repeat: false
    running: root.daemonOnline
    onTriggered: root.sendCommand({ cmd: "refresh", interval: root.refreshSeconds })
  }

  onRefreshSecondsChanged: if (daemonOnline) intervalSync.restart()

  // ---------------------------------------------------------------- actions

  function summarizeResult(raw) {
    if (raw === null || raw === undefined) return "no response"
    if (typeof raw === "string") return raw
    if (raw.status === "err") return String(raw.response || "rejected")
    var data = raw.response && raw.response.data ? raw.response.data : raw
    if (Array.isArray(data.statuses)) {
      var parts = []
      for (var i = 0; i < data.statuses.length; i++) {
        var st = data.statuses[i]
        if (st.filled !== undefined) parts.push("filled " + Hl.fmtSize(Hl.num(st.filled.totalSz)))
        else if (st.resting !== undefined) parts.push("resting #" + st.resting.oid)
        else if (st.error !== undefined) parts.push(String(st.error))
        else parts.push("queued")
      }
      return parts.length > 0 ? parts.join(", ") : "accepted"
    }
    if (data.canceled !== undefined) return "canceled"
    return "ok"
  }

  function remember(ok, summary) {
    busy = false
    lastAction = summary
    if (ok) lastError = ""
    else lastError = String(summary)
  }

  function storeKey(privateKey, accountAddress) {
    if (!privateKey || String(privateKey).trim() === "") return
    busy = true
    var payload = { cmd: "storeKey", privateKey: String(privateKey).trim() }
    if (accountAddress !== undefined)
      payload.accountAddress = String(accountAddress || "").trim()
    sendCommand(payload, function(ok, res) {
      busy = false
      if (ok && Array.isArray(res) && res[0] === true) lastAction = "key stored in keyring"
      else lastError = Array.isArray(res) ? String(res[1]) : String(res)
    })
  }

  function setAccount(accountAddress) {
    busy = true
    sendCommand({ cmd: "setAccount", accountAddress: String(accountAddress || "").trim() }, function(ok, res) {
      busy = false
      if (ok && Array.isArray(res) && res[0] === true) lastAction = "account address updated"
      else lastError = Array.isArray(res) ? String(res[1]) : String(res)
    })
  }

  function clearKey() {
    busy = true
    sendCommand({ cmd: "clearKey" }, function(ok) {
      busy = false
      lastAction = ok ? "key removed" : ""
    })
  }

  function placeOrder(coin, isBuy, sz, px, mode, reduceOnly) {
    if (!coin || !(sz > 0)) return
    if (mode === "limit" && !(px > 0)) return
    busy = true
    sendCommand({
      cmd: "order",
      coin: coin,
      isBuy: isBuy,
      sz: sz,
      px: px,
      mode: mode,
      reduceOnly: reduceOnly === true
    }, function(ok, res) {
      remember(ok, (isBuy ? "BUY " : "SELL ") + Hl.fmtSize(sz) + " " + coin + ": " + summarizeResult(res))
    })
  }

  function cancelOrder(coin, oid) {
    busy = true
    sendCommand({ cmd: "cancel", coin: coin, oid: oid }, function(ok, res) {
      remember(ok, "cancel " + coin + " #" + oid + ": " + summarizeResult(res))
    })
  }

  function closePosition(coin) {
    busy = true
    sendCommand({ cmd: "close", coin: coin }, function(ok, res) {
      remember(ok, "close " + coin + ": " + summarizeResult(res))
    })
  }

  function setLeverage(coin, lev, isCross) {
    sendCommand({ cmd: "leverage", coin: coin, lev: lev, isCross: isCross !== false }, function(ok, res) {
      if (ok) lastAction = coin + " leverage " + lev + "x"
      else lastError = coin + " leverage: " + String(res)
    })
  }
}
