#if os(macOS)
    import SwiftUI

    extension EPGGridScroller {
        func handleMacChannelHover(_ row: EPGChannelRow, _ hovering: Bool) {
            let warmup = MacGuideChannelWarmup.shared
            guard hovering else {
                warmup.leave(row.stream.id, in: warmupGuideID)
                return
            }
            guard warmupScenePhase == .active, let media = preview.media(row.stream) else { return }
            warmup.hover(media, in: warmupGuideID)
        }
    }

    extension View {
        func macChannelWarmup(_ guide: UUID) -> some View {
            modifier(MacChannelWarmupHost(guide: guide))
        }
    }

    private struct MacChannelWarmupHost: ViewModifier {
        let guide: UUID
        @Environment(\.scenePhase) private var scenePhase
        private let warmup = MacGuideChannelWarmup.shared

        func body(content: Content) -> some View {
            content
                .background(alignment: .bottomTrailing) {
                    if let coordinator = warmup.coordinator(for: guide) {
                        MacWarmVideoSurface(coordinator: coordinator)
                            .frame(width: 2, height: 2)
                            .accessibilityHidden(true)
                            .allowsHitTesting(false)
                    }
                }
                .onDisappear { warmup.leaveGuide(guide) }
                .onChange(of: scenePhase == .active && !ScreenOccupancy.shared.isScreenBusy) { _, allowed in
                    if !allowed { warmup.leaveGuide(guide) }
                }
        }
    }

    private struct MacWarmVideoSurface: View {
        @ObservedObject var coordinator: AetherEngineCoordinator

        var body: some View {
            AetherEngineVideoSurface(videoView: coordinator.videoView)
        }
    }
#endif
