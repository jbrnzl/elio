# Trame

A frameless macOS web browser. No tabs, no address bar: the page fills the window, and the browser shows up as a layer when you call it.

## v0.1

- **Frameless page**: the web view fills the window; a small glass dock at the bottom shows the current thread.
- **Intent layer** (`⌘K` / `⌘L`): one field to open an address, search, find a page you already visited in any thread, or start a new thread. It never opens empty: without typing, it suggests pages from the current thread.
- **Threads** (`fils`) replace tabs. Each thread keeps its own web view and history, and is saved between launches.
- **Threads view** (`⇧⌘F`, or pinch on the trackpad): the page shrinks into its card among your other threads.
- **Timeline** (`⌘Y`): every page you visited, stacked in depth with a snapshot. Scroll, arrow keys or the slider go back in time; click the front page to reopen it in its thread.

## Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘K` / `⌘L` | Intent layer |
| `⌘N` | New thread |
| `⇧⌘F` / pinch | Threads view |
| `⌘[` / `⌘]` / two-finger swipe | Back / forward |
| `⌘Y` | Timeline |
| `⌘R` | Reload |
| `Esc` | Close the layer or the threads view |

## Build

Requires macOS 26 and Xcode 26.

```sh
./build-app.sh
open build/Trame.app
```

Data lives in `~/Library/Application Support/Trame`.
