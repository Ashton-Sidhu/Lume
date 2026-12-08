//
//  AppStoreReviewPrompt.swift
//  Lume
//
//  Owns the rating prompt's decision to ask. The sheet itself is requested by
//  `AppStoreReviewPromptModifier`, which holds the `RequestReviewAction`; those
//  two are the only files that import StoreKit for review.
//
//  It gathers the inputs `AppStoreReviewTrigger` cannot see for itself — the
//  marketing version, the build channel, the active profile, whether this run
//  is a UI test or a preview — and turns the verdict into an *arm*, never an
//  immediate ask.
//
//  Arm now, fire later: the moment is judged when a playback session ends,
//  but the sheet is only requested once the player is gone and the browse UI
//  is back with nothing over it. Asking at the completion crossing itself
//  would land the alert on a screen the user has already left, or on an app
//  that is backgrounding — that write path also runs from `onDisappear` and
//  from the scene-phase handler.
//
//  tvOS has no review API at any layer, so everything below compiles down to
//  a no-op there. The fences are compile-time on purpose: every deployment
//  floor is already above the API floor, so there is nothing to check at run
//  time — and `RequestReviewAction` is unavailable on tvOS *as a type*, which
//  a `#available` check could not fence out. Only the two paths that are
//  genuinely platform-shaped are fenced here — the policy run and the fire
//  path; the counters are no-ops at the storage boundary instead
//  (`AppStoreReviewStore`).
//

import Foundation
import Observation
import OSLog

#if !os(tvOS)
    // `RequestReviewAction` lives in the StoreKit/SwiftUI cross-import overlay,
    // so it only resolves with both modules imported.
    import StoreKit
    import SwiftUI
#endif

/// Arms and fires Apple's system rating sheet.
///
/// `@Observable` so the browse root notices a moment being armed; what is on
/// screen over it comes from `ScreenOccupancy`.
@MainActor
@Observable
final class AppStoreReviewPrompt {
    static let shared = AppStoreReviewPrompt()

    /// What an armed moment remembers about the session that earned it, so the
    /// policy can be re-run at fire time against fresh dates. Deliberately in
    /// memory only: an arm that outlived the launch it was earned in would
    /// surface far from the event that justified it.
    private struct ArmedMoment {
        var isChildProfileActive: Bool
    }

    private var armedMoment: ArmedMoment?

    /// Whether a good moment is waiting for a safe one to fire in.
    var isArmed: Bool {
        armedMoment != nil
    }

    private let store: AppStoreReviewStore

    init(defaults: UserDefaults = .standard) {
        store = AppStoreReviewStore(defaults: defaults)
    }

    // MARK: - Arming

    /// Counts a finished movie or episode (the >=90% crossing). Only the count
    /// is taken here: the verdict also needs the session's health, which does
    /// not exist until the player has torn down and the engines have flushed
    /// their final QoE numbers.
    func noteCompletedTitle() {
        store.recordCompletedTitle()
    }

    /// A full-screen player closed. This is the arming point for both routes:
    /// a viewer who finished three titles, and the Live TV only viewer who
    /// never finishes one but has been launching the app for a week. Judging
    /// only at the completion crossing would leave that second route — the one
    /// that exists for Lume's primary use case — permanently unreachable.
    ///
    /// - Parameters:
    ///   - sessionHealth: verdict for the session that just ended; `nil` when
    ///     it produced no verdict. Anything but `.healthy` blocks the arm.
    ///   - isChildProfileActive: `ProfileManager.activeProfileIsChild`, passed
    ///     in rather than fetched — `UserProfile` lives in the CloudKit mirror
    ///     container, which this layer must not open a second handle to.
    func noteSessionEnded(health: PlaybackSessionHealth?, isChildProfileActive: Bool) {
        #if !os(tvOS)
            if isAutomatedRun {
                Logger.review.debug("Review prompt skipped: automatedRun")
                return
            }

            let inputs = store.inputs(
                currentVersion: currentVersion,
                sessionWasHealthy: health?.isHealthy ?? false,
                isAppStoreBuild: isAppStoreBuild,
                isChildProfileActive: isChildProfileActive
            )

            switch AppStoreReviewTrigger.verdict(for: inputs) {
            case .ask:
                armedMoment = ArmedMoment(isChildProfileActive: isChildProfileActive)
            case let .skip(reason):
                Logger.review.debug("Review prompt skipped: \(reason.rawValue, privacy: .public)")
            }
        #endif
    }

    // MARK: - Firing

    #if !os(tvOS)
        /// Requests the system sheet if one is armed.
        ///
        /// Call this only from a moment that is genuinely safe — player fully
        /// dismissed, browse UI visible, nothing presented over it, app active.
        /// The action is a parameter rather than a stored property because
        /// `RequestReviewAction` is unavailable on tvOS as a type, and a stored
        /// one would fail that build with no caller at all.
        ///
        /// Re-evaluates the policy at presentation time and clears the arm
        /// when the system prompt is requested.
        func fireIfArmed(_ requestReview: RequestReviewAction) {
            guard let moment = armedMoment else { return }

            if isAutomatedRun {
                Logger.review.debug("Review prompt held: automatedRun")
                return
            }

            // `sessionWasHealthy` is left at its `true` default: a moment is
            // only ever armed off a healthy session, since anything else skips
            // with `.unhealthyPlayback`.
            let inputs = store.inputs(
                currentVersion: currentVersion,
                isAppStoreBuild: isAppStoreBuild,
                isChildProfileActive: moment.isChildProfileActive
            )

            if case let .skip(reason) = AppStoreReviewTrigger.verdict(for: inputs) {
                Logger.review.debug("Review prompt held: \(reason.rawValue, privacy: .public)")
                return
            }

            armedMoment = nil

            // `requestReview()` returns Void and never reports whether the
            // sheet appeared, so this records an attempt, not a show.
            if persistsAttempts { store.recordAttempt(version: currentVersion) }
            requestReview()
        }

    #endif

    // MARK: - Launch

    /// Counts this launch for the policy's second eligibility route, and seeds
    /// the install date on the first one. Routed through the shim rather than
    /// written straight from the app entry point, so every `appstore.review.*`
    /// write goes through `AppStoreReviewStore`.
    func noteAppLaunched() {
        // `.task` on the scene root runs once per process, but a second
        // window (macOS File > New Window, iPadOS multi-scene) re-runs that
        // body — and this counts launches, not scenes.
        guard !didCountLaunch else { return }
        didCountLaunch = true
        store.recordLaunch()
    }

    private var didCountLaunch = false

    // MARK: - Inputs the policy cannot see

    /// The one suppressor that is about *this process* rather than the user's
    /// history, so it cannot be an `Inputs` field.
    ///
    /// A stray system alert breaks LumeUITests non-deterministically, and since
    /// every UI test selects by English literal the failure reads as "gear not
    /// hittable" rather than as an alert.
    private var isAutomatedRun: Bool {
        LumeApp.isAutomatedRun
    }

    /// Read here, never inside the policy: this is `"—"` when
    /// `CFBundleShortVersionString` is missing, and that must not silently
    /// become a stored `lastPromptedVersion` behind the policy's back.
    private var currentVersion: String {
        SupportInfo.appVersion
    }

    /// Sideloaded / self-compiled builds are re-signed and have no App Store
    /// listing to review at all.
    private var isAppStoreBuild: Bool {
        #if SIDE_LOAD
            false
        #else
            true
        #endif
    }

    /// Whether a fire is written back to the throttle.
    ///
    /// StoreKit shows the sheet unconditionally in development and spends none
    /// of Apple's own cap, so recording the attempt there would only stamp a
    /// 120-day cooldown and a version into the developer's own defaults —
    /// making the moment visible exactly once per machine.
    private var persistsAttempts: Bool {
        #if DEBUG
            false
        #else
            true
        #endif
    }
}
