//
//  AetherEngineEngineView+Failures.swift
//  Lume
//
//  What the AetherEngine host does when a stream fails to start or drops:
//  the ended-playlist look on first open, the container switch after a
//  reconnect loop, and handing a failed start to the host. Kept out of the
//  main file, which is at its length cap.
//

import OSLog
import SwiftUI

#if !os(visionOS)
    extension AetherEngineEngineView {
        /// Opens `media`. On first open a switchable channel gets one look at its
        /// HLS playlist (`LiveContainerPreflight`): an ended one plays as a
        /// finite clip. The container itself is the host's choice
        /// (`LiveContainerMemory`, `LiveContainerRetry`). A zap skips the look.
        func openMedia(_ media: PlayableMedia, preflight: Bool) {
            formatPreflight?.cancel()
            switchedContainer = false
            returnedToHostMedia = false
            triedContainers = []
            coordinator.prefersNativeLiveHLS = false
            coordinator.playsFiniteLiveHLS = false
            setStartupTimeout()
            guard preflight, media.liveContainer != nil else {
                coordinator.configure(media: media)
                return
            }
            coordinator.isBuffering = true
            formatPreflight = Task {
                let startup = await LiveContainerPreflight.startup(for: media)
                guard !Task.isCancelled else { return }
                formatPreflight = nil
                if let startup, startup.playsFiniteHLS {
                    Logger.player.info("Provider marked HLS complete → playing this channel as a finite clip")
                    coordinator.prefersNativeLiveHLS = true
                    coordinator.playsFiniteLiveHLS = true
                    coordinator.startupTimeout = AetherEngineCoordinator.quickStartupTimeout
                }
                coordinator.configure(media: startup?.media ?? media)
            }
        }

        func setStartupTimeout() {
            coordinator.startupTimeout = usesQuickStartupTimeout
                ? AetherEngineCoordinator.quickStartupTimeout
                : AetherEngineCoordinator.defaultStartupTimeout
        }

        /// Aether left the URL the host handed it (a finite clip, or the other
        /// container after a reconnect loop) and that start failed: go back to
        /// the host's URL once before reporting anything, since the host's own
        /// retry reasons about its URL, not this one.
        func returnToHostMedia() -> Bool {
            // Switchable channels only: a Stalker reload on a refreshed URL also
            // differs from `media`, and its old URL has expired.
            guard !returnedToHostMedia, let hostContainer = media.liveContainer,
                  !triedContainers.contains(hostContainer),
                  let current = coordinator.currentMedia, current.url != media.url
            else { return false }
            returnedToHostMedia = true
            Logger.player.info("Aether's own container choice did not start → playing the channel as the host opened it")
            coordinator.playsFiniteLiveHLS = false
            coordinator.prefersNativeLiveHLS = false
            setStartupTimeout()
            coordinator.configure(media: media)
            return true
        }

        /// A live source that keeps reconnecting moves to its other container,
        /// once per channel, unless that one already failed here. The channel
        /// remembers the new container once it plays.
        func switchContainerAfterReconnectLoop() -> Bool {
            guard !switchedContainer, !coordinator.playsFiniteLiveHLS,
                  let current = coordinator.currentMedia, let container = current.liveContainer,
                  let channel = current.liveChannelKey
            else { return false }
            noteTried(container)
            let next = container.other
            guard !triedContainers.contains(next) else { return false }
            switchedContainer = true
            LiveContainerMemory.shared.propose(next, for: channel)
            Logger.player.info("Live source keeps reconnecting → switching this channel to \(next.label, privacy: .public)")
            // Replaced in place, like a zap: a stop would re-sync HDMI twice.
            setStartupTimeout()
            coordinator.configure(media: current.inLiveContainer(next))
            return true
        }

        /// Mid-stream drop: bounded backoff, then give up loudly.
        func reconnect(after failure: AetherEngineFailure) {
            if failure == .liveReconnectLoop {
                reconnector.cancel()
                urlRefresh?.cancel()
                if switchContainerAfterReconnectLoop() { return }
                noteCurrentContainerTried()
                coordinator.tearDown()
                reportUnavailableFormat()
                return
            }
            let showsFailure = reconnector.reconnect(
                after: failure,
                engine: "AetherEngine",
                refreshStreamURL: refreshStreamURL,
                holdURLRefresh: { urlRefresh = $0 },
                reload: { coordinator.reload(replacingURL: $0) }
            )
            if showsFailure { showFailure() }
        }

        /// The stream never started: the host's next try (the other container,
        /// the next engine), or the failure overlay.
        func reportFailure(_ failure: AetherEngineFailure) {
            guard !loadFailed else { return }
            noteCurrentContainerTried()
            if returnToHostMedia() { return }
            if failure.handsOffStartupFailure(
                engine: "AetherEngine",
                reportsStartupFailure: reportsStartupFailure,
                hasStartedPlayback: coordinator.hasStartedPlayback
            ) {
                onPlaybackFailed?()
                return
            }
            showFailure()
        }

        /// `container` failed for this channel here: neither Aether's own
        /// choices nor the host's retry go back to it.
        func noteTried(_ container: LiveContainer) {
            triedContainers.insert(container)
            onLiveContainerTried?(container)
        }

        func noteCurrentContainerTried() {
            if let container = coordinator.currentMedia?.liveContainer {
                noteTried(container)
            }
        }

        func reportUnavailableFormat() {
            if reportsStartupFailure, let onPlaybackFailed {
                onPlaybackFailed()
            } else {
                showFailure()
            }
        }

        func showFailure() {
            withAnimation(.easeInOut(duration: 0.25)) { loadFailed = true }
        }
    }
#endif
