// Hyperliquid formatting helpers for the oxhenri.hyperliquid plugin.

.pragma library

function clamp(v, lo, hi) {
  return Math.max(lo, Math.min(hi, v))
}

function num(v, fallback) {
  var n = Number(v)
  return isFinite(n) ? n : (fallback || 0)
}

// 1234.5 -> "1,234.50"; -12.345 -> "-12.35"
function fmtUsd(v, decimals) {
  var d = decimals === undefined ? 2 : decimals
  var neg = v < 0
  var s = Math.abs(v).toFixed(d)
  var parts = s.split(".")
  parts[0] = parts[0].replace(/\B(?=(\d{3})+(?!\d))/g, ",")
  return (neg ? "-" : "") + parts.join(".")
}

function fmtSignedUsd(v, decimals) {
  return (v >= 0 ? "+" : "") + fmtUsd(v, decimals)
}

// Size formatter: keep enough precision for small perp sizes.
function fmtSize(v) {
  var abs = Math.abs(v)
  if (abs === 0) return "0"
  if (abs >= 10000) return Math.round(v).toLocaleString("en-US")
  if (abs >= 100) return v.toFixed(1)
  if (abs >= 1) return v.toFixed(3)
  return v.toFixed(4)
}

function fmtPrice(v) {
  var abs = Math.abs(v)
  if (abs >= 1000) return fmtUsd(v, 2)
  if (abs >= 1) return v.toFixed(3)
  if (abs >= 0.01) return v.toFixed(5)
  return v.toPrecision(4)
}

function fmtCoinQty(v) {
  var abs = Math.abs(v)
  if (abs === 0) return "0"
  if (abs < 0.000001) return "<0.000001"
  if (abs >= 1000) return fmtUsd(v, 2)
  if (abs >= 1) return v.toFixed(4)
  if (abs >= 0.0001) return v.toFixed(6)
  return v.toFixed(8)
}

function visibleSpot(balances) {
  var out = []
  var list = balances || []
  for (var i = 0; i < list.length; i++) {
    if (num(list[i].usdValue) >= 0.01) out.push(list[i])
  }
  return out
}

function fmtPct(v) {
  return (v >= 0 ? "+" : "") + v.toFixed(1) + "%"
}

// Shorten a wallet address for display: 0x1234…abcd
function shortAddress(addr) {
  var s = String(addr || "")
  if (s.length <= 12) return s
  return s.substring(0, 6) + "\u2026" + s.substring(s.length - 4)
}

function pnlColor(v, foreground) {
  if (v > 0) return "#4ade80"
  if (v < 0) return "#f87171"
  return foreground
}

function leverageText(type, value) {
  return type === "isolated" ? value + "x iso" : value + "x"
}

function safeParse(line, fallback) {
  try {
    return JSON.parse(line)
  } catch (e) {
    return fallback
  }
}
