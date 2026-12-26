# A-Worthy Desktop 0.4

Open **Workspaces** in the A-Worthy Desktop sidebar to adjust the launcher, classroom privacy, window behaviour and projects. To change what already appears in your Dock, use its workspace menu. Launcher order and Dock order are saved separately.

## Shortcuts

| Desktop | Control + Option + 1 through 6 |
| --- | --- |
| Teaching | Whiteboard, LMS, PDFgear, Calculator, Class Files, Shitbox |
| Development | ChatGPT, Codex, Claude, GitHub, Adventure, Lure Master |
| Administration | WhatsApp, Telegram, Mail, Calendar, Drive, Reminders |

Drag a pair of shortcuts to swap them. Drop a local application onto a slot or choose a replacement from the menu. **Reset row** restores just the selected row. Turn off **Change shortcuts with each desktop** for a single row. Full screen still hides both panels.

Compact mode uses smaller controls while keeping your saved sizes. The launcher and Dock can use a different pastel tint on each desktop, with optional daylight variations. Gentle animations are optional and respect Reduce Motion.

## Privacy for lessons

The shield turns on by default during Teach sessions and when macOS reports a mirrored display. Change these triggers independently. For a Zoom or Meet screen share, use the workspace menu to turn on **Classroom privacy** before sharing. A-Worthy cannot reliably detect every screen-sharing app.

While active, the shield hides personal agenda details, app unread counts, file search and previews, the Shitbox browser, project names and the framed launcher photo. The Teach action leaves the lesson folder closed. Choose Class Files to open it yourself. An existing manual shield remains enabled after a lesson. An override during an automatic session expires with the session.

A-Worthy can only cover the photo when the launcher has a matching framed-photo guide. Finder, regular wallpaper images, WidgetKit widgets, other apps and macOS notifications can still display personal information. Share a single window where possible.

## Windows and saved projects

Enable **Keep windows below the launcher** under Companion to fit new windows automatically. The default **Only position newly opened windows** avoids refitting manually positioned windows on focus changes. **Never move** excludes individual apps. Window control needs Accessibility permission for A-Worthy Desktop.

**Side by side** uses the front two eligible app windows. **Save layout** records relative sizes and positions on this desktop, without saving titles. **Restore** fits matching open windows on the same desktop. Enable **Use saved app sizes** if you also want new windows to inherit those sizes. Full screen, excluded apps, floating windows and unsupported windows are skipped.

Edit a starter project or create one with your own apps, folders and links. Capture positions with the relevant apps open. Resuming opens those targets and tries to restore matching positions on the original desktop. A project cannot reconstruct unsaved documents or terminals. Project settings stay on this Mac.

## Launcher commands

Open Launcher and type **>** for a list. Use the arrow keys and Return. You can also type a supported phrase directly.

- Open today’s economics worksheets
- Show yesterday’s Claude outputs
- Find duplicate downloads
- Open shelf
- Start teaching for 90 minutes
- End teaching
- Arrange windows side by side
- Save window layout
- Restore window layout
- Open SingaporeScape development
- Privacy on
- Repair bars

These are local commands. A timed lesson uses the requested length for that session. The usual timer preference returns when the lesson ends.

## Shitbox

**Shelf** holds temporary references to files across folders. Add selected files or drop files onto it. **Favourites** keeps pinned files and folders between launches. Drag the divider to resize the preview. When a filename or subject suggests a unique destination, review the suggested folder and confirm before copying. **Tools** keeps up to 30 recent copy and rename actions for the session. Undo refuses to replace a changed file.

**Today’s outputs** and **Yesterday’s outputs** use Singapore dates. Results include saved Claude outputs, labelled downloads and the immediate files of the ChatGPT folder you choose in Tools. They do not access conversations or download your chat history.

**Duplicates** runs on request and compares local bytes. It examines up to 200 recent Downloads and Telegram entries, at most 32 MB per file and 128 MB of reading per scan. It skips placeholders and unsafe entries. No files are automatically removed.

## Quiet checks

**Set up → Desktop monitor** observes normal use. It can stop after every desktop passes, or keep checking if you switch off that option. Use **Run again** to start a fresh checklist. New builds start fresh. If you never use full screen, the corresponding checks will stay pending. Pause at any time.

The card identifies repeated panel problems, CPU at or above 25% of one core and memory at or above 500 MB sustained for 30 seconds. These are prompts to investigate. **Repair bars** reattaches enabled panels without restarting the macOS Dock. Pausing checks leaves iPhone renewal running. Renewal warnings remain in the app and bell. Urgent pop-ups are opt-in under Companion.
