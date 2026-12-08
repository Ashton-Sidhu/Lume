//
//  LiveTVSettingsView.swift
//  Lume
//
//  The iOS / macOS / visionOS Live TV page behind the root Live TV row: how
//  the Live TV tab lays out channels (Guide or List — the only place to switch
//  it), whether Favorites and Recently Watched lead the category rail, which
//  buttons the iPhone / iPad toolbar shows, and the recording server
//  with its recordings library. tvOS builds its own pane in
//  TVLiveTVSettingsPane.
//

#if !os(tvOS)

    import SwiftUI

    struct LiveTVSettingsView: View {
        @AppStorage(LiveTVLayoutMode.storageKey)
        private var layoutModeRaw = LiveTVLayoutMode.defaultMode.rawValue
        @AppStorage(LiveTVRailSettings.showsFavoritesKey)
        private var showsFavorites = LiveTVRailSettings.showsFavoritesDefault
        @AppStorage(LiveTVRailSettings.showsRecentlyWatchedKey)
        private var showsRecentlyWatched = LiveTVRailSettings.showsRecentlyWatchedDefault
        #if os(iOS)
            @AppStorage(LiveTVToolbarSettings.showsRecordingsKey)
            private var showsRecordingsInToolbar = LiveTVToolbarSettings.showsRecordingsDefault
            @AppStorage(LiveTVToolbarSettings.showsMultiViewKey)
            private var showsMultiViewInToolbar = LiveTVToolbarSettings.showsMultiViewDefault
        #endif
        @State private var configService = RecordingServerConfigService.shared
        @State private var store = RecordingServerStore.shared
        @State private var showingRecordings = false

        /// Resolved through `LiveTVLayoutMode(storedValue:)`, so a missing or
        /// unknown stored value reads as the platform default rather than
        /// leaving the picker without a selection.
        private var layoutMode: Binding<LiveTVLayoutMode> {
            Binding(
                get: { LiveTVLayoutMode(storedValue: layoutModeRaw) },
                set: { layoutModeRaw = $0.rawValue }
            )
        }

        var body: some View {
            List {
                Section {
                    Picker("Live TV Layout", selection: layoutMode) {
                        ForEach(LiveTVLayoutMode.allCases) { mode in
                            Label(mode.displayName, systemImage: mode.systemImage).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                } header: {
                    Text("Layout")
                } footer: {
                    Text("How the Live TV tab shows channels: Guide lays them out on a programme timeline, List as a plain channel list.")
                }

                Section {
                    Toggle(isOn: $showsFavorites) {
                        Label("Favorites", systemImage: "heart.fill")
                    }
                    Toggle(isOn: $showsRecentlyWatched) {
                        Label("Recently Watched", systemImage: "clock.arrow.circlepath")
                    }
                } header: {
                    Text("Categories")
                } footer: {
                    Text("Shows these collections above your categories in Live TV.")
                }

                #if os(iOS)
                    // macOS always shows both buttons; its toolbar has room.
                    Section {
                        Toggle(isOn: $showsRecordingsInToolbar) {
                            Label("Recordings", systemImage: "recordingtape")
                        }
                        Toggle(isOn: $showsMultiViewInToolbar) {
                            Label("Multi-View", systemImage: "rectangle.split.2x2")
                        }
                    } header: {
                        Text("Toolbar")
                    } footer: {
                        Text("Shows these buttons in the Live TV toolbar. Recordings appears once a recording server is paired.")
                    }
                #endif

                Section {
                    recordingServerRow
                    if store.isPaired {
                        recordingsRow
                    }
                } header: {
                    Text("Recordings")
                } footer: {
                    Text(RecordingServerSetup.intro)
                }
            }
            .platformNavigationTitle("Live TV")
            .recordingsLibrarySheet(isPresented: $showingRecordings)
        }

        // MARK: - Recording

        private var recordingServerRow: some View {
            NavigationLink {
                RecordingServerSettingsView()
            } label: {
                recordingServerLabel
            }
        }

        private var recordingServerLabel: some View {
            HStack {
                Label("Recording Server", systemImage: "record.circle")
                Spacer(minLength: 8)
                recordingServerValue
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }

        private var recordingServerValue: Text {
            if let server = configService.activeServer, !server.name.isEmpty {
                return Text(verbatim: server.name)
            }
            return Text("Not paired")
        }

        private var recordingsRow: some View {
            Button {
                showingRecordings = true
            } label: {
                HStack(spacing: 8) {
                    Label("Recordings", systemImage: "recordingtape")
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

#endif
