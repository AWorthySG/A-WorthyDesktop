# Workspace Docks and A-Worthy Shitbox

In **Companion → Menu bar**, turn on **Use the A-Worthy dock**. Under **Dock layout**, select **Follow desktops**. The top bar’s mint workspace menu beside Wi-Fi also changes the layout. The number is the ordinary desktop's position on the main display in Mission Control.

| Desktop | Layout | Default order |
| --- | --- | --- |
| 1 | Teaching | Whiteboard, PDFgear, Chrome, Class, Shots, Calculator, Teach, Safari |
| 2 | Development | ChatGPT ▴, Claude ▴, Chrome, Safari, Terminal, GitHub, Finder |
| 3 | Administration | WhatsApp, Telegram, Mail, Calendar, Drive, Reminders, Finder, Safari |
| Other | Classic | Your existing pins, running apps, stacks and folders |

The custom Dock follows the active Space. Moving between desktops leaves existing windows, timers, calendar preferences and launcher favourites alone. It leaves the wallpaper alone too, unless you turn on **A picture for each desktop**. **Teach** still starts or ends a timed session and can hide unrelated windows. Selecting the Teaching layout alone does neither. GitHub and Drive open on the web.

The launcher strip and A-Worthy menu bar item use the caption-free Education logo, including on a login launch with the manager closed. The mark adapts to light and dark appearances. The strip has six adjustable shortcuts for each desktop. See [Workspaces](workspaces.md) to change them. Press Control–Option–1 through Control–Option–6 to use those shortcuts in the order shown. On a narrower display the strip shortens labels, stacks the date above the time, or groups the app shortcuts in **Apps**. It keeps the same button size after a restart.

### Keep windows below the launcher

In **Companion → Menu bar**, enable **Show A-Worthy top bar** and **Keep windows below the launcher**. If prompted, allow **A-Worthy Desktop** in **System Settings → Privacy & Security → Accessibility**. The setting applies to all three desktops and is saved between launches.

When you open an app, create a window or bring a window forward, A-Worthy leaves a six-point gap below the launcher. It preserves the window’s width and horizontal position and only reduces its height if it would extend past the usable bottom edge. An auto-hidden Dock leaves that space available. Windows already below the launcher stay where they are.

You can still drag and resize windows. By default A-Worthy fits new windows once. Turn off **Only position newly opened windows** in Workspaces to check again on focus. It skips full-screen windows, dialogs, floating panels and windows on other displays. Some apps restrict moving or resizing their windows. Turning the setting off stops future adjustments and leaves current positions in place.

### Full screen and ordinary desktops

Keep one copy of A-Worthy Desktop running. You can close the manager or leave it on another desktop. The launcher and Dock join all ordinary desktops, even when the app starts during a full-screen session. Full screen hides both automatically. A standard window enlarged to fill the desktop keeps the usual controls.

With **Automatically hide the dock** enabled, the launcher stays available on ordinary desktops. Move the pointer to the bottom edge to reveal the Dock. Changing auto-hide can restart the macOS Dock. After that restart or a desktop switch, A-Worthy checks whether either panel lost its place on any ordinary desktop and restores it if needed. The Dock also checks when it slides up.

A-Worthy listens for changes in macOS presentation mode and Spaces. It also recognises presentations that explicitly hide both the system Dock and menu bar. Some apps report no presentation change when they enter full screen. In that case A-Worthy matches the full-screen window numbers on the main display against the windows currently onscreen. Full-screen windows on other desktops leave the panels available. When the ordinary desktop background returns, A-Worthy restores the controls even if macOS still lists the same window as full screen. A-Worthy checks again briefly after launch, wake and Space or display changes. It keeps lesson timers, the file organiser and the current workspace running throughout.

The window-number check reads macOS Space metadata without taking screenshots. The format can change with macOS. If there is no matching window or presentation signal, the panels remain available. A borderless window can therefore behave like a regular window.

### Choose an assistant

On Development, click **ChatGPT ▴** to choose **ChatGPT** or **Codex**. Click **Claude ▴** to choose **Claude** or **Claude Duet**. You can also right-click a tile and choose an app directly. On Teaching and Administration, look under **More** for the same menus outside a timed lesson.

ChatGPT opens in the browser when only the Codex app is installed, even if that app is named ChatGPT. Claude opens on the web if its desktop app is missing. Codex and Claude Duet require their installed apps. A dimmed choice means the Dock couldn’t find that app.

**Safari** has its own tile in all three layouts. When space is tight, look in **More** for the last shortcuts. Existing custom orders keep the earlier of the two ChatGPT and Codex positions for the shared menu.

### Make the Dock comfortable

- The workspace layouts always show bold Nunito labels. Choose Standard (16 pt), Large (18 pt, default) or Extra large (20 pt). Hover magnification can be turned off or set to 10% or 20%.
- **More** holds additional pinned apps, running apps, websites, folders and any shortcuts that would not fit. **New group** lets you name an app group, choose a mascot and select apps. Use the group's menu to edit or delete it.
- To swap two tools, enable **Allow drag to rearrange** in the layout menu, drag one shortcut onto the other, then turn it off to lock the result. The order is saved separately for each layout. Shitbox, More and the Bin stay at the end. **Reset this layout’s order** restores the default order.
- Pick a specific layout to keep it on all desktops. Choose **Follow desktops** to resume switching. **Classic** brings back the previous A-Worthy layout without restoring or rewriting macOS settings.

### A picture for each desktop

In **Desktop surfaces**, enable desktop controls and find **A picture for each desktop**. Choose a still PNG, JPEG or single-image HEIC for Desktop 1 (Teaching), Desktop 2 (Development) or Desktop 3 (Administration), then turn on **Change the picture when I switch desktops**. A desktop without a chosen picture keeps its own. So does every other desktop.

1. In **System Settings › Wallpaper**, turn off **Show on all Spaces**. With it on, macOS gives every desktop the same picture, and the picture changes each time you switch.
2. Open each desktop once. macOS lets an app set the picture of the active desktop only, so A-Worthy changes a desktop the first time you open it. After that macOS remembers the picture for that desktop.
3. To change a picture, choose another one in the card. To stop, turn the switch off and open each desktop once more.

Before the first change on a desktop, A-Worthy saves the earlier picture, its scaling and a private copy of the file. After you turn the switch off, remove a desktop's picture or use **Restore original appearance**, that desktop gets its earlier picture back the next time you open it. The card and the **Restore** page list the desktops that are still waiting. If you choose a different picture in System Settings while the switch is off, A-Worthy leaves your choice alone.

- The picture follows the desktop number, not the Dock layout you pick by hand. It works whether or not the A-Worthy dock is on.
- A-Worthy changes nothing while a second display is connected, or while a desktop shows a moving or system wallpaper that it could not put back. The card says which desktop it left alone and why.
- While the switch is on, a picture you set by hand in System Settings is replaced the next time you open that desktop. Your picture becomes the one A-Worthy puts back later.
- If you reorder desktops in Mission Control, the pictures follow the new numbers as you open each desktop.
- The single themed wallpaper and this feature do not run together. Restore one before you use the other.
- The framed launcher photo belongs to one wallpaper. It hides on a desktop that shows a different picture.

### Mascot artwork

The three workspace Docks, the assistant menus, the six pinned app shortcuts on the top bar and the Shitbox header share a set of 29 caption-free stickers. Nunito captions, unread counts, menu arrows and the red live lesson light stay separate so they can change while the app runs. The artwork only changes how A-Worthy draws the controls.

For a personal build, place the optional square PNGs in `private-assets/theme/assets/dock/` before packaging. The file name is the lowercase tile caption with spaces replaced by hyphens, such as `github.png`, `shitbox.png` or `claude-duet.png`. Match the original sticker's 7% transparent margin on each edge. Packaging keeps the originals local and creates small copies for the app. Builds without a particular sticker use that tool's existing artwork. To revert, restore the previous app bundle or move this folder out of the theme and rebuild.

For a background upgrade while an app is full-screen, pass `--desktop-only --resume-desktop 2` to retain Development until macOS reports an ordinary desktop. Use 1 or 3 for Teaching or Administration. This launch hint is temporary and preserves the saved layout choice.

### File a worksheet

1. Click **Shitbox** in the Dock or choose **Open A-Worthy Shitbox** from the layout menu. With A-Worthy Desktop active, press **⇧⌘I**. Use **⌘R** to refresh.
2. Search by file name or choose Downloads, Telegram, Claude Outputs, Screenshots, Photos, PDFs or Documents. Select a file for Quick Look. The preview takes about 56% of the window. Drag the divider left to enlarge the preview or drag the bottom edge of the window down for a taller page. **Finder** reveals the original.
3. Choose **Copy to folder** and check the destination shown. The active student folder is offered when available. Materials uses the selected teaching folder or the class folder from your earlier lesson setup. Right-click **Class** or **Shitbox** to choose a teaching folder. You can also pick another folder for just this copy.
4. **Rename** keeps the extension. **Undo** can reverse a successful copy or rename from this session. Tools lists up to 30 recent changes. Undoing a copy moves the unchanged duplicate to the Bin after confirmation. A modified or replaced file is protected. Existing files are never overwritten.
5. **Copy & Open Whiteboard** puts the file on the clipboard. Paste with **⌘V** in Whiteboard if it accepts that file type.

The combined view includes up to 100 recent files per direct source. Telegram covers local files in Downloads/Telegram Desktop. Screenshots include the configured capture folder, its three newest monthly folders and Desktop captures. Recent documents come from a local Spotlight search of your home folder for supported formats edited in the last 30 days. Results depend on indexing and folder access. An unavailable source can be skipped. No organiser action uploads files or automatically moves them.

### Find a Claude output

Click **Shitbox → Claude Outputs** or right-click Shitbox on a workspace Dock and choose **Show Claude Outputs**. The tab reads **iCloud Drive → A-Worthy Claude Outputs** and its subfolders.

1. Select a **subject**. Its row shows the latest output date and total file count. The subject with the most recent output comes first.
2. Select a **date** to see its files in order of last edit, newest first. For example, a file inside *13 December 2026, Sunday* stays under that date even if you edit it later. When a folder has no date, Shitbox uses the file’s modification day in Singapore. Files without either date appear last under **Undated**.
3. **Expand all** opens the full list. **Collapse all** returns to the subject overview. Search combines subject, date, folder and filename terms and opens matching groups. Clear search to return to your previous groups.

Each subject has a consistent colour. Light mode uses a soft pastel gradient that fades towards ivory. Dark mode uses pastel lettering over a muted gradient. Indented calendar rows use the date in Singapore, so the same day keeps its colour across subjects, searches and restarts. **Undated** uses a neutral shade. These colours appear automatically every time you open A-Worthy Desktop. The folder and calendar symbols, labels and counts also distinguish the groups.

The subject comes from the first folder below the output root, skipping date folders. Earlier numbered English and Additional Mathematics folders appear alongside their newer equivalents in one group per subject. Broad categories such as A-Level Economics remain separate from H2 Economics. Files at the root appear under **Other**. Grouping only affects this view and preserves all original paths.

- **Open in Finder** opens the output folder. After selecting a file, **Finder** reveals that specific original. The usual drag, copy and rename actions still apply. Renaming an iCloud original changes its name on synced devices.
- Shitbox reads metadata when opened or refreshed. The Claude tab searches the whole folder, including files outside the 100 recent results in **All**. It skips hidden files, unfinished downloads, linked folders and packages.
- A cloud-only file stays in iCloud while you browse. Choose **Open** to download it, then press **⌘R** to refresh its preview. If the folder is unavailable, check its location and access in Finder and refresh. Other tabs load independently.

### Find a photo

Select **Photos** to see image thumbnails from Downloads, Telegram, Claude Outputs and screenshots, plus recent pictures saved directly in Pictures and on the Desktop. Select a thumbnail for a larger preview. Search by filename, ⌘-click to select several photos, or drag them into a folder or compatible app.

This tab works with image files such as HEIC, JPEG, PNG and WebP. It skips the Apple Photos library. To include a photo stored only in Apple Photos, export it to Pictures or Downloads and refresh with **⌘R**.

### Drag files out of Shitbox

- Drag a row by its icon or name, or select it and drag the **Drag file** strip below the preview. You can still scroll and select text inside Quick Look.
- To send several files together, hold **⌘** while clicking individual rows, or **Shift** to select a range. Drag the selected rows or the **Drag N files** strip. Filtering removes hidden files from the selection.
- Drop onto a Finder folder or a window that accepts the file type. For example, drop a worksheet onto an email draft. The receiving app decides which formats it accepts.
- Shitbox offers a copy and keeps the original. The A-Worthy Dock’s **Class** folder accepts copies when configured. A-Worthy folder tiles preserve existing files by giving copies distinct names. The A-Worthy **Bin** refuses Shitbox drops. Undo a drop at its destination. Shitbox’s **Undo** only covers its own **Copy to folder** and **Rename** actions.

### How switching works

The app listens to Space, wake and display notifications. It compares visible window numbers with macOS Space membership, including unique desktop backgrounds. It does not capture screen images for this or use private frameworks. Full-screen apps are excluded from the numbering. During ambiguous transitions the last recognised layout remains. A cold launch with no match starts in Classic. The saved membership format is macOS-specific and may change. The manual selector works independently of detection.

### Release checks

Run `./scripts/test.sh` and use the packaged app's `--smoke-test` with a temporary storage directory. For a visual check, run the packaged executable with `--render-preview /path/to/temporary-storage /path/to/docks.png light Docks` or use `dark`. This renders the three default layouts using the local artwork and pins without starting a lesson or changing desktop settings.

1. Launch with `--desktop-only` and leave the manager closed. Switch between Teaching, Development and Administration. Check the launcher and reveal the Dock on each desktop. Confirm the profile changes without opening the manager.
2. Leave the manager on Desktop 3. Put another app in full screen, then swipe to Desktop 2 while that app is still in full screen. Both panels should be available on Desktop 2 and hidden on the full-screen Space. Exit full screen and repeat the desktop switches. Check that the manager stays on Desktop 3 and the full-screen app does not consume a desktop number.
3. With auto-hide enabled, start A-Worthy in the background while another app is in full screen. Switch to each ordinary desktop. Verify the launcher appears, the matching Dock rises at the bottom edge, and the Dock slides away when you move clear of it. Repeat after toggling auto-hide off and back on.

Test Shitbox actions with disposable files, including a name collision and edits before Undo. Drag a single row and a multiple selection from the preview strip to a file receiver. Verify each copy against its original and confirm that cancelling the drag leaves both folders unchanged.
