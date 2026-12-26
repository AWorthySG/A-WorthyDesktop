# A-Worthy Inbox 3.1 for iPhone

The yellow bell identifies A-Worthy Inbox. Each new alert names the source app and includes its matching mascot as a thumbnail. The nine sources are WhatsApp, Telegram, Messages, Mail, Facebook, Instagram, ChatGPT, Claude and Rednote (小红书). iOS controls thumbnail visibility and placement. The optional Lock Screen widget opens the inbox without displaying message text or an unread count.

The thumbnail comes from a local PNG in NotificationArt. The app can deliver text alone if the artwork is unavailable or iOS rejects the attachment. Existing notifications keep their original appearance. When updating an existing installation with the same bundle identifier, keep your current Shortcuts automation.

## Delivery and clearing alerts

Opening a preview or tapping a live alert marks that preview read and clears its A-Worthy notification. Explicit dismissals reported by iOS do the same. Letting a temporary banner fade or flicking it away does not count as reading it. In **Unread**, the expanded preview stays visible until you collapse it. Saved previews, reply flags and scheduled snoozes are preserved.

**Settings → Notifications → A-Worthy Inbox** on iPhone controls delivery and banner style. Choose **Immediate Delivery** and **Temporary** for banners that disappear by themselves. In Inbox, open **Health → Delivery timing** and pull to refresh. The figures cover live previews still in Notification Centre, from import to recorded iOS delivery. They exclude waits before Shortcuts hands off a preview and any time before you notice the banner.

The original apps do not send read receipts through this shortcut. To catch up manually, choose **Briefings and inbox actions → Mark filtered alerts as read**. The optional Shortcuts action **Mark A-Worthy previews read** takes one app and updates existing previews for that source, leaving future snoozes alone. Use it only when you want to acknowledge all current previews for that app. It never changes messages or unread flags in the original app.

## Using Inbox 3.1

- **Smart order** puts starred conversations first, then Family, Teaching, Administration, Development, Social, Other and Promotions. Choose **By date** or **By app** to switch back. An existing By app preference is preserved.
- Tap the coloured label on a preview to assign its conversation to a category. **Automatic** restores on-device keyword and app matching. Family is manual. Rules apply to every notification with the same app and title. Check for shared names before muting.
- In **Search → Filters**, combine an app, sender, category and date range with a keyword and any tab. Searching All includes snoozed items. Date ranges include both days.
- Swipe right and choose **Needs a reply**. Review outstanding items in **To reply**. They stay until resolved or dismissed. One daily 6 pm reminder covers the whole list while it has entries. Use **Reply done** after replying in the source app.
- Open a preview and use **Conversation** to mute it for 1, 8 or 24 hours, or mark the whole conversation read across dates. **Undo** restores the unread flags for eight seconds. It does not resend notifications or change messages received after the action.
- The bell menu offers a 60 or 90 minute **Teaching timer**. Only VIPs can interrupt through incoming A-Worthy banners during that period. At the end, the previous mode resumes. Tap the class notification or open **Clipboard → Class recap** to review received previews. The last lesson remains available until another starts. Choose **End now** to finish early. The regular Teaching mode continues to use the app list below.
- **Clipboard → Daily briefing** opens a live overview. Tap a count or category to narrow the list. Optional daily reminders at 8 am and 8 pm open this view. Turn either on under **Gear → Rules**. Times use the local clock.
- Under **Gear → Rules**, temporarily mute Promotions or hide names and text on new A-Worthy notifications. Turning on private previews also protects pending snoozes. Already delivered alerts stay unchanged. A conversation mute overrides VIP. VIPs bypass a general Promotions mute. Original app notifications are managed separately in iOS.
- **Gear → Health** shows the last automatic clear time, how many previews changed to read, and the last measured delivery for each app. Zero means the clear ran with no unread matches. A blank means no measurement yet. Timing starts when Inbox receives the Shortcut payload and ends at recorded iOS delivery. It excludes delays before import and snoozes. Only times and counts are saved for these checks.
- If an alert finishes posting while its app is being cleared, Inbox withdraws that individual alert. Later messages and future snoozes keep their own identifiers.
- **Gear → Health** compares sources that have sent previews to local samples. A sample tests only Inbox delivery. A real import confirms receipt in Inbox. A banner request confirms acceptance by iOS. Neither proves that you saw a banner.
- To add a Home Screen widget, touch and hold an empty space, choose **Edit → Add Widget** and search for **A-Worthy Inbox**. The small size shows your four busiest sources and the medium size shows all nine. Counts refer to unread Inbox previews. The widget uses a local [shared keychain group](https://developer.apple.com/documentation/security/sharing-access-to-keychain-items-among-a-collection-of-apps) for counts and update time only. [WidgetKit refresh timing](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date) can delay changes. The Lock Screen widget stays a private launcher.

### Other controls

- Tap **Unread**, **VIP**, **Saved** or **Later** to filter previews. The counts belong to this Inbox. Tap **All** for the current feed. Search covers snoozed entries too.
- Tap a conversation to see actions, or **Show earlier** to expand a group. The star prioritises the same app and notification title. Titles can represent people or groups. These rules do not use the Contacts app. Remove a VIP with its star or in **Settings → Shortcuts**.
- Tap the bookmark to keep an entry until you unsave or dismiss it. Unsaving an old preview can expire it immediately. Ordinary previews last seven days. A snooze near expiry keeps the entry available for at least a day after the reminder is due.
- Choose **Snooze** for 15 minutes, one hour or tomorrow at 9 am. Use **Later** to cancel. A snooze is an explicit reminder, so it can appear in any mode. Dismissing its entry cancels that reminder. Marking it read leaves the future reminder intact.
- Reading or dismissing a preview removes its matching A-Worthy notification. Long-press a new A-Worthy alert for authenticated actions to mark read, save or snooze for 15 minutes. The original app has independent read status and notifications.
- The badge counts all unread Inbox entries, including unread snoozes. For older installations, tap the gear and choose **Enable badges**. If iOS still has badges off, use **Notification settings → Badges**. Shortcuts forwarding identical payloads within eight seconds produces one alert. Two genuinely identical messages in that interval can also be combined.

The bell menu starts in **All alerts**. You can change it at any time. VIPs pass through every mode unless individually muted. Other previews are still stored and searchable. A mode change does not replay earlier banners.

| Mode | New banners allowed |
| --- | --- |
| All alerts | All nine sources |
| Teaching | WhatsApp, Messages, Telegram, Mail |
| Development | ChatGPT, Claude, Telegram |
| Administration | Mail, Messages, WhatsApp |
| Personal | WhatsApp, Telegram, Messages, Facebook, Instagram, Rednote |

Open the gear and select **Health** to see the last real import, banner status, any last failure, profile expiry and renewal reminder. The standard signing reminder runs 48 hours before expiry. After the paired Mac enables automatic renewal on this build, Inbox schedules a fallback at 24 hours to give the Mac a day to renew first. Reminders require permission and a valid expiry date. A request accepted by iOS does not guarantee a visible alert. **Tests** shows samples separately. **Shortcuts** controls incoming previews.

## Prepare a checkout

From the repository root, run the following commands on a Mac with Xcode.

```sh
cd iOS/NativeInbox
swift Tools/PrepareArtwork.swift
open Previews/LockScreen.html
```

The interactive preview uses the same local files as the app. A clean checkout uses coloured initials so you can exercise all nine sources without private artwork. The tests and the installer run the preparation step automatically. Run it before opening a fresh checkout directly in Xcode.

To reproduce the branded version, supply the path to the **unpacked A-Worthy Native Inbox folder** from the portable kit. This copies only the expected PNGs into ignored paths and derives the nine notification thumbnails from the matching 2× assets. It leaves the Xcode project, signing settings and app data alone.

```sh
swift Tools/PrepareArtwork.swift "/path/to/A-Worthy Native Inbox"
./Tests/run.sh
```

Keep personal signing changes local. The installer can read `AW_PERSONAL_TEAM` from your environment if you prefer to keep your team out of the project file.

## What stays free

You can use your Apple Account in Xcode as a Personal Team. Apple issues a free development profile for seven days. Before the profile expires, rebuild and reinstall the app with Xcode or set up [automatic renewal with A-Worthy Desktop on your paired Mac](../../README.md#automatic-renewal-on-a-paired-mac). Use only one forwarding action per source to avoid duplicate notifications. The iPhone app has no subscription or remote push server. See [Apple’s Personal Team limits](https://developer.apple.com/help/account/basics/about-your-developer-account/).

## First install on your own iPhone

You need a Mac with a version of Xcode that supports your iPhone, an Apple Account and an iPhone running iOS 17 or later. Use this directory on your Mac, or unpack the portable source kit there. Shortcuts and personal automations are separate.

**Already using the trial?** Use your existing project and identifier to update it. This project uses a team-specific identifier for new installations. Switching identifiers creates another app with separate local storage.

1. Install the free Xcode app from the Mac App Store and open it. Complete its first-run setup with iOS support.
2. In Xcode Settings, open Accounts or Apple Accounts and sign in with your own Apple Account. Use **Personal Team**. No paid enrolment is needed for this trial.
3. Plug the iPhone into your Mac with a data cable. Unlock it and accept the trust prompt only for your own Mac. If Xcode prompts for [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device), review the on-device security notice before deciding whether to proceed. A restart and confirmation may be required.
4. Open **A-Worthy Inbox.xcodeproj**. In **Signing & Capabilities**, choose the same Personal Team for both **AWorthyInbox** and **AWorthyInboxWidget** with automatic signing. The shareable project derives the two bundle identifiers from your team automatically. If a name is unavailable on first install, append a unique suffix to **AW_INBOX_IDENTIFIER** under the blue project icon → PROJECT → Build Settings in both Debug and Release. Leave the widget’s .widget suffix in place.
5. Choose the **A-Worthy Inbox** scheme and your iPhone as the destination. Press **⌘R** to build and install. If iOS requests trust for your own development app, review the account under Settings → General → VPN & Device Management on the iPhone before opening the app again. Keep the Apple Account, app identifier and team unchanged for future reinstalls. Leave the original app and its data in place.

See [Apple’s guide to running on devices](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices).

## Sharing a beta

Each person using free signing needs to build their own copy. For installation by invitation without Xcode on the tester’s side, the publisher can enrol in the [Apple Developer Program](https://developer.apple.com/programs/), upload a beta and submit it for external [TestFlight](https://developer.apple.com/testflight/) testing. An external tester then opens the invite on their iPhone and installs the beta through TestFlight. [TestFlight builds](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/) last up to 90 days. This project does not include a published beta or App Store listing.

## Check the Lock Screen

Open **Set up and test**, grant notification access, and check that Lock Screen, Notification Centre and Banners are enabled. Keep previews set to **When Unlocked** for privacy. Select **Tests**, then **Rednote** in the picker and choose **Test one** and lock the phone within eight seconds. Look for the bell mascot and the app name after unlocking. Try **Test all 9 apps** for nine silent samples over 48 seconds. Refresh **Delivery check** before clearing the notifications. Tests never write sample entries to the inbox.

Delivery check looks for a sample with the correct notification text, source and PNG attachment identifier in Notification Centre. Check the actual Lock Screen appearance on the phone. Confirm live forwarding separately using a real incoming notification. Focus, preview restrictions and notification settings may affect the result.

For a fresh device test, use **Clear test alerts** and confirm all rows say **No sample** before starting. Leave the samples in Notification Centre until you refresh the results. Opening or clearing one can remove it from the delivery check.

Debug builds support a one-time Xcode launch variable, `AW_INBOX_SAMPLE_CHECK`. Use `verify` to exercise all nine sources in a temporary store, schedule and cancel a synthetic snooze and check the renewal reminder, `report` to check retained samples, `run` to request alert access and schedule missing samples, or `clear` to remove only test alerts. A lowercase key such as `rednote` schedules just that sample if missing. The app writes results to `Library/Caches/AW-SampleCheck.json`. These include sample names, exact image comparisons, time, settings and an aggregate count of forwarded alerts with matching attachment identifiers. The report contains no message content or real alert IDs. If the phone sleeps during the check, launch again with `report` after the last sample. Verify the timestamp. An ordinary launch leaves the previous report unchanged and schedules no tests.

## Connect Shortcuts when ready

The app has no direct access to other apps’ alerts. **Accept previews from Shortcuts** is off by default. Keep original app alerts available during trials. Use only one forwarding action for each source to avoid duplicates. A new entry is stored locally only when the native action receives a valid input.

1. Enable **Accept previews from Shortcuts** in the native app under Alert setup → Shortcuts.
2. In Shortcuts, create a separate test shortcut with a Text action containing the single sample line below. Pass that text to **Add to A-Worthy Inbox**. This exercises the real import path and creates one local test entry. Dismiss it after checking.

       com.xingin.discover|AW2|小红书|AW2||AW2|Someone saved your post.

3. For a live trial, if your Shortcuts version offers a compatible notification trigger and fields, make a separate [personal automation](https://support.apple.com/guide/shortcuts/add-automations-apdfbdbd7123/ios) for Rednote only. Select the installed Rednote app. Set it to run immediately if you want unattended imports. If your iOS version does not expose the notification trigger or these fields, the manual test will still work but it cannot forward actual alerts on its own. Feed **Add to A-Worthy Inbox** a single text value composed of the four notification variables, separated by the literal characters shown below. Use the bundle identifier of the app and keep the separators around empty fields.

       [App’s Bundle Identifier]|AW2|[Title]|AW2|[Subtitle]|AW2|[Body]

4. A real incoming alert can now produce both a native and Scriptable banner. Confirm the new banner, preview text and tap behaviour before expanding this test to Telegram, WhatsApp, Messages, Mail, Facebook, Instagram, ChatGPT and Claude. Never include Scriptable or A-Worthy Inbox as a source. Leave Calendar alone.
5. To stop testing, disable the separate trial automation and turn off **Accept previews from Shortcuts**. The original setup remains available. Test banners can be removed with **Clear test alerts**.

The native inbox starts empty. It does not migrate Scriptable history. Regular entries expire after seven days. Saved items and unresolved follow-ups persist across updates with the same identifier until you unsave or dismiss them. Previews are excluded from backups. Read and saved states apply only to this inbox.

## Open the source app from an entry

The **Open Rednote** button uses [Rednote’s home link](https://pages.xiaohongshu.com/activity/deeplink). Install Rednote first. Facebook and Instagram use their home links, which may open in Safari. For the other six sources, create a shortcut for each app you want to open. Add one **Open App** action with the correct app selected, then name the shortcut exactly **AW WhatsApp**, **AW Telegram**, **AW Messages**, **AW Mail**, **AW ChatGPT** or **AW Claude**. These shortcuts launch apps. They do not forward notifications.

## Reinstall and verify

Use Xcode Run again for a fresh build. Alternatively, after selecting the Personal Team in the project, **Install on iPhone Air.command** builds, verifies signing, prints the actual app and widget expiry dates and tries to install on a single paired Air. It uses the signing team configured in Xcode. It stops if it cannot identify a unique connected Air. The helper cannot renew an account, change Developer Mode, grant trust or guarantee that Apple will issue a fresh seven-day profile before the current one expires.

The Mac tests run with **Tests/run.sh**. They use synthetic data in temporary folders, create notification requests without sending them, and try an unsigned iOS build only when the iPhoneOS SDK is available. **Tests/render.sh** renders sample layouts on macOS. The resulting PNGs in Previews are Mac renders of the SwiftUI views. They do not establish iPhone delivery or demonstrate iOS system banners.

Launch the paired Debug app with `AW_INBOX_AUTO_RENEW=1` to select the 24-hour fallback, or `0` for the 48-hour manual reminder. This flag only changes reminder timing. The Mac manages renewal independently. A successful automatic renewal sets the paired flag when it refreshes the reminder.
