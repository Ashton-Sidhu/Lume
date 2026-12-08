//
//  TVLiveTVSettingsPane.swift
//  Lume
//
//  The tvOS Live TV settings pane: the Live TV tab's layout (Guide / List)
//  and Guide Preview, whether Favorites and Recently Watched lead the rails,
//  then the recording server — a drill-in SettingsView
//  swaps in place, like Player's Engines — the recordings library and whether
//  the Live TV rail lists it. Channel Surfing stays under Player: it is how
//  the player reads the remote, not how the tab looks.
//

#if os(tvOS)

    import SwiftUI

    struct TVLiveTVSettingsPane: View {
        /// Owned by SettingsView, which clears it on Menu or when a rail
        /// category is activated, like its other drill-ins.
        @Binding var showingRecordingServer: Bool
        /// SettingsView's handle on its drill-in rows, so Menu from the
        /// Recording Server pane lands back on its row.
        let drillInFocus: FocusState<TVSettingsDrillIn?>.Binding

        @AppStorage(LiveTVLayoutMode.storageKey)
        private var layoutModeRaw = LiveTVLayoutMode.defaultMode.rawValue
        @AppStorage(PlayerSettings.tvGuidePreviewModeKey)
        private var guidePreviewModeRaw = PlayerSettings.tvGuidePreviewModeDefault.rawValue
        @AppStorage(PlayerSettings.tvGuidePreviewSoundKey)
        private var guidePreviewSound = PlayerSettings.tvGuidePreviewSoundDefault
        @AppStorage(LiveTVRailSettings.showsFavoritesKey)
        private var showsFavorites = LiveTVRailSettings.showsFavoritesDefault
        @AppStorage(LiveTVRailSettings.showsRecentlyWatchedKey)
        private var showsRecentlyWatched = LiveTVRailSettings.showsRecentlyWatchedDefault
        @AppStorage(RecordingServerSetup.showsRecordingsInLiveTVRailKey)
        private var showsRecordingsInRail = RecordingServerSetup.showsRecordingsInLiveTVRailDefault
        @State private var configService = RecordingServerConfigService.shared
        @State private var store = RecordingServerStore.shared
        @State private var showingRecordings = false
        @FocusState private var focus: Row?

        private enum Row: Hashable {
            case layout, guidePreview, guidePreviewSound, favorites, recentlyWatched, recordingServer, recordings, rail
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 28) {
                layoutSection
                categoriesSection
                recordingSection
            }
            // Entry from the rail lands on the first row, not the one
            // nearest the rail row it came from.
            .defaultFocus($focus, .layout, priority: .userInitiated)
            .fullScreenCover(isPresented: $showingRecordings) {
                recordingsLibrary
            }
        }

        // MARK: - Layout

        private var layoutSection: some View {
            VStack(alignment: .leading, spacing: 8) {
                TVSettingsSectionLabel("Layout")

                TVOptionCycleRow(
                    title: "Live TV Layout",
                    valueLabel: LiveTVLayoutMode(storedValue: layoutModeRaw).displayName
                ) {
                    layoutModeRaw = PlayerOptionCycle.next(layoutModeRaw, in: LiveTVLayoutMode.self)
                }
                .focused($focus, equals: .layout)

                footer("How the Live TV tab shows channels: Guide lays them out on a programme timeline, List as a plain channel list.")

                TVOptionCycleRow(
                    title: "Guide Preview",
                    valueLabel: GuidePreviewMode(storedValue: guidePreviewModeRaw).displayName
                ) {
                    guidePreviewModeRaw = PlayerOptionCycle.next(guidePreviewModeRaw, in: GuidePreviewMode.self)
                }
                .focused($focus, equals: .guidePreview)

                if GuidePreviewMode(storedValue: guidePreviewModeRaw).playsVideo {
                    TVOptionToggleRow(title: "Preview Sound", isOn: $guidePreviewSound)
                        .focused($focus, equals: .guidePreviewSound)
                }

                // swiftlint:disable:next line_length
                footer("Small and Large play the focused channel, muted unless Preview Sound is on, and use a provider connection while you browse. Info Only shows it without video; Off gives the Guide the full height.")
            }
        }

        // MARK: - Categories

        private var categoriesSection: some View {
            VStack(alignment: .leading, spacing: 8) {
                TVSettingsSectionLabel("Categories")

                TVOptionToggleRow(title: "Favorites", isOn: $showsFavorites)
                    .focused($focus, equals: .favorites)

                TVOptionToggleRow(title: "Recently Watched", isOn: $showsRecentlyWatched)
                    .focused($focus, equals: .recentlyWatched)

                footer("Shows these collections above your categories in Live TV.")
            }
        }

        // MARK: - Recording

        private var recordingSection: some View {
            VStack(alignment: .leading, spacing: 8) {
                TVSettingsSectionLabel("Recordings")

                recordingServerRow
                    .focused($focus, equals: .recordingServer)
                    .focused(drillInFocus, equals: .recordingServer)

                if store.isPaired {
                    recordingsRow
                        .focused($focus, equals: .recordings)

                    TVOptionToggleRow(title: "Show in Live TV Sidebar", isOn: $showsRecordingsInRail)
                        .focused($focus, equals: .rail)

                    footer("Lists Recordings in the Live TV sidebar, below Favorites and Recently Watched.")
                }
            }
        }

        private var recordingServerRow: some View {
            Button {
                showingRecordingServer = true
            } label: {
                HStack(spacing: 16) {
                    Text("Recording Server")
                    Spacer(minLength: 0)
                    recordingServerValue
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(TVSettingsRowButtonStyle())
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
                HStack(spacing: 16) {
                    Text("Recordings")
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(TVSettingsRowButtonStyle())
        }

        /// The library full screen: focus lands on its first card (or holds
        /// in place when it is empty), Menu dismisses it, and focus returns to
        /// the Recordings row.
        private var recordingsLibrary: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("Recordings")
                    .font(.system(size: TVSettingsMetrics.titleFontSize, weight: .bold))
                    .padding(.horizontal, TVRecordingsMetrics.bandInset)
                TVRecordingsView(holdsFocusWhenEmpty: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.top, 40)
            .tvSettingsBackground()
        }

        private func footer(_ text: LocalizedStringKey) -> some View {
            Text(text)
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
                .padding(.horizontal, TVSettingsMetrics.rowHPadding)
                .padding(.top, 6)
        }
    }

#endif
