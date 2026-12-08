//
//  GuidePreviewLocalizationTests.swift
//  LumeTests
//
//  Every user-facing literal the tvOS Guide preview added, asserted present and
//  translated in every shipping locale. String(localized:) can't prove a
//  key is in the catalog — an English key resolves to itself either way — so
//  the catalog is read directly.
//

import Foundation
@testable import Lume
import Testing

@Suite("Guide preview localization")
struct GuidePreviewLocalizationTests {
    /// The Settings › Live TV row, its choices and footnote.
    static let newKeys = [
        "Guide Preview",
        "Large",
        "Small",
        "Info Only",
        "Preview Sound",
        "Small and Large play the focused channel, muted unless Preview Sound is on, and use a provider connection while you browse. "
            + "Info Only shows it without video; Off gives the Guide the full height."
    ]

    /// Existing keys the preview pane, the retry-less tile and the row reuse.
    static let reusedKeys = [
        "Stream unavailable",
        "Off"
    ]

    @Test func `every Guide preview string is translated in every shipping locale`() throws {
        let catalog = try StringCatalog.localizable()
        for key in Self.newKeys + Self.reusedKeys {
            expectTranslatedEverywhere(key, in: catalog)
        }
    }
}
