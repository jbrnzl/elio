# Elio

A frameless macOS web browser. No tab bar, no address bar: the page fills the window, and the browser shows up as a layer when you call it.

[![Download Elio for Mac](https://img.shields.io/badge/Download_Elio_for_Mac-5B39C9?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/jbrnzl/elio/releases/latest/download/Elio.dmg)

For Macs with an Apple chip (M1 or later) and macOS 26 or later.

## Install

1. Click the purple button above. A file called `Elio.dmg` appears in your Downloads.
2. Open it and double-click Elio.
3. Click **Install**. Elio moves itself into your Applications folder and opens.

The first time, your Mac may ask whether you want to open an app downloaded from the internet. Click **Open**: Elio is checked by Apple. After that, Elio updates itself.

Not sure your Mac can run it? Click the Apple menu in the top-left corner of your screen, then **About This Mac**. You need a chip whose name starts with **Apple M** and **macOS 26** or later.

## v0.1

- **Page and bar**: the page is a card beside a dark glass sidebar. A bar across its top holds the sidebar button, back, the address (click it to edit, point at it to copy the link or to turn the built-in ad blocking off or on for the site with the shield, which stays in view while the site's ads are let through), reload and extensions. It folds into a thin strip with the site's name once you have scrolled down a little (40 points), and comes back when you scroll up or move the pointer to the top. Drag the window from the bar's empty space or the top of the sidebar. While the sidebar stays open the bar lives in it instead: its buttons sit beside the window's, the address and extensions in a field under them, and nothing covers the page. Espaces › Barre d’adresse keeps it in one place (over the page, or in the sidebar) or leaves it automatic; `⇧⌘B` flips it.
- **Intent layer** (`⌘L`, or `⌘T` for a new tab): one field to open an address, search, find a page you already visited or an open tab, or start a new tab. It never opens empty: without typing, it suggests your other open tabs.
- **Tabs**: each tab keeps its own web view and history, and is saved between launches.
- **Historique** (`⌘Y`, or « historique » in the intent layer): every page you visited, either stacked in depth with a snapshot (scroll, arrow keys or the slider go back in time) or as a list grouped by day (Aujourd’hui, Hier, then dates) with favicon, title, site and time. The toggle at the top right switches views and is remembered. Typing filters by title, address and the saved text of pages read, ignoring accents and case; ↑↓ move, Return reopens the page in its tab, Escape clears the search then closes.
- **Local AI** (Apple Foundation Models, on-device): "Résumer cette page" and "Demander à Elio" in the intent layer answer from the current page and pages you already visited, with numbered sources. Elio searches the saved text of every page you read, across all tabs and spaces (the last 2,000 pages, kept after they leave the history), ranks the passages on the Mac and fits the best ones in the model's context. Clicking a source reopens the page; right-click to see it in the history. Deleting a tab forgets its texts. Nothing leaves the Mac.
- **Reader mode** (`⇧⌘R`, or « Mode lecture » in the intent layer): the page as clean text, with its title, images and links, in Elio's style. "Résumer" summarizes it in place. `⇧⌘R` or Escape goes back to the page.
- **Offline mode**: when the network is down, a page that fails to load shows what your saved pages say about it instead of an error, and reloads by itself when the connection is back.

- **Guided tour**: on first launch, a short tour has you do each gesture for real (new tab, changing page with `⌘L`, sidebar, history, local AI) and checks it off. Replay it from the Help menu, or type « aide » in the intent layer.

- **Default browser**: Elio registers as a web browser. Pick it from the Elio menu ("Définir comme navigateur par défaut…") or type « navigateur » in the intent layer; macOS asks you to confirm. Links opened from other apps land in a new tab.

- **Search engine**: DuckDuckGo by default. Switch to Google, Qwant, Ecosia, Brave Search, Startpage, Bing or Kagi by typing « moteur » in the intent layer, or in Settings (`⌘,`), which also accepts a custom address with `%s`.

- **Spaces, pins and folders**: pins are places you keep (Gmail, Notion…), tabs come and go. Each space has its own pins, folders and tabs; a closed folder still shows the pin that is on the page; a row's menu puts it in a folder or makes a new one, and a folder's menu deletes it while its pins stay; a space can use its own browsing profile (cookies, logins). Favorites sit above every space. Unpinned, a pin that is open goes on as a tab; one that is not just leaves the sidebar and stays in the history.
- **Duplicating a tab**: « Dupliquer » in a sidebar row's menu (or Espaces › « Dupliquer l’onglet », or « dupliquer » in the intent layer) opens a copy of the page with its back and forward history, right under the tab in the same space; a pin's copy is a tab at its current page, first among the tabs.
- **Arc import** (File › Importer depuis Arc, or type « arc » in the intent layer): copies spaces, pinned tabs, folders, favorites and Arc's per-space profiles. Arc is never modified; running it again only adds what is missing.
- **Split view** (`⌥⌘N`): two tabs side by side, each a live page, with a draggable divider (double-click it to go back to half and half). Start it from Présentation › Vue partagée, by dragging a tab from the sidebar onto the left or right half of the page, with `⌥⌘`-click on a link, « Ouvrir en vue partagée » in a sidebar row's menu, or `⌥↩` on a row of the intent layer. Click a page to focus it: the dock, find in page, zoom and shortcuts follow the focused side. The bar sits over the focused side and has a button to swap the sides; each page has a small close button in its top corner. The split comes back after a relaunch.
- **Picture in picture** (`⌥⌘P`, Page › « Image dans l’image », or the intent layer): the page's main video floats above your windows. A video playing in a tab you leave, or on the page when you switch to another app, goes into picture in picture by itself and comes back into the page when you return (Settings › Général to turn it off); a video in full screen stays there. A video whose site turns picture in picture off is taken too, when no other video plays. The sites' own picture-in-picture buttons work too.
- **Sidebar**: shows up when the pointer touches the left edge, or stays open with `⌘S`. Favorites are tiles across its top, then the space's name, its pins and its tabs. At the bottom: the space you are in, one dot per space, and the downloads (they move to the bar over the page when the sidebar is not pinned). A click on the space opens a glass menu with new windows, every space, the history, the extensions, what is new and the settings; a right-click on a space renames it, changes its icon or color. Switching space slides its rows out and the next space's in.
- **Link preview**: a link opened as a preview shows in a card over the dimmed page, with its site's name on top; the buttons beside it close it (also Escape or a click outside) or open it in a new tab. A window a page opens to another site by itself, or with a click it made up (what ad scripts do on every click of a player), is not opened while ads are blocked on the site: a toast names it and offers to open it.
- **Link menu**: right-clicking a link starts with « Ouvrir le lien dans un nouvel onglet », then « Ouvrir le lien en vue partagée », then WebKit's own items. An image inside a link gets them too, and so does a link WebKit misses: one under an overlay, or an element with `role=link` and an address (`href`, `data-href` or `data-url`).
- **Page translation**: right-click › « Traduire la page en … » translates the text where it stands with macOS's own translation, on the Mac: the page keeps its address, its login and its layout, a sentence cut by links is translated whole, and « Afficher la page d’origine » brings the text back. macOS offers to download a language it misses.
- **Browser basics**: file uploads, downloads to `~/Downloads`, page dialogs (alert, confirm, prompt), camera and microphone (asked per site), find in page, zoom, full-screen video, sign-in popups.
- **Media indicators**: a tab's row shows when its page plays sound, or uses the camera (green) or microphone (orange); a closed folder shows it too. On hover, the icon mutes the sound or pauses the camera or microphone. A tab using the camera or microphone never goes to sleep. Sound made with Web Audio is not detected or muted.
- **Closing unused tabs**: a tab you have not looked at for 12 hours closes by itself (Settings › Général: 12 h, 24 h, 7 days, 30 days or never). Pins, favorites, the tabs on screen or in split view, and tabs playing sound, using the camera or microphone, or in picture in picture stay open. A toast offers to reopen them.
- **Starting afresh**: quitting Elio closes the unpinned tabs, and the next launch offers « Rouvrir les N onglets de ta dernière session » (toast and intent layer). Settings › Général › « À la réouverture » › « Retrouver mes onglets » keeps them instead. After a crash, nothing is closed.
- **Page sleep**: a page you have not looked at for 15 minutes is released (at most 8 stay awake); it reloads when you come back, under a picture of itself only when that picture has the page's size. Pages playing media or with a sign-in popup open stay awake.
- **Web extensions** (Chrome Web Store, through WebKit): on an extension's store page, « Ajouter à Elio » installs it after showing what it can access; its icon sits in the dock and opens its popup. Extensions › Gérer les extensions (or Extensions in the sidebar's menu) lists them: turn one off, open its options, remove it, or change its site access and optional permissions. Access an extension asks for later is shown in a dialog; a yes is kept, a no lasts until Elio quits. Extensions update themselves once a day unless the new version wants more access. Tested with uBlock Origin Lite and Bitwarden.

## Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘L` | Intent layer, on the page's address |
| `⌘T` | Intent layer, with the same rows as `⌘L`; what opens a page opens it in a new tab |
| `⌘S` | Keep the sidebar open |
| `⇧⌘B` | Address bar over the page or in the sidebar |
| `⌘D` | Pin or unpin the page |
| `⌘P` | Print the page (a page's own print button opens the same dialog) |
| `⌘W` | Close the tab (pins go to sleep); in split view, the other side fills the window |
| `⌘1`…`⌘9` | Open favorite or pin 1 to 9 |
| `⌃Tab` / `⌃⇧Tab` | Switch between the open pages of the space, pins and closed folders included, most recent first (keep `⌃` held to go further back) |
| `⌃1`…`⌃9`, `⌥⌘←/→` | Switch space |
| `⌘F`, `⌘G` | Find in page, or in the preview in front (`⌘F` again selects the search, `Esc` closes) |
| `⌘+` / `⌘-` / `⌘0` | Zoom |
| `⇧⌘C` | Copy the page address |
| `⇧⌘R` | Reader mode |
| Pinch | Zoom into the page |
| `⌘[` / `⌘]` / two-finger swipe | Back / forward |
| `⌘Y` | Historique |
| `⌘`-click a link | Open it in a new tab, in the background |
| `⌥⌘N` | Split view on or off |
| `⌥⌘P` | Picture in picture |
| `⌥⌘`-click a link, `⌥↩` in the intent layer | Open it beside the current page |
| `⌘R` | Reload |
| `Esc` | Close the layer or the history |

## Build

Requires macOS 26 and Xcode 26.

```sh
./build-app.sh
open "build/Elio Bêta.app"
```

Local builds are **Elio Bêta** (icon with a « BÊTA » badge, bundle `fr.johann.elio.beta`): they never update themselves and keep their data in `~/Library/Application Support/Elio Bêta`, copied from the installed release's on first launch, so they can run next to the release. Website logins are not copied.

The app icon (« Orbite », a holographic planet and its ring) is drawn by `scripts/make-icon.swift`: `swift scripts/make-icon.swift` regenerates `Resources/AppIcon.icon` and `AppIcon-Beta.icon`, a dark and a light layer that `build-app.sh` compiles with `actool` so Finder and the Dock follow the system appearance; `--variants` redraws the framed icons of the explicit choices in `Resources/Icons`, and `--preview out.png` shows the dark and light icons.

Data lives in `~/Library/Application Support/Elio` (tabs, snapshots, and the text of visited pages). On first launch Elio copies the data left by Trame, its former name, if any.

The local AI needs Apple Intelligence enabled. To try offline mode without cutting the network, launch with `open --env ELIO_FORCE_OFFLINE=1 "build/Elio Bêta.app"` and open an unreachable address such as `duckduckgo.invalid/?q=test`. To see what YouTube answers when it walls a video, launch with `open --env ELIO_YOUTUBE_TRACE=/path/to/file.log "build/Elio Bêta.app"`: Elio appends there each answer of the player and each new ask; the file names the videos opened meanwhile. A wall that stays whatever Elio asks, a video YouTube refuses that Elio leaves alone, and a video that waits on its stream for more than 8 seconds, are written by themselves, with the last answers before them, to `~/Library/Logs/Elio/youtube-wall.log`.

The first download asks macOS for access to your Downloads folder; Elio waits until you answer.

## Distribution

Builds are signed with the personal Apple team `8U28828DZ7` only; `scripts/signing-identity.sh` refuses any other team's certificate. Updates ship through [Sparkle](https://sparkle-project.org): the app checks `https://github.com/jbrnzl/elio/releases/latest/download/appcast.xml` every hour and installs new versions by itself. Copies up to 0.49 check [`jbrnzl/elio-releases`](https://github.com/jbrnzl/elio-releases) instead, which also holds the earlier versions: archive it when the time comes, but never delete it.

One-time setup:

1. A **Developer ID Application** certificate for team `8U28828DZ7` in the keychain (Xcode › Settings › Accounts › Manage Certificates).
2. Notarization credentials: `xcrun notarytool store-credentials elio --apple-id <apple id> --team-id 8U28828DZ7` (with an app-specific password).
3. The Sparkle signing key, already in the login keychain (account `fr.johann.elio`). Back it up with `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account fr.johann.elio -x <file>`: without it, installed copies can no longer be updated.

Then, from a clean, up-to-date `main`: `./release.sh [version]` builds, notarizes, signs the update, pushes `main` and publishes a GitHub release on `jbrnzl/elio`, and on `jbrnzl/elio-releases` too until that repository is archived. Testers download `Elio.dmg` once, open Elio from it and click Install; later versions arrive automatically.
