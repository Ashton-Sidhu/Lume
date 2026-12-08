//
//  LiveStreamURLResolver.swift
//  Lume
//
//  The single answer to "which URL does this live channel play at". Play and
//  Record both go through it, so a recording server is handed exactly the URL
//  the player would open — same container choice, same `allowed_output_formats`
//  fallback, same m3u rewrite.
//

import Foundation

nonisolated enum LiveStreamURLResolver {
    /// The URL Play opens for `stream`. For a Stalker portal this is the
    /// deferred `lumestalker://` placeholder: the real URL comes from
    /// `create_link` at tap time and expires, so it is never built here. Callers
    /// that hand the URL to something other than the player check
    /// `needsTapTimeResolution(_:)` first.
    ///
    /// On an automatic container, a switchable channel opens in the container
    /// it last proved it plays (`LiveContainerMemory`), so Record
    /// hands a recording server the same container the player would open.
    static func playbackURL(
        for stream: LiveStream,
        playlist: Playlist,
        client: XtreamClient = XtreamClient(),
        memory: LiveContainerMemory = .shared
    ) -> URL? {
        if playlist.sourceType == .stalker {
            guard let cmd = stream.directURL else { return nil }
            return StalkerLink.placeholder(type: .itv, cmd: cmd)
        }
        // WebDAV and the media servers deliberately take this direct-URL
        // path too, though none of those playlist kinds has live channels
        // to reach it with.
        // An m3u channel plays at the URL the playlist listed; the chosen
        // container rewrites it only when the provider used one of the two
        // interchangeable live endpoints. Xtream URLs are built with it.
        let directURL = stream.directURL.flatMap(URL.init(string:)).map(playlist.streamFormat.applied(to:))
        guard let url = directURL ?? client.buildLiveStreamURL(for: stream, playlist: playlist) else { return nil }
        guard playlist.streamFormat == .automatic,
              let containerSwitch = containerSwitch(for: url, stream: stream, playlist: playlist, client: client),
              let remembered = memory.container(for: LiveChannelKey(
                  playlistID: containerSwitch.playlistID, channelID: LiveContainerSwitch.channelID(of: url)
              ))
        else { return url }
        return LiveContainerSwitch.url(url, in: remembered)
    }

    /// Whether `url` may switch between HLS and MPEG-TS. Only where both
    /// containers reach the same channel on the same account: an Xtream URL
    /// built from an account that allows both, or an m3u entry that is its
    /// `get.php` account's own `/live/` URL. Other direct URLs can have
    /// unrelated endpoints or signed paths, so they play as listed.
    static func containerSwitch(
        for url: URL, stream: LiveStream, playlist: Playlist, client: XtreamClient
    ) -> LiveContainerSwitch? {
        switch playlist.sourceType {
        case .xtream:
            guard stream.directURL == nil,
                  let formats = playlist.allowedOutputFormats,
                  LiveContainer.allCases.allSatisfy({ formats.contains($0.streamFormat.rawValue) }),
                  LiveContainer.allCases.contains(where: {
                      url == client.buildLiveStreamURL(for: stream, playlist: playlist, format: $0.streamFormat)
                  })
            else { return nil }
        case .m3u:
            guard isAccountLiveURL(url, playlistURL: playlist.serverURL) else { return nil }
        case .stalker, .webdav, .jellyfin, .emby, .plex, .silo:
            return nil
        }
        return LiveContainerSwitch(playlistID: playlist.id)
    }

    /// `url` is `/live/{user}/{password}/{id}.(m3u8|ts)` on the host and port
    /// of the Xtream account behind the m3u `get.php` link `playlistURL`.
    static func isAccountLiveURL(_ url: URL, playlistURL: String) -> Bool {
        guard LiveContainer(url: url) != nil,
              let account = M3UClient.xtreamCredentials(in: playlistURL),
              let base = URLComponents(string: account.baseURL),
              let live = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = live.host, host.caseInsensitiveCompare(base.host ?? "") == .orderedSame,
              effectivePort(of: live) == effectivePort(of: base)
        else { return false }
        let path = live.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        return path.count == 4 && path[0] == "live" && path[1] == account.username && path[2] == account.password
    }

    private static func effectivePort(of components: URLComponents) -> Int? {
        components.port ?? (components.scheme?.lowercased() == "https" ? 443 : 80)
    }

    /// Whether `url` is a placeholder that must go through `create_link`
    /// (`StalkerStreamResolver`) before anything can open it.
    static func needsTapTimeResolution(_ url: URL) -> Bool {
        StalkerLink.isPlaceholder(url)
    }
}
