# A-Worthy Desktop

A native SwiftUI and AppKit theme manager for Apple silicon Macs on macOS 27.2 or later. It brings the A-Worthy Education design system to a themed launcher, menu bar panel, widgets and an animated desktop companion. Version 0.2.0 adds a keyboard shortcut for the launcher, folder, document and website shortcuts, work modes, a Today agenda from Calendar and Reminders, and an option to open at login. **Restore original appearance** returns A-Worthy changes to their saved state and shows any manual restore steps.

See [Workspace Docks and A-Worthy Shitbox](docs/workspace-docks.md) for the three layouts, reading sizes, app groups, photo previews and lesson filing.

## iPhone companion

[A-Worthy Inbox for iPhone](iOS/NativeInbox/README.md) is a separate Xcode project. It accepts previews through an opt-in Shortcuts action, attaches a source image to each local alert and includes a Lock Screen widget. The [setup guide](iOS/NativeInbox/README.md#prepare-a-checkout) explains how to run the interactive comparison and test all nine sources. Private artwork and device signing stay on the Mac.

The [Home Screen kit](iOS/HomeScreens/README.md) covers four layouts and a shared Dock. The [legacy Scriptable version](iOS/Scriptable/README.md) is an optional fallback. Use a single forwarding path for each app to avoid duplicate alerts.

### Automatic renewal on a paired Mac

Click the bell beside Wi-Fi to see the paired iPhone Air’s last contact, expiry and next check. Opening the panel requests a brief reachability check. **Check now** verifies the app and widget on that phone and only installs a renewal when due. A green check indicates a successful renewal check. A clock means another attempt is pending. An exclamation mark means the schedule needs attention.

In **Companion → A-Worthy Inbox · iPhone Air**, choose **Enable background renewal** to keep checking even when Desktop quits. The per-user job runs while signed in to the Mac. Leave Xcode signed in and the iPhone reachable over Wi-Fi or USB. The Mac starts trying 48 hours before the earlier of the app and widget expiries. If unreachable, it checks for a connection every two minutes while renewal is due. A failed reconnection or locked install waits ten minutes before another connection attempt. Full retries run every two hours. The worker does not contact the phone during ordinary idle checks. Unlock the phone or sign in if prompted.

Switch off **Auto-renew** to pause both the Desktop and background workers. To remove just the background job, run `/usr/bin/python3 -I -B Packaging/inbox_service.py --remove` from this checkout. The job uses a private copy of the bundled worker, refreshed when Desktop runs, and a per-user LaunchAgent named `sg.aworthy.desktop.inbox-renewal`. No administrator login is required.

The card appears after one-time pairing. To pair or replace the approved release, use the prepared personal project, its signed app bundle currently installed on the phone and the physical Air’s identifier from Xcode. From the repo root, run the following with those three values set.

```sh
/usr/bin/python3 -I -B Packaging/inbox_renewal.py --configure "$project" "$installedBuild" "$deviceID"
```

Reopen Desktop after pairing. The worker keeps a private snapshot, build identity and status under `~/Library/Application Support/A-Worthy Desktop/InboxRenewal`. It temporarily sets aside matching cached Xcode profiles during a build and restores them afterward. It checks signing, the paired device and both later expiration dates before installing. It verifies both profiles again on the iPhone. A change of installed version requires pairing the newer build. **Auto-renew** can be switched off without removing Inbox. An Apple sign-in, a trust prompt, an unavailable phone or an offline Mac can still interrupt renewal.

## What you can do with it

| Feature | Where to find it |
| --- | --- |
| Launcher for apps, folders, documents and websites, with search | The launcher's **Add** menu |
| Spotlight search in the launcher: every app and file (names and contents, including iCloud and Google Drive), calculator, dictionary and web, with a Quick Look preview. Return opens, ⌘Return shows in Finder | Type in the launcher's search field |
| Launcher shortcut from any app (⌥ Space, ⌃⌥ Space or ⌘⇧ Space) | **Companion › Every desktop, every day** |
| Work modes (Teaching, Marking, Personal): each keeps its own favourites, visible shortcuts and appearance | The launcher's **Work mode** menu |
| Today: next lesson with a countdown in the top bar, plus a list of today's events and reminders | **Companion › Show today’s calendar and reminders** |
| A-Worthy top bar with the logo, launcher, Today, Wi-Fi, battery and clock | **Companion › Show A-Worthy top bar** |
| A-Worthy logo drawn faintly on the left of the desktop | **Companion › Show A-Worthy logo on the desktop** |
| Desktop companion sticker in a screen corner | **Companion › Show desktop companion** |
| Menu bar item with the launcher and Today list | **Companion › Show A-Worthy in the menu bar** |
| Open at login, with no manager window | **Companion › Open A-Worthy Desktop when I log in** |
| Themed wallpaper and folder icons, with backups | **Desktop** (unlock desktop controls first) |
| Custom launcher icons for apps | An app's menu in the launcher › **Choose Launcher Icon…** or **Use Theme Icon** |
| Join button for lessons with a Zoom, Meet, Teams, Lessonspace, Webex or Whereby link | Top bar, Today list and launcher, from 15 minutes before a lesson |
| Switch work mode with your calendar: Teaching in lessons, Marking for "marking" events, Personal otherwise | **Companion › Lessons** |
| Notification 5 minutes before a lesson, with **Join** and **Open Lesson Folder** | **Companion › Lessons** |
| Add a reminder by typing `remind call the bookshop 4pm` in the launcher | The launcher's search field |
| Student folders: lessons link to the folder named in their title, and the launcher finds them by name | **Companion › Lessons › Choose Folder…** (defaults to iCloud Drive's `02 Students`) |
| **Next Lesson** widget: countdown, **Join** and the student's folder (needs a signed build with an App Group) | Widget gallery › **A-Worthy Next Lesson** |
| Restore everything A-Worthy changed | **Restore** |

All of these are off until you turn them on. The lesson features need **Show today’s calendar and reminders** on.

## Review and build

Apple’s Command Line Tools with the macOS 27.2 SDK can compile the app and widget; full Xcode is not needed. The project uses system frameworks, SwiftPM and the OFL-licensed Nunito font. It has no third-party application runtime dependencies.

From this repository:

```sh
./scripts/test.sh
./scripts/import-brand.sh /path/to/A-Worthy-Design-System.zip private-assets/theme /path/to/baby-sprite.png
./scripts/add-brand-extras.sh private-assets/theme /path/to/a-worthy-education-logo.jpg
./scripts/package-app.sh
```

The private design archive supplies seven original mascot stickers. The importer generates two sticker wallpapers and small mascot icons from the archive. The optional former mascot atlas is a fallback for packs without stickers. You can omit the mascot argument. To build without private artwork, omit the import steps and use the in-app theme palette to review the layout. Keep the archive, private theme, signed personal build and audit report outside public Git.

### Logo and mascot icons

`add-brand-extras.sh` takes the A-Worthy Education logo (mark plus caption on a white background) and adds these assets to the private theme:

| Asset | Used for | Made from |
| --- | --- | --- |
| `logo-mark` | Top bar, in place of the spark | The logo's mark, caption removed |
| `logo-watermark` | Desktop logo | The whole logo, white background removed |
| `icon-themes`, `icon-desktop`, `icon-launcher`, `icon-companion`, `icon-restore` | Manager sidebar | Sunglasses, house, rocket, cheering pair and fishing mascots |
| `icon-import`, `icon-folder` | **Import theme** and **Choose folder** buttons | Studying and document mascots |

The icons are the stickers with their background and "A-Worthy Education" caption cropped away. Without these assets the app falls back to SF Symbols and hides the desktop logo option.

`import-brand.sh` rewrites `theme.json` without these entries, so run `add-brand-extras.sh` again after every import. `private-assets/` is ignored by Git: keep a copy, because a fresh clone builds without the artwork.

### Install and check

`package-app.sh` writes `dist/A-Worthy Desktop.app`. Quit the running copy, replace the installed app with it and open it again. Crash reports appear in `~/Library/Logs/DiagnosticReports` as `AWorthyDesktop-*.ips`.

To check the manager window without screen recording permission, render it to a PNG:

```sh
app='dist/A-Worthy Desktop.app/Contents/MacOS/AWorthyDesktop'
"$app" --render-preview "$(mktemp -d)" preview.png light Themes
```

Pages are `Themes`, `"Desktop surfaces"`, `Launcher`, `Companion` and `Restore`; appearance is `light` or `dark`.

The desktop logo sits in the left quarter of each display, so it stays clear of a centred photo wallpaper. Its size, position and strength (40% light, 28% dark) are set at the top of `Sources/DesktopFeatures/WatermarkPresentation.swift`.

The package opens in review mode. Explore the appearance, launcher and companion controls first. Wallpaper and folder changes require unlocking desktop controls and confirming the individual previews. Dock and native menu bar controls use guided steps in System Settings. Application icon overlays are scoped to the A-Worthy launcher.

## Documentation

- [Optional A-Worthy Pointer helper](tools/AWorthyPointer/README.md)
- [MacBook audit and collector](docs/system-audit.md)
- [Architecture and restore design](docs/architecture.md)
- [Implementation roadmap and test matrix](docs/roadmap.md)
- [Review, packaging and acceptance](docs/review.md)
- [Nunito licence](Assets/Nunito/OFL.txt)
