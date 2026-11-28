# Implementation roadmap

The current milestone is Phase 0. Native application implementation starts after the MacBook audit establishes the compatibility and security baseline.

| Phase | Deliverables | Exit criteria |
| --- | --- | --- |
| **0. Audit and design** | Read-only collector, system audit, architecture proposal and roadmap. Review the supplied A-Worthy design system and identify desktop artwork gaps. | Collect the MacBook report. Record its macOS build, hardware, security protections, dev tools, relevant customisation tools and any owner-approved requirements. Choose the deployment target and first test matrix. |
| **1. Native preview and recovery core** | Swift package for the theme manifest, dry-run plans, capability checks and a durable recovery journal. SwiftUI gallery, light and dark preview, Nunito integration, and apply and restore views driven by test adapters. | Verify tokens and controls against the supplied visual reference. Demonstrate backup, failed apply, restart recovery and restore using temporary test data. Preview and tests perform zero Mac settings writes. |
| **2. Reversible wallpapers and folder icons** | Static wallpaper and selected-folder adapters with public AppKit APIs. Per-target backups, conflict detection and restore reports. | Verify a complete round trip on the audited macOS build in an isolated test account with disposable targets. Confirm restore after cancellation, partial failure, restart and unavailable targets. |
| **3. Desktop surfaces** | A-Worthy status item, searchable launcher with branded app icons, WidgetKit widgets, and opt-in Baby A-Worthling once the approved artwork is available. | Verify theme changes and restoration, keyboard navigation, widget rendering modes, Reduce Motion, click-through, Energy Impact, multiple displays, Spaces and full-screen behaviour. |
| **4. Dock, packaging and recovery rehearsal** | Guided native Dock settings and an A-Worthy Dock-style launcher. Evaluate optional pinned-item automation on the audited build. Document installation, permission prompts, recovery and removal. | Capture the baseline and rehearse restore end to end. Verify protections, clean installation and removal. If distributing, verify the signed and notarised build with Gatekeeper. |

Any automated Dock change needs a separate compatibility and restore test on the exact OS build. `dockutil` is an Apache-2.0 candidate for pinned items. Its published OS matrix is evidence to check against the audit, and a Dock restart requires prior approval. Guided native settings remain available when automation cannot be verified. [dockutil](https://github.com/kcrawford/dockutil)

## Verification

- **Audit collector.** Run `/bin/bash tests/audit-macos-tests.sh` to verify platform detection and report output with mocked macOS probes. Run on the MacBook to confirm output and availability of its system commands.
- **Theme core.** Unit-test manifest validation, asset path handling, appearance resolution, apply planning, baseline snapshots, rollback ordering and restore conflicts. Simulate interrupted and repeated commands, missing assets, permission failures and disk write failures.
- **Native integrations.** Build the app and widget extension with Xcode on macOS. Run disposable-folder and desktop integration tests with a saved baseline. Cover reboot recovery, disconnected and reconnected displays, existing folder icons, Spaces, settings changed outside the app and uninstall after restore.
- **Design and accessibility.** Compare approved visual fixtures in light and dark modes. Verify typography, contrast, text scaling, keyboard focus, VoiceOver labels, Reduce Motion and widget render modes. Run UI tests and smoke tests on the audited macOS build before broadening compatibility claims.
- **Git.** Review each phase in a pull request and keep build, licence, test and recovery notes with the code. Use macOS CI for native builds and unit tests once the project exists. Keep reports, backups and private artwork outside Git.

## Approval before MacBook changes

The read-only audit can run immediately. Obtain approval before any privileged or disruptive step, including installing development tools on the MacBook, requesting wider permissions, reloading the Dock, turning on launch at login or testing changes against the user's live desktop. Name the exact action, scope, expected disruption and restore method when requesting approval. Take a verified surface backup before the first write. Conduct early integration tests with approved disposable targets.
