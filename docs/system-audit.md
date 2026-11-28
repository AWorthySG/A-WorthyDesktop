# Phase 0 system audit

## Development baseline

| Area | Status |
| --- | --- |
| Collection | The collector ran successfully on the target MacBook under the active desktop account. Keep the device report and its preference values outside this public repository. |
| Initial target | Use Apple silicon (`arm64`) and macOS 27.2 as the provisional deployment floor. Run the first interactive tests on the exact audited build and the built-in display. |
| Development tools | The selected Command Line Tools contain Swift and the macOS SDK. The SwiftPM packaging script compiles the app and widget with that toolchain, and the test script runs the core and integration fixtures. [Apple Command Line Tools](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools) |
| System changes | The collector reads system information and prints to standard output. This phase made no system settings changes. |

## Collect the MacBook baseline

Run the [audit script](../scripts/audit-macos.sh) in Terminal on the MacBook while signed in to the account that will use A-Worthy Desktop. If you download the script to Downloads, run:

```sh
/bin/bash "$HOME/Downloads/audit-macos.sh"
```

From a Git checkout on the MacBook, run:

```sh
/bin/bash scripts/audit-macos.sh
```

Review the report and share it privately. The script uses built-in macOS tools. It performs no installations, network requests, privileged actions or settings writes. Each command is optional when its output is unavailable. The report excludes serial numbers, account names, personal paths, wallpaper filenames, Dock item names and a full app inventory.

| Check | What it determines |
| --- | --- |
| macOS version and build | API availability and the first supported test version |
| Hardware and process architecture, Mac model, chip and memory | Apple silicon or Intel support, Rosetta detection and a baseline for companion performance |
| Display count and resolution where available | Wallpaper and window placement tests |
| SIP and Gatekeeper | The protections in effect before any implementation or test |
| Xcode and Command Line Tools indicators | Whether native builds are available or tooling needs to be discussed |
| Known desktop tools | Potential conflicts with launchers, Dock tools, desktop companions and theming utilities |
| Scalar appearance and Dock preferences | A preflight view of explicitly stored preferences. Missing values can mean that macOS supplies its default. |

Known-tool detection is limited to named tools and checked locations. Check for utilities managing a surface before enabling changes to it. Missing preference values may be supplied by macOS, so confirm the effective setting before guiding a change. Each future write requires a separate, complete rollback snapshot for its exact surface.

Rerun the collector after a major OS or tooling change and before qualifying a new test machine. If a protection status is unclear or existing software manages a proposed setting, resolve it before testing changes on that surface.
