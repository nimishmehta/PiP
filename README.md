<img src="Assets/AppIcon.png" width="96" alt="PiP icon">

# PiP

Keep any web page in a small window on top of everything else on your Mac, including full-screen apps.

![PiP's start page with the control bar above it](Assets/screenshot.png)

## Install

1. Download the DMG from the [latest release](../../releases/latest).
2. Open it and drag PiP to Applications.

Needs macOS 13 or later, on Apple silicon or Intel. PiP lives in the menu bar and has no Dock icon.

> **Not notarized yet.** The app is signed with a Developer ID, but on other Macs macOS blocks it the first time.
> To open it, go to System Settings → Privacy & Security and choose **Open Anyway**.

## Use

Point at the window and the control bar appears next to it. Move away and only the page is left.

| To | Do this |
|---|---|
| Open a page | Click the address in the bar, or press ⌘L |
| Move it | Drag the bar. Let go near a corner and it snaps there |
| Dock to a corner | ⌘1 to ⌘4, or the size and position button |
| Resize | Drag an edge, or ⌥⌘1 to ⌥⌘3 |
| Minimize or restore | ⌘M, or click the pill |
| Reload | ⌘R |

Shortcuts work while PiP has keyboard focus. Click its window first.

A site's full-screen button fills the PiP window, not the whole display.

## Importing a login

**More (…) → Import This Site's Login** copies one site's cookies from Chrome or Safari, so you don't have to sign in again.

- It runs only when you choose it, and only for the site that is open.
- Cookies stay on your Mac. PiP never uploads them and never reads saved passwords.
- Chrome: macOS asks for your Mac password first. Safari: PiP needs Full Disk Access.
- Some sites tie a login to the original browser and will still ask you to sign in.

## Build

You need Apple's command line tools (`xcode-select --install`).

```bash
./build.sh --run
```

`./release.sh` signs the app, packages the DMG and notarizes it. Its first lines explain the one-time setup.
Use `SKIP_NOTARIZE=1 ./release.sh` to stop after packaging.

| File | What it does |
|---|---|
| `Sources/PiPController.swift` | The window: page, hover, docking, sizes, minimizing |
| `Sources/ControlBar.swift` | The floating control bar |
| `Sources/Menus.swift` | Menus and keyboard shortcuts |
| `Sources/Pages.swift` | Start page and error page |
| `Sources/FullscreenShim.swift` | Keeps full screen inside the window |
| `Sources/LoginImport.swift` | Reads one site's cookies from Chrome or Safari |
