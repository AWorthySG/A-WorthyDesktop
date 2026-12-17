# Scriptable fallback

Use [NativeInbox](../NativeInbox/) for the current iPhone app. These optional scripts preserve the older eight-source workflow for WhatsApp, Telegram, Messages, Apple Mail, Facebook, Instagram, ChatGPT and Claude. They show the Scriptable icon on system banners. Calendar entries show only a time and app name. Rednote requires NativeInbox.

## Build and check

On a Mac with Swift and Node.js 20 or newer, run these commands from this directory. The first step fills missing artwork with placeholders. See NativeInbox for importing local artwork.

```sh
(cd ../NativeInbox && swift Tools/PrepareArtwork.swift)
node build.cjs
node --test tests/*.test.cjs
```

The build embeds the shared artwork, Nunito and its licence in two standalone, ignored files under `build/`. Tests simulate Scriptable in memory. For an optional offline layout check, run `node tests/web.cjs` with Playwright and Chromium installed. Set `CHROMIUM_PATH` to use an existing Chromium executable.

## Switch over only if needed

1. Keep original alerts available while testing. If you already use the native app, disable its forwarding automation before enabling this one. Use one forwarding action per source to prevent duplicate alerts.
2. Open **A-Worthy Inbox.scriptable** and **A-Worthy Capture.scriptable** in Scriptable on your phone. Run **A-Worthy Capture** and choose **Enable original four apps**. For the other four, reopen Capture and choose **Add Facebook, Instagram, ChatGPT and Claude**. Grant Scriptable notification access if you want pop-ups. Use **When Unlocked** for preview privacy.
3. If your iOS version offers a compatible incoming notification trigger, select the source apps in Shortcuts. Pass a Text action to Scriptable’s **Run Script** action for **A-Worthy Capture**. Insert the four notification variables as shown below, keeping the separators around empty fields. Exclude Scriptable and NativeInbox from the trigger.

   ```text
   [Bundle Identifier]|AW2|[Title]|AW2|[Subtitle]|AW2|[Body]
   ```

4. Use **Send eight test banners** or **Send four test banners** and then **Check delivery** in Capture. These silent samples test banners separately from forwarding. Check a real incoming notification before relying on the fallback. Open **A-Worthy Inbox** to browse, search and bookmark receipts. For app links, create an Open App shortcut named `AW` followed by a space and the app name, such as `AW Mail`. Facebook and Instagram use their home links.

Receipts stay in Scriptable’s local library. Entries, including bookmarks, expire after seven days on the next capture, inbox open or widget refresh. The optional widget shows counts without message text. **Stop all pop-ups** silences banners. To stop recording, disable the Scriptable automation as well. Restore your preferred alerts before switching back.
