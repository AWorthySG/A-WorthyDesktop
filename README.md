# A-Worthy Desktop

A macOS theme pack and native companion app for a personal MacBook, based on the A-Worthy Education design system. Phase 0 covers the completed MacBook audit and the design for building, testing and restoring each desktop surface. The companion app and theme pack are planned.

## Phase 0

1. [System audit](docs/system-audit.md) records the development baseline and shows how to rerun the collector.
2. [Architecture proposal](docs/architecture.md) maps each surface to macOS capabilities and defines the backup and restore model.
3. [Implementation roadmap](docs/roadmap.md) defines the phases, verification criteria and approval points.

Run the collector from a checkout on the target MacBook with `/bin/bash scripts/audit-macos.sh`. It prints a report to the terminal. Keep the report and the supplied brand archive outside this public repository.
