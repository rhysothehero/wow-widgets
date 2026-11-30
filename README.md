# Wow Widgets

A menu-bar-only macOS app that floats a row of small widgets above everything, on one screen you choose.
SwiftUI + AppKit, macOS 13+, no dependencies, no accounts, no cloud services of its own.

![Wow Widgets dock](docs/screenshot.png)

## Widgets

Pomodoro, drink-water reminder, todos, world clocks, quick notes, system stats, quick toggles (dark mode, keep awake),
audio controls, screenshots, colour picker, unit converter, apps and folders, bookmarks, files and downloads, emoji,
internet speed, Bambu printer progress, drive space. A handful are on the first time you run it; switch the rest on from the menu-bar item (**Widgets**).

- **Rearrange:** press and hold any card, then drag cards into a new order.
- **Position:** bottom centre, top left or top right of the chosen screen (menu bar -> **Position**). The dock lifts itself
  clear of an auto-hidden macOS Dock.
- **One screen:** the dock lives on a single display. The first launch picks the notched display, else the built-in one, else
  the primary one, and remembers it by display UUID. **Reset position (pin this screen)** pins whichever screen the cursor is
  on. A pinned screen that is unplugged is ignored (not forgotten) and wins again when it returns.
- **Settings:** menu bar -> **Settings…** (or right-click a card): which widgets show and in what order, clocks (up to
  five, any time zone), app, folder and web shortcuts, which quick toggles, timer lengths, the water goal, drives and the printer.
- **Quit** from the menu-bar item.

## Build and run

Needs Xcode 15+ and [xcodegen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
xcodegen generate                      # creates WowWidgets.xcodeproj (gitignored)
xcodebuild -project WowWidgets.xcodeproj -scheme WowWidgets -configuration Release -derivedDataPath build build
open build/Build/Products/Release/WowWidgets.app
```

Or `open WowWidgets.xcodeproj` and press Run.

## Signing

Builds are **ad-hoc signed by default** (`CODE_SIGN_IDENTITY: "-"`), so it builds with no team or profile. Ad-hoc signing
changes the app's identity every build, so macOS will re-ask for any permission below after a rebuild. To keep grants across
rebuilds, sign with your own identity: edit `project.yml` (`DEVELOPMENT_TEAM`, `CODE_SIGN_IDENTITY`, set
`CODE_SIGNING_REQUIRED: YES`), re-run `xcodegen generate`, and rebuild. To give the app to other people, use a Developer ID
identity and notarize it.

## Permissions

Nothing is requested at launch. macOS asks the first time a widget needs something:

| Widget | Permission |
|---|---|
| Quick toggles (dark mode) | **Automation** (System Events), via AppleScript |
| Screenshots, files and downloads, apps and folders | **Files and Folders** (Desktop, Documents, Downloads) |
| Internet speed | Outgoing network connection |
| Colour picker | none |
| Bambu printer | **Local Network** |

If you decline, that widget degrades (shows nothing or an error line); the rest keep working.

## Bambu printer

Shows the current print's progress, time left, layer and temperatures, read from the printer over your local network.
Turn it on under **Widgets**, then press **Set up** (Settings -> Printer) and enter the printer's IP address, serial number and access code
(the serial and code can be imported from Bambu Studio). It only reads status and never sends print commands.
The printer's certificate is remembered on first connection; save the setup again if the printer's identity changes.
Give the printer a fixed IP in your router so the address stays valid.

## Drive space

Free space on the internal disk and up to two external drives, in Finder's decimal units. The bar turns amber then red as
a drive fills up (internal: under 30 GB, then 12 GB; external: under 25 GB, then 10 GB). A drive you tick under
Settings -> Drives stays on the card, in red, while it is disconnected. Click a row to open the drive.

## Where things are stored

- Settings: `~/Library/Application Support/wow-widgets/config.json` (mode 600)
- Todos: `~/Library/Application Support/wow-widgets/todos.json`
- Printer address and access code: `~/Library/Application Support/wow-widgets/bambu.json` (mode 600)
- Widget state (notes, clocks, bookmarks, ...): `UserDefaults`, domain `com.rablabs.wow-widgets`
- Log: `~/Library/Logs/com.rablabs.wow-widgets/wow-widgets.log`

## License

MIT, see [LICENSE](LICENSE).
