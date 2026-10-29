# Trame

A frameless macOS web browser. No tabs, no address bar: the page fills the window, and the browser shows up as a layer when you call it.

## v0.1

- **Frameless page**: the web view fills the window; a small glass dock at the bottom shows the current thread and hides while you read (move the pointer to the bottom to bring it back). Drag the window from its top-left corner.
- **Intent layer** (`⌘K` / `⌘L`): one field to open an address, search, find a page you already visited in any thread, or start a new thread. It never opens empty: without typing, it suggests pages from the current thread.
- **Threads** (`fils`) replace tabs. Each thread keeps its own web view and history, and is saved between launches.
- **Threads view** (`⇧⌘F`, or pinch on the trackpad): the page shrinks into its card among your other threads.
- **Timeline** (`⌘Y`): every page you visited, stacked in depth with a snapshot. Scroll, arrow keys or the slider go back in time; click the front page to reopen it in its thread.
- **Local AI** (Apple Foundation Models, on-device): "Résumer cette page" and "Demander à Trame" in the intent layer answer from the current page and pages you already visited, with numbered sources. Nothing leaves the Mac.
- **Offline mode**: when the network is down, a page that fails to load shows what your saved pages say about it instead of an error, and reloads by itself when the connection is back.

- **Guided tour**: on first launch, a short tour has you do each gesture for real (new thread, intent layer, threads view, timeline, local AI) and checks it off. Replay it from the Help menu, or type « aide » in the intent layer.

- **Default browser**: Trame registers as a web browser. Pick it from the Trame menu ("Définir comme navigateur par défaut…") or type « navigateur » in the intent layer; macOS asks you to confirm. Links opened from other apps land in a new thread.

- **Search engine**: DuckDuckGo by default. Switch to Google, Qwant, Ecosia, Brave Search, Startpage, Bing or Kagi by typing « moteur » in the intent layer, or in Settings (`⌘,`), which also accepts a custom address with `%s`.

## Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘K` / `⌘L` | Intent layer |
| `⌘N` | New thread |
| `⇧⌘F` / pinch | Threads view |
| `⌘[` / `⌘]` / two-finger swipe | Back / forward |
| `⌘Y` | Timeline |
| `⌘`-click a link | Open it in a new thread, in the background |
| `⌘R` | Reload |
| `Esc` | Close the layer or the threads view |

## Build

Requires macOS 26 and Xcode 26.

```sh
./build-app.sh
open build/Trame.app
```

The app icon (an open frame) is drawn by `scripts/make-icon.swift` (`swift scripts/make-icon.swift [indigo|corail|graphite]` regenerates `Resources/AppIcon.icns`; `--preview out.png` compares the palettes).

Data lives in `~/Library/Application Support/Trame` (threads, snapshots, and the text of visited pages).

The local AI needs Apple Intelligence enabled. To try offline mode without cutting the network, launch with `open --env TRAME_FORCE_OFFLINE=1 build/Trame.app` and open an unreachable address such as `duckduckgo.invalid/?q=test`.
