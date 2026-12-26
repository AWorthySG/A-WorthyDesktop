import DesktopPresentation
import SwiftUI

struct InboxRenewalView: View {
    @ObservedObject var controller: InboxRenewalController
    let design: ThemeStyle

    var body: some View {
        if controller.isConfigured {
            StickerCard(design: design) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        if let image = MascotImageCache.shared.image(controller.bell) {
                            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                                .frame(width: 38, height: 38).accessibilityHidden(true)
                        }
                        Text("A-Worthy Inbox · iPhone Air")
                            .font(DesktopTypography.font(16, weight: 800))
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Toggle("Auto-renew", isOn: Binding(get: { controller.enabled }, set: controller.setEnabled))
                            .toggleStyle(.checkbox)
                            .font(DesktopTypography.font(14, weight: 750))
                            .disabled(controller.busy)
                    }
                    if controller.enabled && !controller.installing {
                        if controller.background {
                            Label("Runs in the background even after you quit Desktop", systemImage: "checkmark.circle.fill")
                                .font(DesktopTypography.font(13, weight: 750))
                        } else {
                            HStack {
                                Text(controller.serviceError ? "Check Background Items in System Settings." : "Desktop must stay open.")
                                Spacer()
                                Button("Enable background renewal") { controller.refreshService(install: true) }
                                    .buttonStyle(StickerButton(design: design))
                            }.font(DesktopTypography.font(13, weight: 750))
                        }
                    }
                    Toggle("Also show a pop-up for urgent renewal problems", isOn: $controller.urgentAlerts)
                        .font(DesktopTypography.font(13, weight: 700))
                    Text("Renewal starts 48 hours before expiry. Keep your Mac signed in and your iPhone nearby on Wi-Fi or USB.")
                        .font(DesktopTypography.font(13))
                        .foregroundStyle(design.color("text-sec"))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            if let expiry = controller.expiry {
                                Text("Expiry · \(expiry.formatted(date: .abbreviated, time: .shortened))")
                                    .font(DesktopTypography.font(15, weight: 800))
                            }
                            if !controller.status.isEmpty {
                                Text(controller.status)
                                    .font(DesktopTypography.font(13, weight: 650))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if controller.enabled, let next = controller.nextCheck {
                                Text("Next check \(next.formatted(date: .abbreviated, time: .shortened))")
                                    .font(DesktopTypography.font(13, weight: 750))
                            }
                            if let lastCheck = controller.lastCheck {
                                Text("Last checked \(lastCheck.formatted(date: .abbreviated, time: .shortened))")
                                    .font(DesktopTypography.font(12))
                                    .foregroundStyle(design.color("text-sec"))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if controller.busy {
                            ProgressView("Checking…").controlSize(.small).progressViewStyle(.circular)
                        } else {
                            Button("Check now", systemImage: "arrow.clockwise", action: controller.checkNow)
                                .buttonStyle(StickerButton(design: design))
                                .disabled(!controller.enabled)
                                .help("Check the expiry and try to renew if 48 hours or less remain.")
                        }
                    }
                    .padding(12)
                    .background(design.color("bg-muted"), in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }
}
