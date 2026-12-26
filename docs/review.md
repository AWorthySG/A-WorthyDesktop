# Review and acceptance

## Review the application

1. Open the local A-Worthy Desktop bundle. Switch between System, Light and Dark in **Themes**. The system appearance choice follows the Mac. Wallpapers and folder icons have explicit previews and confirmations.
2. In **Launcher**, add applications and use keyboard search or favourite rows. Assign an individual image or use the available theme icon for an app entry. The original app opens through macOS.
3. In **Companion**, choose a sticker from the A-Worthy archive and place it in a corner. You can also enable the A-Worthy menu bar item or the separate desktop top bar. The animation moves the original sticker briefly and uses a still pose when Reduce Motion is active. The companion stays out of pointer interaction while idle.
4. In **Desktop surfaces**, the reviewed wallpaper adapter requires one active display and a readable static PNG, JPEG or single-image HEIC as the current wallpaper. With more than one desktop Space, first use the guided step **Show wallpaper on all Spaces** (System Settings › Wallpaper) so macOS uses one wallpaper for every Space. The folder adapter starts with a writable local folder with its default icon. Use a disposable folder for the first round trip. Dock and native menu bar changes use settings you observe and confirm yourself.
5. **A picture for each desktop** sets a still picture on desktops 1 to 3 as you open them. It needs one display, **Show on all Spaces** turned off, and a still picture as the current wallpaper of each desktop. Check on the audited Mac that each desktop keeps its own picture, and that every desktop gets its earlier picture back after you turn the switch off and open it. See [Workspace docks](workspace-docks.md#a-picture-for-each-desktop).
6. In **Restore**, restore saved app and desktop changes. A conflict leaves its backup in place and appears in the recovery list. Complete any guided steps there, including when the original native setting must be reselected in System Settings. Widgets can be removed through the widget gallery.

## Set up page and Inbox (0.3.1)

1. Open **Set up**. Features that are already on show **On** and cannot be unticked there.
2. Untick one feature, press **Set up my desktop** and read the confirmation. It lists only the ticked features that are off.
3. Press **Turn on**. The message at the top names what was turned on. The unticked feature stays off.
4. **A picture for each desktop** needs at least one chosen picture. It stays unavailable while the single themed wallpaper is applied.
5. Compare the version and folder under **This copy of the app** with the copy you meant to open. If paired, **Manage iPhone renewal** opens Companion. The wallpaper controls link to Desktop surfaces when locked.
6. Verify that the Inbox bell beside Wi-Fi opens renewal details. Check the version and next check in Companion after an in-place upgrade. The separate background job and the login item are independent.

## A-Worthy top bar

In **Companion**, enable **Show A-Worthy top bar**. The app places its own Nunito strip below the macOS menu bar with network and battery status, a clock, launcher search and a shortcut to the A-Worthy Theme Manager. The strip floats over normal windows. It steps aside when you point at a window underneath it. Check the six shortcuts, the workspace menu, battery and clock in light and dark appearances. On a MacBook with an automatically hidden menu bar, check both sides of the camera gap. The menu bar item has a separate toggle. Use **Restore original appearance** to restore your saved A-Worthy controls.

## Everyday features (0.2.0)

All of these are off until you turn them on. **Restore original appearance** turns them off again.

| Feature | Where to turn it on | What to check |
| --- | --- | --- |
| Launcher shortcut | **Companion › Every desktop, every day** | Choose ⌥ Space, ⌃⌥ Space or ⌘⇧ Space. Press it in another app on a second desktop Space. The launcher opens on that Space with the search field focused. Press it again or Esc to hide it. If another app already uses the combination, the page shows an error. |
| Folders, documents and websites | **Launcher › Add** | Add a folder, a PDF and a website. Each opens in Finder, its default app or the browser. Search finds them by name. |
| Work modes | **Launcher › Work mode** | Star apps, choose **Save Current Favourites to "Marking"**, then switch to Teaching and back. Favourites, visible shortcuts and the appearance follow the mode. Use a shortcut's **⋯** menu to hide it in a mode. |
| Today | **Companion › Show today's calendar and reminders** | Allow Calendar and Reminders access when macOS asks. The top bar shows the next lesson with a countdown. Click it for the Today list. The menu bar panel shows the same list. |
| Today widget | Widget gallery › **A-Worthy Today** | Needs a signed build with an App Group, as for the theme widget. Without one, the widget shows set-up text. |
| Open at login | **Companion › Open A-Worthy Desktop when I log in** | Log out and back in. The top bar, companion and launcher shortcut return without the manager window. If macOS asks for approval, use **Open Login Items**. |

Closing the manager window no longer quits the app, so the desktop surfaces stay on. Quit from the menu bar panel or with ⌘Q.

## Local data and removal

A-Worthy keeps imported themes, media, app preferences, verification records and the recovery journal in its user Application Support directory. Keep that directory and any wallpaper URLs macOS still uses until restoration is verified. Once **Restore** shows that supported surfaces are back to their original appearance and guided steps are complete, quit the app and move its bundle to Trash. Keep a private copy of the recovery records if you need them later.

The folder icon adapter supports user-owned local home folders. The wallpaper adapter stops qualifying its target when the screen arrangement or active Space changes. Live and dynamic wallpaper, other displays and Spaces, and pre-existing custom folder icons require separate qualification.

## Widget signing

The nested WidgetKit extension in the local ad hoc build uses the built-in A-Worthy palette and follows macOS appearance. To share the manager’s selected theme with the widget, provide a signing identity and an authorised App Group. Set `AWORTHY_SIGN_IDENTITY` and `AWORTHY_APP_GROUP` when running `scripts/package-app.sh`. A registered `group.` identifier requires provisioning profiles for both bundle identifiers. Set their paths in `AWORTHY_HOST_PROFILE` and `AWORTHY_WIDGET_PROFILE`. Verify the resulting widget in the macOS widget gallery using the signed host and extension. Use Developer ID signing and notarisation for distribution beyond the original local build. [Apple App Groups](https://developer.apple.com/documentation/xcode/accessing-app-group-containers)

## Automated verification

`./scripts/test.sh` runs the collector and Swift test suites. To smoke-test the packaged application with isolated app data, run:

```sh
app='dist/A-Worthy Desktop.app'
scratch=$(mktemp -d)
"$app/Contents/MacOS/AWorthyDesktop" --smoke-test "$scratch"
codesign --verify --deep --strict "$app"
```

Run the live wallpaper, guided native settings, and widget gallery checks after approving the review build. The opt-in `AWORTHY_TEST_FOLDER_ICON_ROUNDTRIP=1 ./scripts/test.sh` fixture applies and restores an icon on a newly created checkout scratch folder. Verify restoration on the audited macOS build before generalising to other devices or desktop configurations.
