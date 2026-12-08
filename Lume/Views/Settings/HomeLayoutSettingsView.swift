#if !os(tvOS)

    import SwiftUI

    /// Home screen layout settings (iOS / macOS): switch each Home row on or off
    /// and drag to reorder them. Each row still only appears on Home when it has
    /// something to show. See `HomeLayoutSettings`.
    struct HomeLayoutSettingsView: View {
        /// "For You" is the opt-in recommendations row; its toggle writes the same
        /// flag that gates the recommendation recompute on Home.
        @AppStorage(RecommendationSettings.enabledKey) private var recommendationsEnabled = RecommendationSettings.enabledDefault
        @AppStorage(HomeLayoutSettings.sectionOrderKey) private var sectionOrderRaw = ""
        @AppStorage(HomeLayoutSettings.disabledSectionsKey) private var disabledSectionsRaw = ""
        @AppStorage(HomeLayoutSettings.enabledSectionsKey) private var enabledSectionsRaw = ""
        @AppStorage(HomeLayoutSettings.recentlyWatchedIncludesLiveTVKey)
        private var recentlyWatchedIncludesLiveTV = HomeLayoutSettings.recentlyWatchedIncludesLiveTVDefault

        private var sections: [HomeSection] {
            HomeLayoutSettings.resolve(orderRaw: sectionOrderRaw)
        }

        var body: some View {
            List {
                Section {
                    ForEach(sections) { section in
                        Toggle(isOn: enabledBinding(for: section)) {
                            rowLabel(for: section)
                        }
                    }
                    .onMove(perform: move)
                } header: {
                    Text("Sections")
                } footer: {
                    Text("Turn sections on or off and reorder them. Each appears on Home only when it has something to show. \"For You\" is built on-device from your library and what you watch.")
                }

                Section {
                    Toggle("Include Live TV Channels", isOn: $recentlyWatchedIncludesLiveTV)
                        .disabled(!HomeLayoutSettings.isEnabled(.recentlyWatched, disabledRaw: disabledSectionsRaw))
                } header: {
                    Text("Recently Watched")
                } footer: {
                    Text("Show channels you've watched alongside movies and series.")
                }
            }
            .platformNavigationTitle("Home")
            #if os(iOS)
                // Keep the list permanently in edit mode so the rows are always
                // draggable — no Edit button to enter reorder mode first (matches
                // the Player Engines list). Toggles stay interactive in edit mode.
                .environment(\.editMode, .constant(.active))
            #endif
        }

        private func rowLabel(for section: HomeSection) -> some View {
            Label(section.title, systemImage: section.systemImage)
        }

        private func enabledBinding(for section: HomeSection) -> Binding<Bool> {
            if section == .forYou {
                return $recommendationsEnabled
            }
            return Binding(
                get: {
                    HomeLayoutSettings.isEnabled(section, disabledRaw: disabledSectionsRaw, enabledRaw: enabledSectionsRaw)
                },
                set: { isOn in
                    HomeLayoutSettings.setEnabled(
                        section, isOn,
                        disabledRaw: &disabledSectionsRaw,
                        enabledRaw: &enabledSectionsRaw
                    )
                }
            )
        }

        private func move(from offsets: IndexSet, to destination: Int) {
            var list = sections
            list.move(fromOffsets: offsets, toOffset: destination)
            sectionOrderRaw = HomeLayoutSettings.encode(HomeLayoutSettings.normalized(list))
        }
    }

    #Preview {
        NavigationStack {
            HomeLayoutSettingsView()
        }
    }

#endif
