# A-Worthy Desktop

A native SwiftUI and AppKit theme manager for Apple silicon Macs on macOS 27.2 or later. It brings the A-Worthy Education design system to a themed launcher, menu bar panel, widgets and an animated desktop companion. **Restore original appearance** returns A-Worthy changes to their saved state and shows any manual restore steps.

## Review and build

Apple’s Command Line Tools with the macOS 27.2 SDK can compile the app and widget. The project uses system frameworks, SwiftPM and the OFL-licensed Nunito font. It has no third-party application runtime dependencies.

From this repository:

```sh
./scripts/test.sh
./scripts/import-brand.sh /path/to/A-Worthy-Design-System.zip private-assets/theme /path/to/baby-sprite.png
./scripts/package-app.sh
```

The private design archive and optional mascot atlas are local inputs. The importer generates wallpapers, folder icons and an application icon from the archive, and copies only the declared brand artwork. You can omit the mascot argument. To build without private artwork, omit the import step and use the in-app theme palette to review the layout. Keep the archive, private theme, signed personal build and audit report outside public Git.

The package opens in review mode. Explore the appearance, launcher and companion controls first. Wallpaper and folder changes require unlocking desktop controls and confirming the individual previews. Dock and native menu bar controls use guided steps in System Settings. Application icon overlays are scoped to the A-Worthy launcher.

## Documentation

- [MacBook audit and collector](docs/system-audit.md)
- [Architecture and restore design](docs/architecture.md)
- [Implementation roadmap and test matrix](docs/roadmap.md)
- [Review, packaging and acceptance](docs/review.md)
- [Nunito licence](Assets/Nunito/OFL.txt)
