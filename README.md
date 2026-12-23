<div align="center">
  <img src="docs/icon.png" width="112" alt="">
  <h1>Mouse Fixed</h1>
  <p>Smooth scrolling and trackpad gestures for any mouse on macOS.</p>
</div>

![A list scrolled by the same wheel, in jumps on the left and as a smooth glide on the right](docs/scrolling.gif)

*Both sides scroll the same distance. The right side is drawn with the scroll engine of the app.*

## What it does

- **Smooth scrolling.** Every notch of the wheel becomes a glide in step with the display. Slow scrolling stays precise, fast scrolling goes further.
- **Gestures.** Hold the middle button and drag: left or right for the next Space, up for Mission Control, down for App Exposé. On macOS 27 the screen follows your hand, like on a trackpad. A short press is still a middle click.
- **Any button, any action.** Click, double click, hold or drag can go back and forward, switch Spaces, press a keyboard shortcut or open an app.
- **Zoom and sideways scrolling.** Hold ⌘ or ⇧ and turn the wheel. The keys can be changed.
- **Its own scroll direction** for the mouse, without touching the trackpad.
- **Ignored apps,** for apps that need the middle button themselves, such as Blender.
- In English, Vietnamese, Simplified Chinese and Japanese.

It works with every mouse that macOS can see, including one with only two buttons and a wheel. There is no list of supported models.

<img src="docs/gestures.png" width="540" alt="The Gestures page of the settings">

## Install

Mouse Fixed needs macOS 14 or later, on Apple silicon or Intel.

1. Download the `.dmg` from [Releases](https://github.com/hquan187-soict/Mouse-Fixed/releases), open it and drag Mouse Fixed to Applications.
2. Open Mouse Fixed. macOS blocks it, because the app is not notarized by Apple: that needs a paid developer account. Close the message.
3. Go to **System Settings > Privacy & Security**, scroll down to **Security** and click **Open Anyway**. The button is there for about an hour after step 2. Apple describes this [here](https://support.apple.com/guide/mac-help/mh40617/mac).
4. Follow the welcome window to give Mouse Fixed its permission.

### The permission

macOS asks for a permission before an app can read and change mouse events. Its name depends on the version:

| macOS | Page in System Settings > Privacy & Security |
|---|---|
| 14 to 26 | Accessibility |
| 27.0 to 27.2 | Device Control and Data Access |
| 27.3 and later | System & App Protection Override |

Mouse Fixed makes no network connections and does not record what you do.

**After an update** macOS sees a new app, because there is no developer certificate that ties the versions together. Remove Mouse Fixed from the list with **−** and add it again.

**Quit Mouse Fixed before you take its permission away.** Removing it from a running app that handles the mouse can freeze the mouse and keyboard.

### Uninstall

Turn off **Open at login** in the settings, quit Mouse Fixed from the menu bar and move it to the Trash.

## How it works

```mermaid
flowchart LR
    Mouse --> macOS --> Tap[Event tap<br>own thread]
    Tap --> Core[MouseCore<br>scrolling, buttons, gestures]
    Core --> Post[New events] --> Apps
    Settings[SwiftUI settings] --> Core
```

- **`MouseFixed/`** is the app: the event tap, the events it sends, the permission and the interface.
- **`Packages/MouseCore/`** is the logic. It imports neither AppKit nor Core Graphics, so its tests run without a mouse.

Some details that were interesting to get right:

- **The glide is a critically damped spring,** solved exactly for any time step. A 60 Hz and a 120 Hz display scroll the same distance, and parts of a pixel are carried over instead of lost ([ScrollEngine.swift](Packages/MouseCore/Sources/MouseCore/ScrollEngine.swift)).
- **A button press is held back until it is clear what it is.** If it turns out to be a click, the original press and release are sent on. Buttons without an action are never delayed ([ButtonEngine.swift](Packages/MouseCore/Sources/MouseCore/ButtonEngine.swift)).
- **The event tap repairs itself** when macOS turns it off, and is removed at once when the permission is gone ([AppModel.swift](MouseFixed/AppModel.swift)).
- **Some mice forget to declare their side buttons over Bluetooth.** Mouse Fixed finds them in the raw reports ([UndeclaredButtons.swift](Packages/MouseCore/Sources/MouseCore/UndeclaredButtons.swift)).

Two features use parts of macOS that Apple does not document: the screen that follows the mouse, and the zoom. A macOS update can break them. Both can be turned off, and everything else uses public API.

## Build

You need Xcode 27.3 or later.

```bash
swift test --package-path Packages/MouseCore   # the tests of the logic
./scripts/make-dmg.sh                          # build/Mouse-Fixed-<version>.dmg
```

To run the app from Xcode, open `MouseFixed.xcodeproj` and choose your own team under Signing & Capabilities. With a team, macOS keeps the permission between builds.

## About

Mouse Fixed is an independent project, inspired by [Mac Mouse Fix](https://github.com/noah-nuebling/mac-mouse-fix). It shares no code with it.

[MIT License](LICENSE)
