#if DEBUG && !SIDE_LOAD && !os(tvOS)
    import SwiftUI

    struct DeveloperSettingsView: View {
        /// Force-recompute counter the For You row watches.
        @AppStorage(RecommendationSettings.manualRecalculationKey) private var recommendationsRecalcToken = 0

        var body: some View {
            List {
                Button("Recalculate Recommendations") {
                    RecommendationCacheStore().clear(for: ActiveProfileStore.current)
                    recommendationsRecalcToken += 1
                }
            }
            .platformNavigationTitle("Developer")
        }
    }
#endif
