# A-Worthy Desktop

[Workspaces in 0.5.0](docs/workspaces.md) covers the adjustable Dock, Shelf drops, reading size, Shift-drag snapping, clipboard history, desktop notes, document versions, batch actions, quiet repair and settings snapshots.

A native SwiftUI and AppKit theme manager for Apple silicon Macs on macOS 27.2 or later. It brings the A-Worthy Education design system to a themed launcher, menu bar panel, widgets and an animated desktop companion. It also has a keyboard shortcut for the launcher, folder, document and website shortcuts, work modes, a Today agenda from Calendar and Reminders, and an option to open at login. Version 0.5.0 (19) combines the **Set up** page, separate workspace wallpapers and visible version number with the Inbox status bell and background renewal. The iPhone companion remains at 3.1 (8). **Restore original appearance** returns A-Worthy changes to their saved state and shows any manual restore steps.

Taking over this project? Start with the [handover section](#handover-for-the-next-developer-or-agent).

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
| Turn on the dock, top bar, lessons and desktop pictures together | **Set up** |
| See which version is open and where it is stored | The foot of the sidebar, and **Set up › This copy of the app** |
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
| A picture for each of desktops 1 to 3, changed when you open the desktop and put back when you turn it off | **Desktop › A picture for each desktop** (unlock desktop controls first) |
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

Quit A-Worthy Desktop with ⌘Q, then run:

```sh
./scripts/install-app.sh
```

The script builds the app, runs its smoke test and installs it as `/Applications/A-Worthy Desktop.app`. It moves the earlier copy to `~/Library/Application Support/A-Worthy Desktop Backups`. If the app is running or a check fails, it stops and leaves the installed copy in place. It does not open the new copy.

To update an existing copy outside Applications, check which copy opens at login first. When a login item uses the current location, keep that path. Set `current` to the full path of the app already installed and `built` to the signed combined build.

```sh
AWORTHY_INSTALL_DIR="$(dirname "$current")" ./scripts/install-app.sh --app "$built"
```

Use `--retire "/path/to/A-Worthy Desktop.app"` only for an unused copy. The installer refuses to retire the target of the A-Worthy login agent or replace a paired installation with a build missing the renewal helpers. It leaves the login agent and Inbox pairing untouched.

To go back to an earlier version, quit the app, move the installed copy aside, then restore the backup under the original name at the same path.

`package-app.sh` builds without installing and writes `dist/A-Worthy Desktop.app`. Crash reports appear in `~/Library/Logs/DiagnosticReports` as `AWorthyDesktop-*.ips`.

To check the manager window without screen recording permission, render it to a PNG:

```sh
app='dist/A-Worthy Desktop.app/Contents/MacOS/AWorthyDesktop'
"$app" --render-preview "$(mktemp -d)" preview.png light Themes
```

Pages are `"Set up"`, `Themes`, `"Desktop surfaces"`, `Launcher`, `Companion` and `Restore`; appearance is `light` or `dark`.

The desktop logo sits in the left quarter of each display, so it stays clear of a centred photo wallpaper. Its size, position and strength (40% light, 28% dark) are set at the top of `Sources/DesktopFeatures/WatermarkPresentation.swift`.

If nothing is turned on yet, the app opens on **Set up**. That page asks for one confirmation, then turns on what you ticked. On the **Desktop** page, wallpaper and folder changes require unlocking desktop controls and confirming the individual previews. Dock and native menu bar controls use guided steps in System Settings. Application icon overlays are scoped to the A-Worthy launcher.

## Handover for the next developer or agent

Last updated 26 December 2026. Update this section whenever you open, merge or close a pull request.

### Where the work stands

| Source | Included in 0.4.0 (18) |
| --- | --- |
| `wallpaper-per-desktop` · #65 · `73d5424` | Separate pictures for Teaching, Development and Administration |
| `claude/peaceful-mccarthy-9x7tmp` · #66 · `74adcc1` | Set up, version display, installer and handover |
| `codex/inbox-reliability` · `b08b485` | Inbox 3.1, nine-app diagnostics, alert cleanup, status bell and independent renewal |
| `codex/desktop-reconciled` | Preserves the login path and renewal helpers, handles the Companion startup link and keeps the original wallpaper available after a failed change |
| Full-screen follow-up | When macOS omits a newly created Space, use the focused window's full-screen flag on a single display with existing Accessibility access |

The combined release is merged in #65, #66 and #67, with full-screen handling in #68. Keep the private theme and signing settings out of Git.

### Desktop monitor

In **Set up → Desktop monitor**, use **Resume** to enable quiet checks, **Pause** to stop them and **Reset results** to clear local results. The opt-in monitor runs with the app. It observes the main display while awake and keeps one local summary under `~/Library/Application Support/A-Worthy Desktop/Desktop Monitor`. It never controls the pointer, changes Spaces, opens test windows, takes screenshots or sends data. The optional quiet repair re-registers existing A-Worthy panels after sustained problems on the active desktop. CPU and resident memory refer to A-Worthy Desktop. The renewal label describes configuration only.

**Assigned** requires both panels to be listed on that desktop. The remaining columns use natural activity. A Dock cycle requires a reveal and a later hide on the same visit. A full-screen result requires an identifiable source desktop and a confirmed full-screen Space. Ambiguous transitions, short visits and features left off may stay pending. No artificial input is needed. For non-interactive tests use `./scripts/test.sh --jobs 2 --filter DesktopHealth`.

### Remaining checks

1. For a live upgrade, verify the existing app's path, signing identity and login item. Keep the login location stable using the in-place update above. Confirm the sidebar reports 0.5.0 (19).
2. Check that the bell beside Wi-Fi opens **Companion**, shows the paired iPhone, and that the separate renewal service is healthy. Desktop setup should leave these settings unchanged.
3. The live **Turn on** confirmation can restart the Dock or request access to calendars, notifications and reminders. Review the selected features first.
4. To test actual wallpaper switching, choose a picture for each desktop and follow [Workspace docks](docs/workspace-docks.md#a-picture-for-each-desktop). Preview mode and automated tests use temporary data.

### How to work on the code

1. Use a Mac with macOS 27.2 or later. Linux cannot compile the app.
2. Branch from `main`, or from the branch your change depends on.
3. Run `./scripts/test.sh`. It checks the shell scripts, runs the Python tests and then the Swift tests. One Swift test, `folderIconRoundTripOnDisposableCheckoutFolder`, is skipped by default.
4. Run `./scripts/package-app.sh "dist/my-change/A-Worthy Desktop.app"`. It refuses to overwrite an existing app.
5. Run the built app's smoke test. It uses a temporary folder and does not touch the desktop.

   ```sh
   "dist/my-change/A-Worthy Desktop.app/Contents/MacOS/AWorthyDesktop" --smoke-test "$(mktemp -d)"
   ```

6. Render each page you changed in light and dark. The command is under [Install and check](#install-and-check).
7. Raise `CFBundleShortVersionString` and `CFBundleVersion` in both `Packaging/App-Info.plist` and `Packaging/Widget-Info.plist`. The owner tells copies apart by this number.
8. Open a draft pull request and list what you did not test.

### Where things are

| Folder | Contents |
| --- | --- |
| `Sources/DesktopCore` | Rules with no AppKit code. Put new logic here so it can be tested. |
| `Sources/DesktopIntegrations` | Wallpaper and folder icon changes, with backups |
| `Sources/DesktopFeatures` | Dock, top bar, launcher, companion and lessons. `DesktopFeaturesController` holds their settings. |
| `Sources/AWorthyDesktop` | The manager window. `DesktopModel` connects the pages to the features. To add a page, add a case to `DesktopPage` and to `pageContent` in `DesktopWindow.swift`. |
| `tests` | Swift, Python and shell tests |

### Things that go wrong

- Without `private-assets/theme`, the app builds with no mascots or logo. Git ignores that folder, so copy it from the owner's Mac.
- `@State` does not compile with Command Line Tools alone. Copy the `ViewState` alias at the top of `DesktopWindow.swift`.
- Do not lay out a hosting view inside `DesktopFeaturesController.init`. The app aborts at launch.
- Do not call `QLPreviewView.close()`. Set `previewItem` to `nil`.
- Turning the A-Worthy dock on rewrites the macOS Dock settings and restarts the Dock. Use `demo: true` in tests and previews.
- Two copies of the app share one bundle identifier and one settings folder. Run one at a time.

More of these are in `.clawness/memory.md`.

## Documentation

- [Optional A-Worthy Pointer helper](tools/AWorthyPointer/README.md)
- [MacBook audit and collector](docs/system-audit.md)
- [Architecture and restore design](docs/architecture.md)
- [Implementation roadmap and test matrix](docs/roadmap.md)
- [Review, packaging and acceptance](docs/review.md)
- [Nunito licence](Assets/Nunito/OFL.txt)
