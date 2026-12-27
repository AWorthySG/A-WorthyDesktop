import DesktopFeatures
import DesktopPresentation
import SwiftUI

struct WorkspacePage: View {
    @ObservedObject var controller: DesktopFeaturesController
    let design: ThemeStyle
    let demo: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !demo {
                WorkspaceEssentials(controller: controller, design: design)
                StickerCard(design: design) { SmartLauncherControls(controller: controller) }
                StickerCard(design: design) { ClassroomControls() }
                WindowProjectsCard()
                ConfigurationCard(design: design)
            }
            StickerCard(design: design) {
                VStack(alignment: .leading, spacing: 12) {
                    CardTitle(title: "Launcher commands", symbol: "command", design: design, mascot: "mascot-search")
                    Text("Type > in the launcher to browse actions. Choose one with the arrow keys and press Return.")
                    ForEach(["Show yesterday’s Claude outputs", "Open today’s economics worksheets",
                             "Start teaching for 90 minutes", "Arrange windows side by side", "Find duplicate downloads"],
                            id: \.self) { phrase in
                        Label(phrase, systemImage: "chevron.right")
                            .font(DesktopTypography.font(14, weight: 750))
                    }
                    if !demo {
                        Button("Open launcher", action: controller.showLauncher)
                            .buttonStyle(StickerButton(design: design, primary: true))
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(DesktopTypography.font(14, weight: 650))
        .foregroundStyle(design.color("text"))
    }
}
