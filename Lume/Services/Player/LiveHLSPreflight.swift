import Foundation

/// Whether a live channel's HLS playlist has ended (`#EXT-X-ENDLIST`), within
/// one small time budget: a provider that marks it complete is serving a clip,
/// which AetherEngine plays as one (`LiveContainerPreflight`).
///
/// Reads the playlist, and the first variant's playlist behind a master, but
/// never a segment: a segment request opens a media connection, which a
/// one-connection account may still count against the engine's own a moment
/// later, and it costs every first open a round trip. Whether the provider
/// actually serves a container is decided by playing it: a refused start is the
/// host's `LiveContainerRetry`, and the channel remembers what played
/// (`LiveContainerMemory`).
nonisolated enum LiveHLSPreflight {
    static let budget: Duration = .seconds(3)

    static func hasEnded(at url: URL) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask { await readMediaPlaylist(at: url)?.hasEndList ?? false }
            group.addTask {
                try? await Task.sleep(for: budget)
                return false
            }
            let result = await group.next() ?? false
            group.cancelAll()
            return result
        }
    }

    private static func readMediaPlaylist(at url: URL) async -> Playlist? {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        do {
            guard let first = try await readPlaylist(at: url, session: session) else { return nil }
            switch first.entry {
            case .segment:
                return first
            case let .variant(url):
                guard let variant = try await readPlaylist(at: url, session: session),
                      case .segment = variant.entry
                else { return nil }
                return variant
            }
        } catch {
            return nil
        }
    }

    private struct Playlist {
        let entry: Entry
        let hasEndList: Bool
    }

    private static func readPlaylist(at url: URL, session: URLSession) async throws -> Playlist? {
        let (bytes, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode),
              let baseURL = http.url
        else { return nil }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count == 64 * 1024 { return nil }
        }
        guard let text = String(data: data, encoding: .utf8),
              let entry = firstMediaEntry(in: text, relativeTo: baseURL)
        else { return nil }
        return Playlist(entry: entry, hasEndList: hasEndList(text))
    }

    static func hasEndList(_ playlist: String) -> Bool {
        playlist.split(whereSeparator: \.isNewline).contains {
            $0.trimmingCharacters(in: .whitespaces) == "#EXT-X-ENDLIST"
        }
    }

    enum Entry: Equatable {
        case variant(URL)
        case segment(URL)
    }

    static func firstMediaEntry(in playlist: String, relativeTo baseURL: URL) -> Entry? {
        let lines = playlist.split(whereSeparator: \.isNewline)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "#EXTM3U" else { return nil }
        var hasVariantTag = false
        var hasSegmentTag = false
        for rawLine in lines.dropFirst() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                hasVariantTag = true
            } else if line.hasPrefix("#EXTINF:") {
                hasSegmentTag = true
            } else if !line.isEmpty, !line.hasPrefix("#"), hasVariantTag || hasSegmentTag {
                guard let url = URL(string: line, relativeTo: baseURL)?.absoluteURL,
                      ["https", "http"].contains(url.scheme?.lowercased() ?? "")
                else { return nil }
                return hasVariantTag ? .variant(url) : .segment(url)
            }
        }
        return nil
    }
}
