//
//  FullScreenPlayerView+LiveContainer.swift
//  Lume
//
//  The player host's half of the HLS ⇄ MPEG-TS choice. The channel arrives in
//  the container it last proved it plays (`LiveContainerMemory`); a failed
//  start retries it once in the other container on the same engine, before
//  the next engine, since a provider that refuses a container refuses it on
//  every engine (`LiveContainerRetry`). A container an engine already gave up
//  on in place is never retried.
//

import OSLog
import SwiftUI

extension FullScreenPlayerView {
    /// Whether a failed start retries the channel in its other live container
    /// before anything else. Never during an AirPlay override, whose AVPlayer
    /// plays HLS only.
    var hasLiveContainerRetry: Bool {
        guard let media = displayMedia else { return false }
        return liveContainerRetry.canRetry(media, on: engine)
    }

    /// Whether an engine gives up on a slow start early, because something is
    /// left to try after it.
    var usesQuickStartupTimeout: Bool {
        hasFallbackEngine || hasLiveContainerRetry
    }

    /// The engine view's identity: a new engine attempt or a container retry
    /// rebuilds it on the new URL, while a channel change keeps it and zaps in
    /// place.
    var engineMount: String {
        "\(engineAttempt)-\(liveContainerRetry.generation)"
    }

    /// An engine gave up on `container` for the current channel by itself.
    func noteLiveContainerTried(_ container: LiveContainer) {
        guard let media = displayMedia else { return }
        liveContainerRetry.noteTried(container, for: media)
    }

    /// Spends the channel's container retry on the engine that just failed.
    /// `false` when it has none left, which moves on to the next engine.
    func retryInOtherLiveContainer() -> Bool {
        let failed = engine
        guard let media = displayMedia, let container = liveContainerRetry.retry(media, on: failed) else { return false }
        PlaybackQoE.shared.noteContainerRetry(to: container)
        Logger.player.log(
            "engine \(failed.rawValue, privacy: .public) could not start the channel; retrying it as \(container.label, privacy: .public)"
        )
        return true
    }
}
