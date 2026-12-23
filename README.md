<div align="center">
  <img src="docs/icon.png" width="112" alt="">
  <h1>Mouse Fixed</h1>
  <p>Smooth scrolling and trackpad gestures for any mouse on macOS and Linux.</p>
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

The Linux version has all of this except zoom and sideways scrolling, which most apps there have built in, and ignored apps. It is in English and Vietnamese.

It works with every mouse that the system can see, including one with only two buttons and a wheel. There is no list of supported models.

<img src="docs/gestures.png" width="540" alt="The Gestures page of the settings">

## Install on macOS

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

## Install on Linux

Mouse Fixed needs Debian 13, Ubuntu 24.04, Linux Mint 22, a current Fedora or anything newer, on Intel, AMD or ARM.

On **Debian, Ubuntu and Mint:**

```bash
curl -LO "https://github.com/hquan187-soict/Mouse-Fixed/releases/latest/download/mouse-fixed-$(dpkg --print-architecture).deb"
sudo apt install "./mouse-fixed-$(dpkg --print-architecture).deb"
```

On **Fedora:**

```bash
curl -LO "https://github.com/hquan187-soict/Mouse-Fixed/releases/latest/download/mouse-fixed-$(uname -m).rpm"
sudo dnf install "./mouse-fixed-$(uname -m).rpm"
```

Then open Mouse Fixed from the list of apps once. From then on it starts by itself. To update, do the same again. To remove it, use `sudo apt remove mouse-fixed` or `sudo dnf remove mouse-fixed`.

What a drag does depends on the desktop:

| Desktop | Holding the middle button and dragging |
|---|---|
| GNOME on Wayland | The screen follows your hand: sideways for the next workspace, up for the overview, down to leave it |
| KDE Plasma, Cinnamon and others | Switches workspaces or shows all windows with the usual shortcuts of the desktop |

A service without network access reads the mouse and creates a second one in software, with the smooth scrolling. If the service ever crashes or hangs, the real mouse works again within seconds. It makes no network connections and does not record what you do.

## How it works

```mermaid
flowchart LR
    Mouse --> macOS --> Tap[Event tap<br>own thread]
    Tap --> Core[MouseCore<br>scrolling, buttons, gestures]
    Core --> Post[New events] --> Apps
    Settings[SwiftUI settings] --> Core
```

- **`MouseFixed/`** is the app: the event tap, the events it sends, the permission and the interface.
- **`Packages/MouseCore/`** is the logic. It imports neither AppKit nor Core Graphics, so its tests run without a mouse, and the Linux version uses it too.
- **`Linux/`** is the Linux version: a service in Swift that reads the mice and creates new ones with evdev and uinput, and a settings window in Python with GTK 4.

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

The Linux packages are built on Debian or Ubuntu with Swift 6.4.4, its [static Linux SDK](https://www.swift.org/documentation/articles/static-linux-getting-started.html), `gettext` and `rpm`:

```bash
swift test --package-path Linux                # the tests of the logic, on a Mac
./scripts/make-linux-packages.sh               # build/linux/packages
```

To run the app from Xcode, open `MouseFixed.xcodeproj` and choose your own team under Signing & Capabilities. With a team, macOS keeps the permission between builds.

## About

Mouse Fixed is an independent project, inspired by [Mac Mouse Fix](https://github.com/noah-nuebling/mac-mouse-fix). It shares no code with it.

[MIT License](LICENSE)
