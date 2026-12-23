<img src="docs/icon.png" width="96" alt="Stash icon">

# Stash

Personal clipboard history for macOS: a menu bar app, no Dock icon, no network, all data local.

![Stash's panel in dark mode, with recent clips on the left and a code preview on the right](docs/panel-dark.png)

## Use
- `⌥⌘V` opens the history panel (or use the menu bar icon)
- Type to search · `↑↓` to move · `↵` pastes into the app you were in · `⌘↵` copies only
- `⇧↵` pastes without formatting
- `⌘1`–`⌘9` paste the nth item · `⌘P` pin/unpin · `⌘⌫` delete · `esc` close
- Right-click an item for the same actions; double-click pastes

![Searching for images in light mode](docs/panel-light.png)

Captures text (with its formatting), images and Finder files. Skips anything marked concealed/transient (password managers)
and anything copied while 1Password, Bitwarden, Keychain Access, Passwords or KeePassXC is in front.
Keeps the last 1000 unpinned items; pinned items never expire.

Data: `~/Library/Application Support/Stash/` (`history.enc` + `images/`), encrypted with a key kept in
your login keychain. Unencrypted history from 1.0 is migrated on first launch. If history can't be read it is
kept as `history.unreadable-*`; if the keychain refuses access, new clips stay in memory only.
An ad-hoc signed rebuild makes macOS ask for keychain access again: choose Always Allow.

## Build
```sh
./scripts/build.sh            # builds build/Stash.app
./scripts/build.sh --install  # also copies to ~/Applications and relaunches
./scripts/test.sh             # runs the tests
swift scripts/make-icon.swift # redraws Resources/Stash.icns
./scripts/screenshots.sh      # redraws the images above
```
Auto-paste needs Accessibility permission (System Settings → Privacy & Security → Accessibility → Stash).
Without it, `↵` still puts the item on the clipboard and you press `⌘V` yourself.

## Code
- `App.swift` – app entry, menu bar menu, hotkey wiring
- `ClipboardMonitor.swift` – polls the pasteboard, filters secrets
- `ClipStore.swift` – model + encrypted persistence
- `Vault.swift` – encryption and keychain key
- `PanelController.swift` / `PanelView.swift` – floating search panel (SwiftUI)
- `Paster.swift` – writes items back, simulates ⌘V
- `HotKey.swift` – global hotkey via Carbon
