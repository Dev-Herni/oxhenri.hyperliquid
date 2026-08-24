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

Or install directly:

```sh
omarchy plugin add https://github.com/Dev-Herni/oxhenri.hyperliquid.git --enable --yes
```

On first launch the service builds its own Python environment: it creates
`~/.local/share/omarchy-hyperliquid/venv`, installs the SDK from
`requirements.txt`, then starts the sidecar. This needs `python3` and network
access once; afterwards startup is instant. To force a reinstall, delete the
venv folder.

Then enable **Hyperliquid** as a bar widget from the Omarchy plugin drawer.
The bar shows "Checking Python environment..." / install progress until the
sidecar is up.

## Requirements

- `python3` with `pip` (used once for the first-run SDK install)
- `libsecret`'s `secret-tool`: API keys are stored only in the OS keyring,
  never in plaintext files
- Network access to Hyperliquid's API
- An API/wallet key, added through the panel when prompted

## Removal

```sh
omarchy plugin remove oxhenri.hyperliquid --yes
```

Optionally also delete the auto-built environment (it lives outside the
plugin folder so updates don't touch it):

```sh
rm -rf ~/.local/share/omarchy-hyperliquid
```

Clear stored keyring entries from the panel before removing if you want them
gone too.

## Configuration

Set `refreshSeconds` in the bar-widget defaults (default: `20`).

## License

MIT — see [LICENSE](LICENSE).
