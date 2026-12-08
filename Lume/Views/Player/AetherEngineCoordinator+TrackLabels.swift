//
//  AetherEngineCoordinator+TrackLabels.swift
//  Lume
//
//  Track names for the pickers, and the audio codec report.
//

#if !os(visionOS)

    import LumeAetherBridge
    import OSLog

    extension AetherEngineCoordinator {
        func trackLabel(_ track: LumeAetherTrack, fallback: String) -> String {
            if !track.name.isEmpty {
                return track.name
            }
            if let language = track.language, !language.isEmpty {
                return TrackLanguageMatcher.displayName(for: language)
            }
            return fallback
        }

        /// Hands the tracks' codecs to `onAudioCodecs` and logs them, once per
        /// set: a Cast receiver plays only some of them.
        func reportAudioCodecs(_ tracks: [LumeAetherTrack]) {
            let codecs = tracks.map { "\($0.codec) \($0.channels)ch \($0.sampleRate)Hz" }.joined(separator: " | ")
            guard codecs != loggedAudioCodecs else { return }
            loggedAudioCodecs = codecs
            onAudioCodecs?(tracks.map(\.codec))
            Logger.player.notice("AetherEngine audio tracks: \(codecs, privacy: .public)")
        }
    }

#endif
