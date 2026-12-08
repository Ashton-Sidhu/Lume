//
//  LiveContainer.swift
//  Lume
//
//  The two interchangeable containers an Xtream panel serves a live channel
//  in, and everything that decides between them: which channels may switch
//  (`LiveContainerSwitch`), which container each channel last proved it plays
//  (`LiveContainerMemory`), the one retry a player host spends on the other
//  container before the next engine (`LiveContainerRetry`), and Aether's
//  pre-load look at the channel's HLS (`LiveContainerPreflight`).
//

import Foundation

nonisolated enum LiveContainer: String, Codable, CaseIterable {
    case hls
    case mpegTS

    /// The container a live URL's filename names; `nil` for any other URL.
    init?(url: URL) {
        switch url.pathExtension.lowercased() {
        case StreamFormat.m3u8.rawValue: self = .hls
        case StreamFormat.tsStream.rawValue: self = .mpegTS
        default: return nil
        }
    }

    var streamFormat: StreamFormat {
        switch self {
        case .hls: .m3u8
        case .mpegTS: .tsStream
        }
    }

    var other: LiveContainer {
        self == .hls ? .mpegTS : .hls
    }

    /// Short, stable name for logs and the diagnostic export.
    var label: String {
        self == .hls ? "hls" : "ts"
    }
}

/// A live channel that plays in either container. Set only where both URLs
/// reach the same channel on the same account: an Xtream login whose account
/// allows both, or an m3u entry that is that account's own `/live/` URL.
nonisolated struct LiveContainerSwitch: Hashable, Codable {
    /// The playlist the channel belongs to; with the channel's id it keys
    /// `LiveContainerMemory`.
    let playlistID: UUID

    /// `url` in `container`: only the filename's extension changes, so escaped
    /// credentials and any query survive.
    static func url(_ url: URL, in container: LiveContainer) -> URL {
        guard LiveContainer(url: url) != container else { return url }
        return url.deletingPathExtension().appendingPathExtension(container.streamFormat.rawValue)
    }

    /// The channel's id in a switchable live URL (`/live/{user}/{password}/{id}.ext`),
    /// the same in both containers and never a credential.
    static func channelID(of url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
    }
}

/// One channel of one playlist: what `LiveContainerMemory` remembers a
/// container for. Channels of one provider differ (one plays HLS, the next
/// refuses its segments), so the memory is never per playlist.
nonisolated struct LiveChannelKey: Hashable {
    let playlistID: UUID
    let channelID: String
}

/// A switchable live channel and the container it's opening in, as the player
/// hands it to `PlaybackQoE`.
nonisolated struct LiveContainerChoice: Hashable {
    let channel: LiveChannelKey
    let container: LiveContainer
}

/// Which container each channel last proved it plays, kept for `lifetime`.
/// Learned in two steps: a failed start or a reconnect loop *proposes* the
/// other container, and the proposal is kept only once
/// that container shows a first frame (`confirm`), so an outage never becomes
/// a week-long preference. Device-local `UserDefaults`, never synced: it
/// describes this device's route to the provider as much as the provider.
nonisolated struct LiveContainerMemory {
    static let shared = LiveContainerMemory(defaults: .standard)

    /// Long enough that a provider whose HLS is broken costs one failed start a
    /// week, short enough that a fixed provider gets its preferred container back.
    static let lifetime: TimeInterval = 7 * 24 * 60 * 60

    static let keyPrefix = "live.container."
    private static let pendingKey = "live.containerProposal"

    let defaults: UserDefaults

    func container(for channel: LiveChannelKey, now: Date = .now) -> LiveContainer? {
        guard let entry = defaults.dictionary(forKey: Self.key(channel)),
              let raw = entry["container"] as? String,
              let container = LiveContainer(rawValue: raw),
              let learned = entry["learnedAt"] as? Date,
              now.timeIntervalSince(learned) < Self.lifetime
        else { return nil }
        return container
    }

    /// Written at a playback boundary (a first frame), never mid-stream.
    func remember(_ container: LiveContainer, for channel: LiveChannelKey, now: Date = .now) {
        defaults.set(["container": container.rawValue, "learnedAt": now], forKey: Self.key(channel))
    }

    /// `container` is about to be tried on `channel` because the other one
    /// failed; it's remembered only if it plays. One proposal at a time: the
    /// player opens one channel at a time.
    func propose(_ container: LiveContainer, for channel: LiveChannelKey) {
        defaults.set(
            ["playlist": channel.playlistID.uuidString, "channel": channel.channelID, "container": container.rawValue],
            forKey: Self.pendingKey
        )
    }

    /// `choice` showed its first frame: keeps the matching proposal.
    func confirm(_ choice: LiveContainerChoice, now: Date = .now) {
        guard let pending = defaults.dictionary(forKey: Self.pendingKey),
              pending["playlist"] as? String == choice.channel.playlistID.uuidString,
              pending["channel"] as? String == choice.channel.channelID,
              pending["container"] as? String == choice.container.rawValue
        else { return }
        defaults.removeObject(forKey: Self.pendingKey)
        remember(choice.container, for: choice.channel, now: now)
    }

    func forget(playlistID: UUID) {
        let prefix = Self.keyPrefix + playlistID.uuidString
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            defaults.removeObject(forKey: key)
        }
        if defaults.dictionary(forKey: Self.pendingKey)?["playlist"] as? String == playlistID.uuidString {
            defaults.removeObject(forKey: Self.pendingKey)
        }
    }

    private static func key(_ channel: LiveChannelKey) -> String {
        keyPrefix + channel.playlistID.uuidString + "." + channel.channelID
    }
}

/// The one container retry a player host spends on a stream before moving to
/// its next engine. A provider that refuses one container refuses it on every
/// engine, so the other container comes first; once per stream, so a stream
/// that is simply down costs one extra quick timeout, not one per engine.
/// Containers an engine already gave up on in place (Aether's own switch after
/// a reconnect loop) count as tried, so the retry never goes back to them.
nonisolated struct LiveContainerRetry: Equatable {
    private var mediaID: String?
    private var container: LiveContainer?
    private var tried: Set<LiveContainer> = []

    /// Bumped by every retry; part of the host's engine identity, so the
    /// engine is rebuilt on the new URL rather than zapping in place.
    private(set) var generation = 0

    /// What the host hands `engine`: the retried container once this stream
    /// has switched. AVPlayer always gets HLS, since it can't open a live
    /// MPEG-TS stream over HTTP.
    func media(_ media: PlayableMedia, on engine: PlayerEngineKind) -> PlayableMedia {
        guard media.liveContainerSwitch != nil else { return media }
        if engine == .avPlayer { return media.inLiveContainer(.hls) }
        guard mediaID == media.id, let container else { return media }
        return media.inLiveContainer(container)
    }

    /// An engine gave up on `container` for `media` without the host's retry.
    /// Doesn't change what the host hands the engine.
    mutating func noteTried(_ container: LiveContainer, for media: PlayableMedia) {
        if mediaID != media.id {
            mediaID = media.id
            self.container = nil
            tried = []
        }
        tried.insert(container)
    }

    /// Whether a failed start of the host's `media` on `engine` is retried on
    /// the other container before the next engine. `media` is the host's own
    /// stream, before `media(_:on:)` applies.
    func canRetry(_ media: PlayableMedia, on engine: PlayerEngineKind) -> Bool {
        guard media.liveContainerSwitch != nil, engine != .avPlayer,
              let current = self.media(media, on: engine).liveContainer
        else { return false }
        guard mediaID == media.id else { return true }
        return container == nil && !tried.contains(current.other)
    }

    /// Switches `media` to its other container and proposes that container
    /// for the channel. Returns the new container, `nil` when there's no retry.
    mutating func retry(
        _ media: PlayableMedia,
        on engine: PlayerEngineKind,
        memory: LiveContainerMemory = .shared
    ) -> LiveContainer? {
        guard canRetry(media, on: engine), let current = self.media(media, on: engine).liveContainer else { return nil }
        let next = current.other
        if mediaID != media.id { tried = [] }
        mediaID = media.id
        container = next
        tried.formUnion([current, next])
        generation += 1
        if let channel = media.liveChannelKey {
            memory.propose(next, for: channel)
        }
        return next
    }
}

/// AetherEngine's look before loading a switchable channel: whether its HLS
/// playlist has ended, so the channel plays as a finite clip. Reads playlists
/// only, never a segment. Choosing the container is not its job:
/// `LiveContainerMemory` and the host's `LiveContainerRetry` do that for every
/// engine.
nonisolated enum LiveContainerPreflight {
    struct Startup {
        let media: PlayableMedia
        let playsFiniteHLS: Bool
    }

    /// The finite HLS clip to play instead of `media`; `nil` when `media` isn't
    /// switchable or its HLS playlist hasn't ended, which plays `media` as it is.
    static func startup(for media: PlayableMedia) async -> Startup? {
        guard media.liveContainer != nil else { return nil }
        let hls = media.inLiveContainer(.hls)
        guard await LiveHLSPreflight.hasEnded(at: hls.url) else { return nil }
        return Startup(media: hls, playsFiniteHLS: true)
    }
}

extension PlayableMedia {
    /// The container this switchable channel is about to play in; `nil` for
    /// anything that can't switch.
    nonisolated var liveContainer: LiveContainer? {
        liveContainerSwitch == nil ? nil : LiveContainer(url: url)
    }

    /// The channel `LiveContainerMemory` keys this switchable stream by.
    nonisolated var liveChannelKey: LiveChannelKey? {
        guard let liveContainerSwitch, LiveContainer(url: url) != nil else { return nil }
        return LiveChannelKey(playlistID: liveContainerSwitch.playlistID, channelID: LiveContainerSwitch.channelID(of: url))
    }

    /// This channel and the container it's opening in, for `PlaybackQoE`.
    nonisolated var liveContainerChoice: LiveContainerChoice? {
        guard let liveChannelKey, let liveContainer else { return nil }
        return LiveContainerChoice(channel: liveChannelKey, container: liveContainer)
    }

    /// This channel in `container`; unchanged when it can't switch.
    nonisolated func inLiveContainer(_ container: LiveContainer) -> PlayableMedia {
        guard liveContainerSwitch != nil, LiveContainer(url: url) != nil else { return self }
        return replacingURL(LiveContainerSwitch.url(url, in: container))
    }
}
