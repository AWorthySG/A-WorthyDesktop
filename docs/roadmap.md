# Implementation roadmap

The local review build implements the five phases below. It includes the native app, widget extension, assets produced from the local brand archive, and the per-target backup and restore flow. Interactive checks involving the live desktop or widget gallery remain approval steps. [System audit](system-audit.md)

| Phase | Deliverables | Exit criteria |
| --- | --- | --- |
| **0. Audit and design** | Read-only collector and tests, completed MacBook audit, architecture proposal and roadmap. The existing A-Worthy Education design system provides the visual reference. | Record the device report privately. Select the deployment target and first test matrix. Identify which desktop artwork requires review, design or sourcing. |
| **1. Native preview and recovery core** | Swift package for the theme manifest, dry-run plans, capability checks and recovery journal. SwiftUI gallery with light and dark previews, Nunito and apply and restore views driven by test adapters. | Verify the desktop token mapping against the A-Worthy component references. Use temporary test data to demonstrate backup, failed apply, restart recovery and restore. Preview and tests perform zero Mac settings writes. |
| **2. Reversible wallpapers and folder icons** | Public AppKit adapters for static wallpaper and user-selected local folders. Per-target backups, conflicts and restore status in the app. | Prove that each adapter restores its supported state on the audited build, using an isolated account and disposable targets. Cover cancellation, partial failure, restart and unavailable targets. |
| **3. Desktop surfaces** | A-Worthy status item, searchable launcher with branded app icons, WidgetKit widgets and an opt-in Baby A-Worthling companion after reviewing the existing sprite atlas. | Verify theme switching and restore, keyboard navigation, widget rendering modes, Reduce Motion, click-through, Energy Impact and placement across supported displays, Spaces and full-screen apps. |
| **4. Dock, packaging and recovery rehearsal** | Guided native Dock settings and a branded Dock-style launcher layout. Evaluate optional pinned-item automation. Document installation, permissions, recovery and removal. | Rehearse restore end to end. Verify protections, clean installation and removal. If distributing, verify the signed and notarised build with Gatekeeper. |

Any automated Dock change needs a separate compatibility and restore test on the exact OS build. `dockutil` is an Apache-2.0 candidate for pinned items. Its published OS matrix is evidence to check against the audit, and a Dock restart requires prior approval. Guided native settings remain available when automation cannot be verified. [dockutil](https://github.com/kcrawford/dockutil)

## Initial test matrix

| Environment | First checks |
| --- | --- |
| SwiftPM on the local Mac and macOS CI | Manifest validation, theme selection, dry-run plans and recovery against temporary files. Include interruption after a write but before journal completion, repeated recovery and external edits. |
| Xcode-equipped Apple silicon runner | Build the app and widget extension. Exercise both themes, keyboard navigation, focus and VoiceOver labels. Check app-group entitlements on a signed build. |
| Audited MacBook, built-in display, isolated test account | Apply and restore on one active Space. Verify static wallpaper, a disposable folder with its default icon, app-managed preferences, widget behaviour and mascot motion. Use the exact device build from the private report. |
| Added coverage after the first round trips | Test an external display, reconnect and sleep/wake, additional Spaces, full-screen apps, custom folder icons and other OS builds separately. Qualify each additional integration before enabling it. |

## Verification process

- **Audit collector.** Run `/bin/bash tests/audit-macos-tests.sh` to verify platform detection and report output with mocked macOS probes. Run the collector on the MacBook to confirm output and system command availability.
- **Restore failures.** Exercise missing assets, permissions, disk write failures, targets moved or deleted outside the app, and removal after a verified restore.
- **Design review.** Compare approved light and dark fixtures for typography, contrast, text scaling and focus. Check Reduce Motion and widget rendering on the audited build before broadening compatibility claims.
- **Git.** Review each phase in a pull request. Track build, dependency licences, test results and recovery instructions with the code. Keep personal reports, backups and private artwork outside Git.

## Approval before MacBook changes

Obtain approval before any privileged or disruptive step, including installing full Xcode on the MacBook, requesting wider permissions, reloading the Dock, turning on launch at login or testing changes against the user’s live desktop. Name the exact action, scope, expected disruption and restore method when requesting approval. Verify backups for every affected target before the first write. Use disposable targets for early integration tests.

## Release 0.2.0

Adds a global launcher shortcut (Carbon hot key, no Accessibility permission), folder, document and website shortcuts, Teaching, Marking and Personal work modes, a read-only Today agenda from EventKit in the top bar, menu bar panel and a second widget, and an open-at-login option through `SMAppService`. The launcher opens on the active Space. A guided step covers **Show wallpaper on all Spaces**. Each new setting is stored with the existing feature preferences and returns to off on restore.

Verify on the audited Mac before relying on it:
- `kAELaunchedAsLogInItem` detection, which keeps the manager window closed at login, when the app is registered with `SMAppService.mainApp`.
- That a wallpaper applied with Show on all Spaces turned on reaches every Space, and that restore returns all of them.
- Calendar access under the hardened runtime when built with `AWORTHY_SIGN_IDENTITY`. The script adds `com.apple.security.personal-information.calendars`. Confirm that Reminders works with that entitlement too.
