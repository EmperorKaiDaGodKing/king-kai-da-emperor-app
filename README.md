# King Kai Da Emperor — Standalone `.app` & Portable Build

This repository is an untouched duplicate of [`kaidagodsemperor.info`](https://kaidagodsemperor.info) (`EmperorKaiDaGodKing.github.io`) packaged into:

1. **`King-Kai-Da-Emperor-macOS.app.zip`** — Native Universal macOS application (`King Kai Da Emperor.app`, Apple Silicon + Intel) with the **Kai Da Studio** `.icns` icon, native `WKWebView` dark obsidian window, embedded loopback server (for full IndexedDB, PIN lock, Remote Post, and Drive Cloud support), and an offline copy of the entire hub & Vault bundled inside.
2. **`King-Kai-Da-Emperor-Standalone.html`** — Single all-in-one self-contained HTML file (all CSS, JS, and assets embedded) that opens offline on Mac, iPad, iPhone, or Windows.

## Download a Release
Open the **[Releases](../../releases)** page and download:
- **`King-Kai-Da-Emperor-macOS.app.zip`** → Unzip to get **`King Kai Da Emperor.app`** and drag it into `/Applications`.
  - *First launch on macOS (unsigned build):* Right-click (or Control-click) **`King Kai Da Emperor.app`** → **Open** → **Open**.
  - Use **`⌘2`** (or triple-tap the **Kai Da Studio** logo) to open the Private Vault, and **`⌘1`** to return to the Public Hub.
- **`King-Kai-Da-Emperor-Standalone.html`** → Save anywhere and open directly in Safari, Chrome, or Files on iPad/iPhone/Mac.

## Publish a New Version
Push a version tag (for example `v1.0.1`) or run **Actions → Build & Release macOS .app → Run workflow** right on GitHub.
