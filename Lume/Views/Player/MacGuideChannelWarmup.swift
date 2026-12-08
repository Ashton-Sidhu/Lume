#if os(macOS)
    import Foundation
    import Observation

    /// One muted AetherEngine session across all Mac guide windows.
    @MainActor @Observable
    final class MacGuideChannelWarmup {
        static let shared = MacGuideChannelWarmup()

        private struct Selection: Equatable {
            let guide: UUID
            let channel: PlayableMedia.ContentRef
            /// The channel's URL in one fixed container: a container learned
            /// while warming (`LiveContainerMemory`) changes the URL the
            /// player resolves on click, not the channel.
            let url: URL

            init(guide: UUID, media: PlayableMedia) {
                self.guide = guide
                channel = media.contentRef
                url = media.inLiveContainer(.hls).url
            }
        }

        private var selection: Selection?
        private var coordinator: AetherEngineCoordinator?
        private var task: Task<Void, Never>?
        private let holdOwner = "mac-guide-warmup"

        func coordinator(for guide: UUID) -> AetherEngineCoordinator? {
            selection?.guide == guide ? coordinator : nil
        }

        func hover(_ media: PlayableMedia, in guide: UUID) {
            let candidate = Selection(guide: guide, media: media)
            guard candidate != selection else { return }
            stop()
            guard canWarm(media) else { return }
            selection = candidate
            task = Task { [weak self] in
                try? await Task.sleep(for: GuidePreviewPolicy.settleDuration)
                guard let self, !Task.isCancelled, selection == candidate, canWarm(media) else { return }

                let startup = await LiveContainerPreflight.startup(for: media)
                guard !Task.isCancelled, selection == candidate, canWarm(media) else { return }
                start(startup?.media ?? media, playsFiniteHLS: startup?.playsFiniteHLS ?? false, for: candidate)

                // One hover can only hold the provider slot briefly.
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled, selection == candidate else { return }
                stop()
            }
        }

        func leave(_ channel: String, in guide: UUID) {
            guard selection?.guide == guide, selection?.channel == .live(channel) else { return }
            stop()
        }

        func leaveGuide(_ guide: UUID) {
            guard selection?.guide == guide else { return }
            stop()
        }

        func take(for media: PlayableMedia) -> PreviewPlayerHandle? {
            guard let selection, selection.channel == media.contentRef,
                  selection.url == media.inLiveContainer(.hls).url, canWarm(media),
                  let coordinator, coordinator.canHandOffGuidePlayback,
                  let resolved = coordinator.currentMedia
            else {
                stop()
                return nil
            }
            let handle = PreviewPlayerHandle()
            handle.register(media: media, resolved: resolved, coordinator: .aether(coordinator))
            handle.markStarted()
            handle.handOffToFullScreen()
            clear()
            return handle
        }

        func stop() {
            coordinator?.tearDown()
            clear()
        }

        private func clear() {
            task?.cancel()
            task = nil
            selection = nil
            coordinator = nil
            PlaybackSurfaceHold.set(false, owner: holdOwner)
        }

        private func start(_ media: PlayableMedia, playsFiniteHLS: Bool, for candidate: Selection) {
            let coordinator = AetherEngineCoordinator()
            coordinator.isEmbedded = true
            coordinator.isMuted = true
            coordinator.playsFiniteLiveHLS = playsFiniteHLS
            coordinator.prefersNativeLiveHLS = playsFiniteHLS
            let release: (AetherEngineFailure) -> Void = { [weak self, weak coordinator] _ in
                Task { @MainActor in
                    guard let self, let coordinator,
                          self.selection == candidate, self.coordinator === coordinator
                    else { return }
                    self.stop()
                }
            }
            coordinator.onPlaybackFailure = release
            coordinator.onStalled = release
            PlaybackSurfaceHold.set(true, owner: holdOwner)
            self.coordinator = coordinator
            coordinator.configure(media: media)
        }

        private func canWarm(_ media: PlayableMedia) -> Bool {
            guard media.isLive, let scheme = media.url.scheme, ["http", "https"].contains(scheme.lowercased()),
                  MacPlayerWindowRouter.shared.canWarmGuideChannel,
                  !ScreenOccupancy.shared.isScreenBusy,
                  !CastService.shared.isAirPlayActive,
                  ExternalPlayback.target(for: media) == nil
            else { return false }
            let defaults = UserDefaults.standard
            let priority = PlayerEnginePriority.resolve(
                priorityRaw: defaults.string(forKey: PlayerSettings.enginePriorityKey) ?? "",
                legacyEngineRaw: defaults.string(forKey: PlayerSettings.engineKey) ?? PlayerEngineKind.defaultValue.rawValue
            )
            return PlayerEnginePriority.playable(priority, for: media).first == .aetherEngine
        }
    }
#endif
