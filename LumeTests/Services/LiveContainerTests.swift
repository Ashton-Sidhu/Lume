import Foundation
@testable import Lume
import Testing

/// The HLS ⇄ MPEG-TS decision: what a channel remembers, and the one retry a
/// player host spends on the other container before its next engine.
struct LiveContainerTests {
    private let playlistID = UUID()

    private var channelOne: LiveChannelKey {
        LiveChannelKey(playlistID: playlistID, channelID: "1")
    }

    private func memory() -> LiveContainerMemory {
        LiveContainerMemory(defaults: UserDefaults(suiteName: "LiveContainerTests-\(UUID().uuidString)")!)
    }

    private func channel(_ url: String, id: String = "live-p-live-1", switchable: Bool = true) -> PlayableMedia {
        PlayableMedia(
            id: id,
            url: URL(string: url)!,
            title: "News",
            subtitle: nil,
            posterURL: nil,
            kind: .live,
            startTime: 0,
            contentRef: .live("p-live-1"),
            liveContainerSwitch: switchable ? LiveContainerSwitch(playlistID: playlistID) : nil
        )
    }

    // MARK: - Container

    @Test func `a live URL names its container`() throws {
        #expect(try LiveContainer(url: #require(URL(string: "http://x/live/u/p/1.m3u8"))) == .hls)
        #expect(try LiveContainer(url: #require(URL(string: "http://x/live/u/p/1.TS"))) == .mpegTS)
        #expect(try LiveContainer(url: #require(URL(string: "http://x/live/u/p/1"))) == nil)
        #expect(try LiveContainer(url: #require(URL(string: "http://x/movie/u/p/1.mkv"))) == nil)
    }

    @Test func `a channel that can't switch keeps its URL`() {
        let media = channel("http://x/live/u/p/1.ts", switchable: false)
        #expect(media.liveContainer == nil)
        #expect(media.inLiveContainer(.hls).url == media.url)
    }

    @Test func `a channel is keyed by its id, never its credentials`() {
        let media = channel("http://x/live/user/secret/1.m3u8")
        #expect(media.liveChannelKey == channelOne)
        #expect(media.liveContainerChoice == LiveContainerChoice(channel: channelOne, container: .hls))
        #expect(channel("http://x/live/u/p/1.ts", switchable: false).liveChannelKey == nil)
    }

    // MARK: - Memory

    @Test func `memory returns what it learned until it expires`() {
        let memory = memory()
        let learned = Date(timeIntervalSince1970: 1_000_000)
        memory.remember(.mpegTS, for: channelOne, now: learned)
        #expect(memory.container(for: channelOne, now: learned.addingTimeInterval(60)) == .mpegTS)
        #expect(memory.container(for: channelOne, now: learned.addingTimeInterval(LiveContainerMemory.lifetime)) == nil)
    }

    @Test func `memory is per channel`() {
        let memory = memory()
        memory.remember(.mpegTS, for: channelOne)
        #expect(memory.container(for: LiveChannelKey(playlistID: playlistID, channelID: "2")) == nil)
        #expect(memory.container(for: LiveChannelKey(playlistID: UUID(), channelID: "1")) == nil)
    }

    @Test func `a proposal is kept only once its container plays`() {
        let memory = memory()
        memory.propose(.mpegTS, for: channelOne)
        #expect(memory.container(for: channelOne) == nil)

        memory.confirm(LiveContainerChoice(channel: channelOne, container: .hls))
        memory.confirm(LiveContainerChoice(channel: LiveChannelKey(playlistID: playlistID, channelID: "2"), container: .mpegTS))
        #expect(memory.container(for: channelOne) == nil)

        memory.confirm(LiveContainerChoice(channel: channelOne, container: .mpegTS))
        #expect(memory.container(for: channelOne) == .mpegTS)
    }

    @Test func `memory forgets a deleted playlist`() {
        let memory = memory()
        let other = LiveChannelKey(playlistID: UUID(), channelID: "1")
        memory.remember(.hls, for: channelOne)
        memory.remember(.hls, for: LiveChannelKey(playlistID: playlistID, channelID: "2"))
        memory.remember(.hls, for: other)
        memory.propose(.mpegTS, for: channelOne)
        memory.forget(playlistID: playlistID)
        #expect(memory.container(for: channelOne) == nil)
        #expect(memory.container(for: LiveChannelKey(playlistID: playlistID, channelID: "2")) == nil)
        #expect(memory.container(for: other) == .hls)
        memory.confirm(LiveContainerChoice(channel: channelOne, container: .mpegTS))
        #expect(memory.container(for: channelOne) == nil)
    }

    // MARK: - Retry

    @Test func `a failed start retries the other container once and proposes it`() {
        let memory = memory()
        var retry = LiveContainerRetry()
        let media = channel("http://x/live/u/p/1.m3u8")

        #expect(retry.canRetry(media, on: .aetherEngine))
        #expect(retry.retry(media, on: .aetherEngine, memory: memory) == .mpegTS)
        #expect(retry.generation == 1)
        #expect(retry.media(media, on: .aetherEngine).url.absoluteString == "http://x/live/u/p/1.ts")
        #expect(memory.container(for: channelOne) == nil)
        memory.confirm(LiveContainerChoice(channel: channelOne, container: .mpegTS))
        #expect(memory.container(for: channelOne) == .mpegTS)

        #expect(!retry.canRetry(media, on: .ksPlayer))
        #expect(retry.retry(media, on: .ksPlayer, memory: memory) == nil)
        #expect(retry.media(media, on: .ksPlayer).url.absoluteString == "http://x/live/u/p/1.ts")
    }

    @Test func `a container the engine already gave up on is never retried`() {
        var retry = LiveContainerRetry()
        let media = channel("http://x/live/u/p/1.ts")
        // Aether switched to HLS in place after a reconnect loop, and HLS failed.
        retry.noteTried(.mpegTS, for: media)
        retry.noteTried(.hls, for: media)
        #expect(retry.generation == 0)
        #expect(retry.media(media, on: .aetherEngine) == media)
        #expect(!retry.canRetry(media, on: .aetherEngine))

        // Only the current container failed: the other one is still worth a try.
        var fresh = LiveContainerRetry()
        fresh.noteTried(.mpegTS, for: media)
        #expect(fresh.canRetry(media, on: .aetherEngine))
    }

    @Test func `the next channel gets its own retry`() {
        var retry = LiveContainerRetry()
        let first = channel("http://x/live/u/p/1.ts")
        let second = channel("http://x/live/u/p/2.ts", id: "live-p-live-2")
        _ = retry.retry(first, on: .ksPlayer, memory: memory())
        #expect(retry.media(second, on: .ksPlayer) == second)
        #expect(retry.canRetry(second, on: .ksPlayer))
    }

    @Test func `AVPlayer always gets HLS and spends no retry`() {
        let retry = LiveContainerRetry()
        let media = channel("http://x/live/u/p/1.ts")
        #expect(retry.media(media, on: .avPlayer).url.absoluteString == "http://x/live/u/p/1.m3u8")
        #expect(!retry.canRetry(media, on: .avPlayer))
    }

    @Test func `a channel that can't switch has no retry`() {
        var retry = LiveContainerRetry()
        let media = channel("http://x/live/u/p/1.ts", switchable: false)
        #expect(!retry.canRetry(media, on: .aetherEngine))
        #expect(retry.retry(media, on: .aetherEngine, memory: memory()) == nil)
        #expect(retry.media(media, on: .avPlayer) == media)
    }

    // MARK: - Preflight

    @Test func `a channel that can't switch gets no preflight`() async {
        let media = channel("http://127.0.0.1:9/live/u/p/1.m3u8", switchable: false)
        #expect(await LiveContainerPreflight.startup(for: media) == nil)
    }

    @Test func `an unreachable provider plays the channel as the host chose`() async {
        // Port 9 (discard) refuses the connection at once.
        let media = channel("http://127.0.0.1:9/live/u/p/1.ts")
        #expect(await LiveContainerPreflight.startup(for: media) == nil)
    }

    // MARK: - Ended HLS playlists

    @Test func `an ended playlist is recognised`() {
        #expect(LiveHLSPreflight.hasEndList("#EXTM3U\n#EXTINF:6,\na.ts\n#EXT-X-ENDLIST\n"))
        #expect(!LiveHLSPreflight.hasEndList("#EXTM3U\n#EXTINF:6,\na.ts\n"))
    }

    @Test func `the first media entry resolves against the playlist`() throws {
        let base = try #require(URL(string: "http://x/live/u/p/1.m3u8"))
        #expect(try LiveHLSPreflight.firstMediaEntry(in: "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nhi/index.m3u8\n", relativeTo: base)
            == .variant(#require(URL(string: "http://x/live/u/p/hi/index.m3u8"))))
        #expect(try LiveHLSPreflight.firstMediaEntry(in: "#EXTM3U\n#EXTINF:6,\nseg1.ts\n", relativeTo: base)
            == .segment(#require(URL(string: "http://x/live/u/p/seg1.ts"))))
        #expect(LiveHLSPreflight.firstMediaEntry(in: "not a playlist", relativeTo: base) == nil)
    }
}
