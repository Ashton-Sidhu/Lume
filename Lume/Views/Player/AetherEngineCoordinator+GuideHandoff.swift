//
//  AetherEngineCoordinator+GuideHandoff.swift
//  Lume
//
//  Handing a playing guide preview over to the full-screen player.
//

#if !os(visionOS)

    import AVFoundation
    import LumeAetherBridge

    extension AetherEngineCoordinator {
        var canHandOffGuidePlayback: Bool {
            guard hasStartedPlayback, !reportedFailure, lastPhase == .playing,
                  let source = session?.pictureInPictureSource
            else { return false }
            switch source {
            case let .player(layer): return layer.isReadyForDisplay
            case let .sampleBuffer(layer): return layer.isReadyForDisplay
            }
        }

        func takeOverGuidePlayback() {
            guard isEmbedded, let session else { return }
            isEmbedded = false
            isMuted = false
            attachLoadedSession(session)
            publishMedia()
            onTime?(session.currentTime, 0)
            PlaybackQoE.shared.beginStartup(engine: .aetherEngine, isLive: true, liveContainer: currentMedia?.liveContainerChoice)
            if hasStartedPlayback { PlaybackQoE.shared.noteFirstFrame() }
        }
    }

#endif
