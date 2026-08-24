# oxhenri.hyperliquid

Hyperliquid positions widget for [Omarchy](https://github.com/basecamp/omarchy) (Quickshell).

- **Bar**: total unrealized PnL across your Hyperliquid account, refreshed every 20s.
- **Panel**: perp positions with size, entry, mark and liquidation price, plus spot balances.

## How it works

`Service.qml` launches `hl-sidecar.py`, a Python sidecar using the official
[hyperliquid-python-sdk](https://github.com/hyperliquid-dex/hyperliquid-python-sdk)
that polls the API and emits JSON on stdout. `Panel.qml` renders the bar text and
the positions table from that stream.

## Install

Clone into your Omarchy plugins directory:

```sh
git clone https://github.com/Dev-Herni/oxhenri.hyperliquid.git \
  ~/.config/omarchy/plugins/oxhenri.hyperliquid
```

Build the sidecar virtualenv:

```sh
python3 -m venv ~/.local/share/omarchy-hyperliquid/venv
~/.local/share/omarchy-hyperliquid/venv/bin/pip install -r \
  ~/.config/omarchy/plugins/oxhenri.hyperliquid/requirements.txt
```

Then enable **Hyperliquid** as a bar widget from the Omarchy plugin drawer.

## Configuration

Set `refreshSeconds` in the bar-widget defaults (default: `20`).

## License

MIT — see [LICENSE](LICENSE).
