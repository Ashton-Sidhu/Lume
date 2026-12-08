import Foundation
@testable import Lume
import Testing

/// Play and Record share one live-URL answer per source type, and Play still
/// opens exactly what it did before the extraction.
struct LiveStreamURLResolverTests {
    private let client = XtreamClient(configuration: XtreamClient.Configuration(
        serverURL: "http://example.com:8080",
        username: "user",
        password: "pass",
        timeout: 30
    ))

    private func xtream(format: PlaylistStreamFormat = .automatic, allowed: [String]? = nil) -> Playlist {
        let playlist = Playlist(name: "X", serverURL: "http://example.com:8080", username: "user", password: "pass")
        playlist.streamFormat = format
        playlist.allowedOutputFormats = allowed
        return playlist
    }

    private func stream(directURL: String? = nil) -> LiveStream {
        let stream = LiveStream(id: "p-live-42", streamId: 42, name: "News")
        stream.directURL = directURL
        return stream
    }

    @Test func `xtream builds an HLS live URL on automatic`() {
        let url = LiveStreamURLResolver.playbackURL(for: stream(), playlist: xtream(), client: client)
        #expect(url?.absoluteString == "http://example.com:8080/live/user/pass/42.m3u8")
    }

    @Test func `xtream honors the playlist container`() {
        let url = LiveStreamURLResolver.playbackURL(for: stream(), playlist: xtream(format: .mpegTS), client: client)
        #expect(url?.absoluteString == "http://example.com:8080/live/user/pass/42.ts")
    }

    @Test func `xtream honors allowed output formats on automatic`() {
        let url = LiveStreamURLResolver.playbackURL(for: stream(), playlist: xtream(allowed: ["ts"]), client: client)
        #expect(url?.absoluteString == "http://example.com:8080/live/user/pass/42.ts")
    }

    @Test func `m3u plays the listed URL rewritten to the chosen container`() {
        let playlist = Playlist(name: "M", m3uURL: "http://example.com/list.m3u")
        playlist.streamFormat = .mpegTS
        let url = LiveStreamURLResolver.playbackURL(
            for: stream(directURL: "http://cdn.example.com/live/u/p/7.m3u8"),
            playlist: playlist,
            client: client
        )
        #expect(url?.absoluteString == "http://cdn.example.com/live/u/p/7.ts")
    }

    @Test func `m3u leaves a non-xtream URL alone`() {
        let playlist = Playlist(name: "M", m3uURL: "http://example.com/list.m3u")
        playlist.streamFormat = .hls
        let url = LiveStreamURLResolver.playbackURL(
            for: stream(directURL: "http://cdn.example.com/channel/index"),
            playlist: playlist,
            client: client
        )
        #expect(url?.absoluteString == "http://cdn.example.com/channel/index")
    }

    @Test func `stalker yields a placeholder that needs tap-time resolution`() throws {
        let playlist = Playlist(name: "S", portalURL: "http://portal.example", macAddress: "00:1A:79:00:00:01")
        let url = try #require(LiveStreamURLResolver.playbackURL(
            for: stream(directURL: "ffmpeg http://portal.example/ch/1"),
            playlist: playlist,
            client: client
        ))
        #expect(LiveStreamURLResolver.needsTapTimeResolution(url))
        #expect(StalkerLink.decode(url)?.type == .itv)
        #expect(StalkerLink.decode(url)?.cmd == "ffmpeg http://portal.example/ch/1")
    }

    @Test func `stalker without a command has no URL`() {
        let playlist = Playlist(name: "S", portalURL: "http://portal.example", macAddress: "00:1A:79:00:00:01")
        #expect(LiveStreamURLResolver.playbackURL(for: stream(), playlist: playlist, client: client) == nil)
    }

    @Test func `media sources fall through to the direct URL`() {
        let webdav = Playlist(name: "W", webdavURL: "https://dav.example/media")
        let plex = Playlist(name: "P", plexURL: "http://plex.local:32400", accessToken: nil)
        let direct = stream(directURL: "https://dav.example/media/a.ts")
        #expect(LiveStreamURLResolver.playbackURL(for: direct, playlist: webdav, client: client)?.absoluteString
            == "https://dav.example/media/a.ts")
        #expect(LiveStreamURLResolver.playbackURL(for: direct, playlist: plex, client: client)?.absoluteString
            == "https://dav.example/media/a.ts")
    }

    @Test func `a built URL needs no tap-time resolution`() throws {
        let url = try #require(LiveStreamURLResolver.playbackURL(for: stream(), playlist: xtream(), client: client))
        #expect(!LiveStreamURLResolver.needsTapTimeResolution(url))
    }

    @Test func `play uses the resolver URL`() {
        let playlist = xtream(format: .mpegTS)
        let live = stream()
        let media = PlayableMedia.from(stream: live, playlist: playlist, client: client)
        #expect(media?.url == LiveStreamURLResolver.playbackURL(for: live, playlist: playlist, client: client))
        #expect(media?.kind == .live)
        #expect(media?.contentRef == .live("p-live-42"))
    }

    @Test func `an Xtream channel switches containers only when the account allows both`() throws {
        let playlist = xtream(allowed: ["m3u8", "ts"])
        let media = try #require(PlayableMedia.from(stream: stream(), playlist: playlist, client: client))
        #expect(media.liveContainerSwitch == LiveContainerSwitch(playlistID: playlist.id))
        #expect(media.liveContainer == .hls)
        #expect(media.inLiveContainer(.mpegTS).url.absoluteString == "http://example.com:8080/live/user/pass/42.ts")
        playlist.allowedOutputFormats = ["ts"]
        #expect(PlayableMedia.from(stream: stream(), playlist: playlist, client: client)?.liveContainerSwitch == nil)
        playlist.allowedOutputFormats = nil
        #expect(PlayableMedia.from(stream: stream(), playlist: playlist, client: client)?.liveContainerSwitch == nil)
    }

    @Test func `an explicit container still allows a switch`() throws {
        let playlist = xtream(format: .mpegTS, allowed: ["m3u8", "ts"])
        let media = try #require(PlayableMedia.from(stream: stream(), playlist: playlist, client: client))
        #expect(media.liveContainer == .mpegTS)
        #expect(media.liveContainerSwitch != nil)
    }

    @Test func `automatic opens the container the channel last proved it plays`() {
        let memory = scratchMemory()
        let playlist = xtream(allowed: ["m3u8", "ts"])
        memory.remember(.mpegTS, for: LiveChannelKey(playlistID: playlist.id, channelID: "42"))
        let url = LiveStreamURLResolver.playbackURL(for: stream(), playlist: playlist, client: client, memory: memory)
        #expect(url?.absoluteString == "http://example.com:8080/live/user/pass/42.ts")
    }

    @Test func `an explicit container ignores the remembered one`() {
        let memory = scratchMemory()
        let playlist = xtream(format: .hls, allowed: ["m3u8", "ts"])
        memory.remember(.mpegTS, for: LiveChannelKey(playlistID: playlist.id, channelID: "42"))
        let url = LiveStreamURLResolver.playbackURL(for: stream(), playlist: playlist, client: client, memory: memory)
        #expect(url?.absoluteString == "http://example.com:8080/live/user/pass/42.m3u8")
    }

    @Test func `a channel that can't switch ignores the remembered container`() {
        let memory = scratchMemory()
        let playlist = xtream(allowed: ["m3u8"])
        memory.remember(.mpegTS, for: LiveChannelKey(playlistID: playlist.id, channelID: "42"))
        let url = LiveStreamURLResolver.playbackURL(for: stream(), playlist: playlist, client: client, memory: memory)
        #expect(url?.absoluteString == "http://example.com:8080/live/user/pass/42.m3u8")
    }

    @Test func `an m3u entry on its get-php account switches containers`() throws {
        let playlist = Playlist(
            name: "M", m3uURL: "http://panel.example:8080/get.php?username=u&password=p&type=m3u_plus&output=ts"
        )
        let own = stream(directURL: "http://panel.example:8080/live/u/p/7.ts")
        let media = try #require(PlayableMedia.from(stream: own, playlist: playlist, client: client))
        #expect(media.liveContainerSwitch == LiveContainerSwitch(playlistID: playlist.id))
        #expect(media.inLiveContainer(.hls).url.absoluteString == "http://panel.example:8080/live/u/p/7.m3u8")
    }

    @Test func `other m3u URLs play as listed`() throws {
        let playlistURL = "http://panel.example:8080/get.php?username=u&password=p&type=m3u_plus"
        for listed in [
            "http://cdn.example.com:8080/live/u/p/7.ts", // another host
            "http://panel.example/live/u/p/7.ts", // another port
            "http://panel.example:8080/live/other/p/7.ts", // another account
            "http://panel.example:8080/u/p/7.ts", // short layout
            "http://panel.example:8080/live/u/p/7", // no container
            "http://panel.example:8080/movie/u/p/7.ts" // not live
        ] {
            let url = try #require(URL(string: listed))
            #expect(!LiveStreamURLResolver.isAccountLiveURL(url, playlistURL: playlistURL), "\(listed)")
        }
        #expect(try !LiveStreamURLResolver.isAccountLiveURL(
            #require(URL(string: "http://panel.example/live/u/p/7.ts")), playlistURL: "http://panel.example/list.m3u"
        ))
    }

    @Test func `an m3u account URL matches the default port and host case`() throws {
        #expect(try LiveStreamURLResolver.isAccountLiveURL(
            #require(URL(string: "http://PANEL.example:80/live/u/p/7.m3u8")),
            playlistURL: "http://panel.example/get.php?username=u&password=p"
        ))
    }

    @Test func `switching containers preserves escaped credentials and query`() throws {
        let url = try #require(URL(string: "https://example.com/live/user/pass%2Fword/42.ts?token=a%2Fb"))
        let alternate = LiveContainerSwitch.url(url, in: .hls)
        #expect(alternate.absoluteString == "https://example.com/live/user/pass%2Fword/42.m3u8?token=a%2Fb")
    }

    private func scratchMemory() -> LiveContainerMemory {
        LiveContainerMemory(defaults: UserDefaults(suiteName: "LiveStreamURLResolverTests-\(UUID().uuidString)")!)
    }
}
