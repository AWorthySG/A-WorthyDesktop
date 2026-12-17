# iPhone Home Screens

Open [the interactive preview](index.html) in a browser. Select Teaching, Development, Administration or Personal. Compare both phone sizes, light and dark appearance, and large or labelled icons. Tap a tile for setup instructions. A wallpaper you choose stays in the current tab. The preview makes no changes to your phone.

[Shared Dock](shared-dock.html) shows the four shortcuts used on every page. [Unread Dock](unread-dock.html) compares that layout with a folder of original apps in the fourth slot. Open the folder to see sample badge counts. Home Screen shortcuts do not carry the original app badges.

## Optional local icons

The previews use initials by default. To see the artwork, extract the A-Worthy iPhone Icon Kit and copy its **Icons** folder next to this file. Keep the 29 lowercase PNG filenames. Add `?art` to the end of each local HTML address and reload. The Home Screen preview offers a download link when you select a loaded PNG.

To include the optional logo, put `desktop-wordmark.png` and `education-menu-bar-mark.png` in **Icons** and use `?art&logo`. Missing files fall back to text. Keep private artwork outside the tracked files. The previews share [Nunito](../../Assets/Nunito/OFL.txt) with the desktop app.

## Set up one shortcut

1. In Shortcuts on your iPhone, add an **Open App** action and select the installed app. Choose ChatGPT for the Codex tile to open ChatGPT directly.
2. Run it once. Choose **Add to Home Screen**, tap the icon, choose **Choose File**, then pick the matching PNG. Give the shortcut a short name.
3. Choose your own links and folders on your phone. Keep original messaging icons in an Unread folder if you want to see badges.
4. To undo a change, remove the new shortcut from the Home Screen. Leave the original app installed.

## Optional unsigned drafts

Run `swift MakeShortcuts.swift` from this directory on a Mac. It writes 21 unsigned, single-action Open App drafts to the ignored `drafts/` directory and skips existing filenames. The Codex and ChatGPT drafts both launch ChatGPT. Review each destination before using it. The generator does not sign, install or run shortcuts. Use Shortcuts on your Mac to sign a draft before sharing it, or create shortcuts manually on your phone.
