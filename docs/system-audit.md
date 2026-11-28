# Phase 0 system audit

## Current findings

| Area | Status |
| --- | --- |
| GitHub repository | `AWorthySG/A-WorthyDesktop` is public. Its `main` branch started with a README and no application code. |
| Execution environment | The available Codex workspace is Linux x86-64. The target MacBook is outside this session’s execution environment. |
| MacBook compatibility | macOS version and build, hardware, displays, development tools, existing customisation software and protection status are pending collection on the MacBook. |
| System changes | This phase has made zero changes to the MacBook. The collector reads system information and prints to standard output. |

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

Known-tool detection is limited to named tools and checked locations. If a relevant utility is installed elsewhere or via another mechanism, include its name and active function with the report. Preference values from this audit are informational. Each future write requires a separate, complete rollback snapshot for its exact surface.

Use the report to select the deployment target, test hardware, and coexistence requirements before starting native application implementation. If any protection status is unclear or any existing software owns a proposed setting, resolve it during preflight before testing changes on that surface.
