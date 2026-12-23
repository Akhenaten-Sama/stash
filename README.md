# Stash

Personal clipboard history for macOS: a menu bar app, no Dock icon, no network, all data local.

## Use
- `⌥⌘V` opens the history panel (or use the menu bar icon)
- Type to search · `↑↓` to move · `↵` pastes into the app you were in · `⌘↵` copies only
- `⌘1`–`⌘9` paste the nth item · `⌘P` pin/unpin · `⌘⌫` delete · `esc` close
- Right-click an item for the same actions; double-click pastes

Captures text, images and Finder files. Skips anything marked concealed/transient (password managers)
and anything copied while 1Password, Bitwarden, Keychain Access, Passwords or KeePassXC is in front.
Keeps the last 1000 unpinned items; pinned items never expire.

Data: `~/Library/Application Support/Stash/` (`history.json` + `images/`).

## Build
```sh
./scripts/build.sh            # builds build/Stash.app
./scripts/build.sh --install  # also copies to ~/Applications and relaunches
```
Auto-paste needs Accessibility permission (System Settings → Privacy & Security → Accessibility → Stash).
Without it, `↵` still puts the item on the clipboard and you press `⌘V` yourself.

## Code
- `App.swift` – app entry, menu bar menu, hotkey wiring
- `ClipboardMonitor.swift` – polls the pasteboard, filters secrets
- `ClipStore.swift` – model + JSON persistence
- `PanelController.swift` / `PanelView.swift` – floating search panel (SwiftUI)
- `Paster.swift` – writes items back, simulates ⌘V
- `HotKey.swift` – global hotkey via Carbon
