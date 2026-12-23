# SimlockBar

English · [한국어](README.ko.md)

An unofficial macOS menu bar app that monitors [Simlock](https://github.com/callstackincubator/simlock) across multiple Macs.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/popover-dark.png">
  <img src="docs/images/popover-light.png" width="340" alt="SimlockBar popover showing leased devices and waiting queue per Mac">
</picture>

- Active lease status per machine
- Session titles and lease durations
- Waiting queues and queued sessions
- Localized in English, Korean, Simplified Chinese, Traditional Chinese, and Japanese

## Installation

1. Download and open [SimlockBar.dmg](https://github.com/SwiftyJunnos/SimlockBar/releases/latest/download/SimlockBar.dmg).
2. Drag SimlockBar into your Applications folder and launch it.

New releases download automatically. Click **Update & Restart** in the popover, or quit the app to install.

Requires macOS 13 or later. To build from source, install Swift 6 or later and run:

```bash
git clone https://github.com/SwiftyJunnos/SimlockBar.git
cd SimlockBar
./scripts/bundle.sh --install
open ~/Applications/SimlockBar.app
```

## Adding Machines

This Mac connects automatically. To monitor other Macs, open **Settings… → Add Machine** and connect over HTTP or SSH.

Tokens entered directly are stored in plain text in `~/.config/simlock-menubar/config.json`. Specify a token file instead if you prefer not to store them there.

## License

[MIT](LICENSE)
