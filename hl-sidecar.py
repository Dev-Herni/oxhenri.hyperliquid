#!/usr/bin/env python3
"""Hyperliquid trading sidecar for the oxhenri.hyperliquid Omarchy plugin.

Line-delimited JSON on stdin/stdout (stderr is logs). The signing key lives
only in the OS keyring. Info queries and Exchange use the master account
address when the key is an API/agent wallet. No transfer or withdraw path.
"""

import json
import re
import subprocess
import sys
import threading
import time
import traceback

from eth_account import Account
from hyperliquid.exchange import Exchange
from hyperliquid.info import Info
from hyperliquid.utils.constants import MAINNET_API_URL

KEYRING_KEY_ATTRS = ["service", "omarchy-hyperliquid", "account", "private-key"]
KEYRING_ADDR_ATTRS = ["service", "omarchy-hyperliquid", "account", "master-address"]
KEYRING_KEY_LABEL = "Omarchy Hyperliquid plugin"
KEYRING_ADDR_LABEL = "Omarchy Hyperliquid account address"
STABLECOINS = {"USDC", "USDT", "USDE", "USDH", "FUSD", "USDC.e"}
POLL_MIN_SECONDS = 5
ADDR_RE = re.compile(r"^0x[0-9a-fA-F]{40}$")

_emit_lock = threading.Lock()


def log(msg):
    print(msg, file=sys.stderr, flush=True)


def emit(obj):
    line = json.dumps(obj) + "\n"
    with _emit_lock:
        sys.stdout.write(line)
        sys.stdout.flush()


def keyring_lookup(attrs):
    try:
        out = subprocess.run(
            ["secret-tool", "lookup"] + attrs,
            capture_output=True, text=True, timeout=10,
        )
        value = out.stdout.strip()
        return value if out.returncode == 0 and value else None
    except Exception as e:
        log(f"keyring lookup failed: {e}")
        return None


def keyring_store(attrs, label, value):
    proc = subprocess.run(
        ["secret-tool", "store", "--label=" + label] + attrs,
        input=value + "\n", text=True, timeout=10,
    )
    return proc.returncode == 0


def keyring_clear(attrs):
    subprocess.run(
        ["secret-tool", "clear"] + attrs,
        capture_output=True, timeout=10,
    )


def normalize_address(raw):
    if raw is None:
        return None
    s = str(raw).strip()
    if not s:
        return None
    if not s.startswith("0x") and not s.startswith("0X"):
        s = "0x" + s
    if not ADDR_RE.match(s):
        return None
    return "0x" + s[2:].lower()


class Sidecar:
    def __init__(self):
        self.lock = threading.Lock()
        self.api_lock = threading.Lock()
        self.exchange = None
        self.info = Info(MAINNET_API_URL, skip_ws=True)
        self.account = None
        self.signer_address = None
        self.address = None
        self.role = ""
        self.poll_interval = 15.0
        self.stop = threading.Event()
        self.poll_now = threading.Event()
        self.universe = []
        self._meta_cache_time = 0.0
        self._poll_thread = None

    def _key_payload(self, present):
        if not present:
            return {"ev": "key", "present": False, "address": "", "signer": "", "role": ""}
        return {
            "ev": "key",
            "present": True,
            "address": self.address or "",
            "signer": self.signer_address or "",
            "role": self.role or "",
            "agentDetected": self.role == "agent",
        }

    def try_load_key(self):
        key = keyring_lookup(KEYRING_KEY_ATTRS)
        if not key:
            emit(self._key_payload(False))
            return
        if self._init_account(key):
            emit(self._key_payload(True))
            self.start_polling()

    def _resolve_account(self, signer, explicit):
        if explicit:
            return explicit, "configured"
        try:
            role = self.info.user_role(signer)
        except Exception as e:
            log(f"userRole failed: {e}")
            return signer, "user"
        kind = ""
        data = {}
        if isinstance(role, str):
            kind = role.lower()
        elif isinstance(role, dict):
            kind = str(role.get("role") or role.get("type") or "").lower()
            data = role.get("data") if isinstance(role.get("data"), dict) else role
        if kind == "agent":
            master = normalize_address(data.get("user") or data.get("master") or data.get("account"))
            if master:
                return master, "agent"
        return signer, kind or "user"

    def _init_account(self, key, explicit_master=None):
        try:
            account = Account.from_key(key)
        except Exception:
            emit({"ev": "fatal", "msg": "invalid private key"})
            return False
        signer = account.address
        stored = normalize_address(keyring_lookup(KEYRING_ADDR_ATTRS))
        master, role = self._resolve_account(signer, explicit_master or stored)
        with self.lock:
            self.account = account
            self.signer_address = signer
            self.address = master
            self.role = role
            kwargs = {}
            if master and master.lower() != signer.lower():
                kwargs["account_address"] = master
            self.exchange = Exchange(account, MAINNET_API_URL, **kwargs)
        return True

    def store_key(self, private_key, account_address=None):
        try:
            Account.from_key(private_key)
        except Exception:
            return False, "invalid private key"
        explicit = None
        if account_address is not None:
            raw = str(account_address).strip()
            if raw:
                explicit = normalize_address(raw)
                if not explicit:
                    return False, "invalid account address"
                if not keyring_store(KEYRING_ADDR_ATTRS, KEYRING_ADDR_LABEL, explicit):
                    return False, "secret-tool store failed (is gnome-keyring running?)"
            else:
                keyring_clear(KEYRING_ADDR_ATTRS)
        if not keyring_store(KEYRING_KEY_ATTRS, KEYRING_KEY_LABEL, private_key):
            return False, "secret-tool store failed (is gnome-keyring running?)"
        if self._init_account(private_key, explicit):
            emit(self._key_payload(True))
            self.start_polling()
        return True, "stored"

    def set_account(self, account_address):
        with self.lock:
            account = self.account
        if account is None:
            return False, "no key configured"
        raw = str(account_address or "").strip()
        if raw:
            explicit = normalize_address(raw)
            if not explicit:
                return False, "invalid account address"
            if not keyring_store(KEYRING_ADDR_ATTRS, KEYRING_ADDR_LABEL, explicit):
                return False, "secret-tool store failed (is gnome-keyring running?)"
        else:
            keyring_clear(KEYRING_ADDR_ATTRS)
            explicit = None
        key = keyring_lookup(KEYRING_KEY_ATTRS)
        if not key:
            return False, "no key configured"
        if not self._init_account(key, explicit):
            return False, "failed to apply account address"
        emit(self._key_payload(True))
        self.start_polling()
        self.poll_now.set()
        return True, "account updated"

    def clear_key(self):
        keyring_clear(KEYRING_KEY_ATTRS)
        keyring_clear(KEYRING_ADDR_ATTRS)
        with self.lock:
            self.account = None
            self.signer_address = None
            self.address = None
            self.role = ""
            self.exchange = None
        self.stop.set()
        self.poll_now.set()
        emit(self._key_payload(False))

    def start_polling(self):
        self.stop.clear()
        if self._poll_thread and self._poll_thread.is_alive():
            self.poll_now.set()
            return
        self._poll_thread = threading.Thread(target=self._poll_loop, daemon=True)
        self._poll_thread.start()

    def _poll_loop(self):
        while not self.stop.is_set():
            try:
                state = self.build_state()
                emit({"ev": "state", **state})
            except Exception as e:
                log(f"poll error: {e}\n{traceback.format_exc()}")
                emit({"ev": "error", "msg": str(e)})
            self.poll_now.wait(timeout=self.poll_interval)
            self.poll_now.clear()

    def refresh_universe(self):
        now = time.time()
        if self.universe and now - self._meta_cache_time < 600:
            return
        meta = self.info.meta()
        coins = []
        for asset in meta.get("universe", []):
            if asset.get("isDelisted"):
                continue
            coins.append({
                "coin": asset.get("name", ""),
                "szDecimals": asset.get("szDecimals", 2),
                "maxLeverage": asset.get("maxLeverage", 1),
            })
        coins.sort(key=lambda c: c["coin"])
        self.universe = coins
        self._meta_cache_time = now

    def build_state(self):
        with self.lock:
            address = self.address
            signer = self.signer_address
            role = self.role
        if not address:
            return {}
        with self.api_lock:
            state = self._build_state_unlocked(address)
        state["signer"] = signer or ""
        state["role"] = role or ""
        state["agentDetected"] = role == "agent" or (
            bool(signer) and bool(address) and signer.lower() != address.lower()
        )
        return state

    def _build_state_unlocked(self, address):
        self.refresh_universe()

        mids_raw = self.info.all_mids()
        mids = {}
        for k, v in mids_raw.items():
            if k.startswith("@") or k.startswith("#"):
                continue
            try:
                mids[k] = float(v)
            except (TypeError, ValueError):
                pass

        def mid_for(coin):
            if coin in STABLECOINS:
                return 1.0
            return mids.get(coin, 0.0)

        user = self.info.user_state(address)
        summary = user.get("marginSummary", {})
        positions = []
        for entry in user.get("assetPositions", []):
            p = entry.get("position") or {}
            szi = float(p.get("szi") or 0)
            lev = p.get("leverage") or {}
            positions.append({
                "coin": p.get("coin", ""),
                "szi": szi,
                "entryPx": float(p.get("entryPx") or 0),
                "markPx": mid_for(p.get("coin", "")),
                "positionValue": float(p.get("positionValue") or 0),
                "unrealizedPnl": float(p.get("unrealizedPnl") or 0),
                "returnOnEquity": float(p.get("returnOnEquity") or 0) * 100,
                "liquidationPx": float(p.get("liquidationPx") or 0),
                "marginUsed": float(p.get("marginUsed") or 0),
                "levType": lev.get("type", "cross"),
                "levValue": lev.get("value", 1) if not isinstance(lev.get("value"), str) else float(lev.get("value", 1) or 1),
            })

        open_orders = []
        for o in self.info.open_orders(address):
            open_orders.append({
                "coin": o.get("coin", ""),
                "oid": o.get("oid"),
                "side": o.get("side", ""),
                "sz": float(o.get("sz") or 0),
                "origSz": float(o.get("origSz") or 0),
                "limitPx": float(o.get("limitPx") or 0),
                "orderType": o.get("orderType", ""),
                "timestamp": o.get("timestamp", 0),
                "reduceOnly": o.get("reduceOnly", False),
            })

        spot = []
        spot_total = 0.0
        try:
            spot_state = self.info.spot_user_state(address)
            for b in spot_state.get("balances", []):
                total = float(b.get("total") or 0)
                if total <= 0:
                    continue
                coin = b.get("coin", "")
                price = mid_for(coin)
                usd = total * price
                spot_total += usd
                spot.append({"coin": coin, "total": total, "usdValue": usd, "priced": price > 0})
            spot.sort(key=lambda b: -b["usdValue"])
        except Exception as e:
            log(f"spot state error: {e}")

        total_pnl = sum(p["unrealizedPnl"] for p in positions)
        return {
            "address": address,
            "accountValue": float(summary.get("accountValue") or 0),
            "marginUsed": float(summary.get("totalMarginUsed") or 0),
            "withdrawable": float(user.get("withdrawable") or 0),
            "positions": positions,
            "openOrders": open_orders,
            "spotBalances": spot,
            "spotTotalUsd": spot_total,
            "totalPnl": total_pnl,
            "mids": mids,
            "universe": self.universe,
            "ts": int(time.time() * 1000),
        }

    def handle(self, msg):
        cmd = msg.get("cmd")
        mid = msg.get("id")
        try:
            result = self.dispatch(cmd, msg)
            if mid is not None:
                emit({"id": mid, "ok": True, "result": result})
        except Exception as e:
            log(f"cmd {cmd} error: {e}\n{traceback.format_exc()}")
            if mid is not None:
                emit({"id": mid, "ok": False, "error": str(e)})
        if cmd in ("order", "cancel", "close", "leverage", "setAccount"):
            self.poll_now.set()

    def dispatch(self, cmd, msg):
        if cmd == "storeKey":
            return self.store_key(msg["privateKey"].strip(), msg.get("accountAddress"))
        if cmd == "setAccount":
            return self.set_account(msg.get("accountAddress", ""))
        if cmd == "clearKey":
            self.clear_key()
            return "cleared"
        if cmd == "refresh":
            self.poll_interval = max(POLL_MIN_SECONDS, float(msg.get("interval", self.poll_interval)))
            self.poll_now.set()
            return "refreshing"
        if cmd == "state":
            return self.build_state()
        if cmd == "ping":
            return "pong"

        with self.lock:
            exchange = self.exchange
        if exchange is None:
            raise RuntimeError("no key configured")

        if cmd == "order":
            coin = str(msg["coin"]).strip()
            is_buy = bool(msg["isBuy"])
            sz = float(msg["sz"])
            mode = msg.get("mode", "limit")
            reduce_only = bool(msg.get("reduceOnly"))
            with self.api_lock:
                if mode == "market":
                    return exchange.market_open(coin, is_buy, sz, slippage=float(msg.get("slippage", 0.03)))
                px = float(msg["px"])
                if px <= 0:
                    raise ValueError("limit price must be positive")
                return exchange.order(coin, is_buy, sz, px, {"limit": {"tif": "Gtc"}}, reduce_only=reduce_only)
        if cmd == "cancel":
            with self.api_lock:
                return exchange.cancel(str(msg["coin"]).strip(), int(msg["oid"]))
        if cmd == "close":
            with self.api_lock:
                return exchange.market_close(str(msg["coin"]).strip(), slippage=float(msg.get("slippage", 0.03)))
        if cmd == "leverage":
            with self.api_lock:
                return exchange.update_leverage(int(msg["lev"]), str(msg["coin"]).strip(), bool(msg.get("isCross", True)))
        raise RuntimeError(f"unknown command: {cmd}")

    def run(self):
        emit({"ev": "boot"})
        self.try_load_key()
        for line in sys.stdin:
            line = line.strip()
            if not line:
                continue
            try:
                msg = json.loads(line)
            except json.JSONDecodeError:
                log(f"bad json ({len(line)} bytes)")
                continue
            if not isinstance(msg, dict):
                continue
            threading.Thread(target=self.handle, args=(msg,), daemon=True).start()


if __name__ == "__main__":
    Sidecar().run()
