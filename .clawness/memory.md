# Project lessons (Clawness memory)
<!-- Clawness retrieves from this file each prompt: `## Always` entries are
     injected every turn (keep to 3), `## Lessons` entries only when they match
     the prompt. Tell Claude "remember this: ..." or append a bullet yourself
     (one line, <=120 chars, newest at the bottom). Only lessons that would cost
     real rework if forgotten belong here — not a session log. See ENF-MEM-001. -->

## Always

## Lessons
- SwiftUI `@State` won't compile with Command Line Tools only (macro plugin missing); use @StateObject. TopBarPresentation.swift
- Never lay out a hosting view inside DesktopFeaturesController.init: it runs during @StateObject setup and aborts.
- Logo art lives in gitignored private-assets/theme (logo-mark, logo-watermark); package-app.sh uses it by default.
- Check UI without screen recording: AWorthyDesktop --render-preview <dir> <out.png> light|dark "<Page>" (DesktopMain).
- QuickLookPreview.dismantleNSView: never call QLPreviewView.close() — QL assertion aborts the app; set previewItem = nil.
- features.json keeps settings under "current" (e.g. current.launcherHotkey); top-level keys are ignored.
