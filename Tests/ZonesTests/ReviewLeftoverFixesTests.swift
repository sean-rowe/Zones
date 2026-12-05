import AppKit
import XCTest
@testable import ZonesCore

/// ZONES-293: a gap or padding has a ceiling as well as a floor.
final class AppSettingsSpacingCeilingTests: XCTestCase {
    /// The ceiling `AppSettings.normalized()` holds spacing to.
    private static let maximumSpacing: Double = 200

    /// A spacing no display could fit.
    private static let absurdSpacing: Double = 50_000

    /// An assigned gap or padding above the ceiling comes back at the ceiling.
    func testNormalizedClampsSpacingToTheCeiling() {
        var settings = AppSettings()
        settings.zoneGap = Self.absurdSpacing
        settings.outerPadding = Self.absurdSpacing

        let normalized = settings.normalized()

        XCTAssertEqual(normalized.zoneGap, Self.maximumSpacing)
        XCTAssertEqual(normalized.outerPadding, Self.maximumSpacing)
    }

    /// A value at the ceiling, and one inside the range, are left as they are.
    func testNormalizedLeavesSpacingWithinRangeAlone() {
        var settings = AppSettings()
        settings.zoneGap = Self.maximumSpacing
        settings.outerPadding = ZoneEditorCanvas.gapRange.upperBound

        let normalized = settings.normalized()

        XCTAssertEqual(normalized.zoneGap, Self.maximumSpacing)
        XCTAssertEqual(normalized.outerPadding, ZoneEditorCanvas.gapRange.upperBound)
    }

    /// A hand-edited stored value is clamped as it decodes.
    func testDecodingClampsAHandEditedSpacing() throws {
        let json = #"{"zoneGap": 50000, "outerPadding": 50000}"#

        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))

        XCTAssertEqual(decoded.zoneGap, Self.maximumSpacing)
        XCTAssertEqual(decoded.outerPadding, Self.maximumSpacing)
    }

    /// The editor's own range sits inside the settings' range, so a gap the
    /// editor shows is never one the settings would then change.
    func testTheEditorsGapRangeSurvivesNormalizationUnchanged() {
        var settings = AppSettings()
        settings.zoneGap = ZoneEditorCanvas.gapRange.upperBound

        XCTAssertEqual(settings.normalized().zoneGap, ZoneEditorCanvas.gapRange.upperBound)
    }
}

/// ZONES-298: zero-area zones and empty layouts do not survive a load.
final class LayoutStoreDegenerateRepairTests: XCTestCase {
    /// The id of the layout that keeps some of its zones.
    private static let mixedLayoutID = "E1B2C3D4-0000-4000-8000-0000000000A1"

    /// The id of the layout whose every zone has no area.
    private static let hollowLayoutID = "E1B2C3D4-0000-4000-8000-0000000000A2"

    /// The id of the layout stored with no zones at all.
    private static let emptyLayoutID = "E1B2C3D4-0000-4000-8000-0000000000A3"

    /// The id of the surviving zone that follows a dropped one.
    private static let lastZoneID = "00000000-0000-4000-8000-000000000003"

    /// An archive holding one layout with a zero-area zone in the middle,
    /// one with only zero-area zones, one with no zones, and an assignment
    /// to each.
    private static let archiveJSON = """
    {"version": 1,
     "layouts": [
       {"id": "\(mixedLayoutID)", "name": "Mixed", "origin": {"custom": {}},
        "zones": [
          {"id": "00000000-0000-4000-8000-000000000001", "index": 0, "rect": [[0.0, 0.0], [0.5, 1.0]]},
          {"id": "00000000-0000-4000-8000-000000000002", "index": 1, "rect": [[0.5, 0.0], [0.0, 1.0]]},
          {"id": "\(lastZoneID)", "index": 2, "rect": [[0.5, 0.0], [0.5, 1.0]]}
        ]},
       {"id": "\(hollowLayoutID)", "name": "Hollow", "origin": {"custom": {}},
        "zones": [
          {"id": "00000000-0000-4000-8000-000000000004", "index": 0, "rect": [[0.0, 0.0], [1.0, 0.0]]}
        ]},
       {"id": "\(emptyLayoutID)", "name": "Empty", "origin": {"custom": {}}, "zones": []}
     ],
     "assignments": {"display-mixed": "\(mixedLayoutID)",
                     "display-hollow": "\(hollowLayoutID)",
                     "display-empty": "\(emptyLayoutID)"}}
    """

    /// A store reading the archive above from memory.
    ///
    /// - Returns: The loaded store.
    private func makeStore() -> LayoutStore {
        let storage = InMemorySettingsStorage(seed: [LayoutStore.storageKey: Data(Self.archiveJSON.utf8)])

        return LayoutStore(storage: storage)
    }

    /// The zero-area zone goes, and the zones after it are renumbered.
    func testZeroAreaZonesAreDroppedAndTheRestRenumbered() throws {
        let layout = try XCTUnwrap(makeStore().layout(id: try XCTUnwrap(UUID(uuidString: Self.mixedLayoutID))))

        XCTAssertEqual(layout.zones.count, 2)
        XCTAssertFalse(layout.zones.contains { $0.isDegenerate })
        XCTAssertEqual(layout.zones.map(\.index), [0, 1], "indices must stay equal to array position")
        XCTAssertEqual(layout.zones.last?.id, UUID(uuidString: Self.lastZoneID), "a surviving zone keeps its id")
        XCTAssertEqual(layout.name, "Mixed")
        XCTAssertEqual(layout.origin, .custom)
    }

    /// A layout left with no zones, or stored with none, is not loaded.
    func testLayoutsWithNoUsableZonesAreDropped() {
        let store = makeStore()

        XCTAssertEqual(store.layouts.map(\.id), [UUID(uuidString: Self.mixedLayoutID)])
    }

    /// An assignment to a dropped layout goes with it; the others stay.
    func testAssignmentsToDroppedLayoutsAreDropped() {
        let store = makeStore()

        XCTAssertNotNil(store.assignedLayout(for: DisplayIdentity(key: "display-mixed", source: .uuid)))
        XCTAssertNil(store.assignedLayout(for: DisplayIdentity(key: "display-hollow", source: .uuid)))
        XCTAssertNil(store.assignedLayout(for: DisplayIdentity(key: "display-empty", source: .uuid)))
    }

    /// With every layout dropped the store counts as empty, so the built-ins
    /// are installed rather than leaving the user with nothing.
    func testAnArchiveOfOnlyEmptyLayoutsGetsTheBuiltIns() {
        let json = """
        {"version": 1, "assignments": {},
         "layouts": [{"id": "\(Self.emptyLayoutID)", "name": "Empty", "origin": {"custom": {}}, "zones": []}]}
        """
        let store = LayoutStore(storage: InMemorySettingsStorage(seed: [LayoutStore.storageKey: Data(json.utf8)]))

        XCTAssertTrue(store.layouts.isEmpty)
        XCTAssertTrue(store.installBuiltInsIfEmpty())
    }
}

/// ZONES-297: the restorer listens where it is told to, not on `.default`.
final class WindowRestorerNotificationCenterTests: XCTestCase {
    /// The assignments file this test's store writes to.
    private var assignmentsURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("zones_restorer_centre_\(UUID().uuidString).json")

    /// Removes the assignments file, if the store wrote one.
    override func tearDown() {
        try? FileManager.default.removeItem(at: assignmentsURL)
        super.tearDown()
    }

    /// A restorer that touches no shared state.
    ///
    /// - Parameter notificationCenter: The centre it listens for settled displays on.
    /// - Returns: The restorer, not yet started.
    private func makeRestorer(notificationCenter: NotificationCenter) -> WindowRestorer {
        WindowRestorer(
            assignmentStore: ZoneAssignmentStore(fileURL: assignmentsURL),
            settings: Settings(storage: InMemorySettingsStorage(), notificationCenter: NotificationCenter()),
            layouts: LayoutStore(storage: InMemorySettingsStorage()),
            workspaceNotificationCenter: NotificationCenter(),
            notificationCenter: notificationCenter
        )
    }

    /// A settle posted on the private centre is handled; one on `.default` is not.
    func testReactsToASettleOnItsOwnCentreOnly() {
        let privateCenter = NotificationCenter()
        let restorer = makeRestorer(notificationCenter: privateCenter)
        var displayChangeCount = 0

        // Handling a display change starts by asking for the displays, so
        // this counts the changes handled without needing a real display.
        restorer.displaysProvider = {
            displayChangeCount += 1

            return []
        }

        restorer.start()

        NotificationCenter.default.post(name: .displayConfigurationDidSettle, object: nil)
        XCTAssertEqual(displayChangeCount, 0, "a settle on the default centre must be ignored")

        privateCenter.post(name: .displayConfigurationDidSettle, object: nil)
        XCTAssertEqual(displayChangeCount, 1, "a settle on the injected centre must be handled")

        restorer.stop()
        privateCenter.post(name: .displayConfigurationDidSettle, object: nil)
        XCTAssertEqual(displayChangeCount, 1, "nothing is handled once stopped")
    }
}

/// ZONES-294: "Not Now" is remembered for the bundle path it was said about.
final class MoveToApplicationsDeclineTests: XCTestCase {
    /// An app kept on an external drive.
    private static let externalBundle = URL(fileURLWithPath: "/Volumes/External/Apps/Zones.app")

    /// The same app on a different volume.
    private static let otherBundle = URL(fileURLWithPath: "/Volumes/Zones 0.1.0/Zones.app")

    /// An app macOS is running translocated.
    private static let translocatedBundle =
        URL(fileURLWithPath: "/private/var/folders/x1/abc/T/AppTranslocation/9F2/d/Zones.app")

    /// The name of the throwaway defaults domain.
    private let suiteName = "com.pinyridgelabs.Zones.tests.\(UUID().uuidString)"

    /// The throwaway defaults domain; never `UserDefaults.standard`.
    private var defaults = UserDefaults()

    /// Opens the throwaway domain.
    ///
    /// - Throws: When the domain cannot be opened.
    override func setUpWithError() throws {
        try super.setUpWithError()
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    /// Deletes the throwaway domain.
    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    /// Nothing has been declined until the user declines.
    func testNothingIsDeclinedToBeginWith() {
        XCTAssertFalse(MoveToApplications.hasDeclinedMove(from: Self.externalBundle, defaults: defaults))
        XCTAssertTrue(MoveToApplications.shouldOfferMove(from: Self.externalBundle, defaults: defaults))
    }

    /// A decline stops the offer for that path and no other.
    func testADeclinedPathIsNotOfferedAgain() {
        MoveToApplications.recordDeclinedMove(from: Self.externalBundle, defaults: defaults)

        XCTAssertTrue(MoveToApplications.hasDeclinedMove(from: Self.externalBundle, defaults: defaults))
        XCTAssertFalse(MoveToApplications.shouldOfferMove(from: Self.externalBundle, defaults: defaults))
        XCTAssertTrue(MoveToApplications.shouldOfferMove(from: Self.otherBundle, defaults: defaults))
    }

    /// Declining twice stores the path once.
    func testADeclineIsStoredOnce() {
        MoveToApplications.recordDeclinedMove(from: Self.externalBundle, defaults: defaults)
        MoveToApplications.recordDeclinedMove(from: Self.externalBundle, defaults: defaults)

        XCTAssertEqual(defaults.stringArray(forKey: MoveToApplications.declinedPathsKey),
                       [Self.externalBundle.path])
    }

    /// A translocated path changes every launch, so it is not stored and
    /// the offer is repeated.
    func testATranslocatedDeclineIsNotRemembered() {
        MoveToApplications.recordDeclinedMove(from: Self.translocatedBundle, defaults: defaults)

        XCTAssertNil(defaults.stringArray(forKey: MoveToApplications.declinedPathsKey))
        XCTAssertTrue(MoveToApplications.shouldOfferMove(from: Self.translocatedBundle, defaults: defaults))
    }

    /// The one-argument form still answers from the location alone.
    func testTheLocationOnlyCheckIgnoresDeclines() {
        MoveToApplications.recordDeclinedMove(from: Self.externalBundle, defaults: defaults)

        XCTAssertTrue(MoveToApplications.shouldOfferMove(from: Self.externalBundle))
    }

    /// A bundle that would not be offered anyway stays not offered.
    func testAnInstalledBundleIsNeverOffered() {
        let installed = URL(fileURLWithPath: "/Applications/Zones.app")

        XCTAssertFalse(MoveToApplications.shouldOfferMove(from: installed, defaults: defaults))
    }

    /// The offer returns before any alert for a path already declined.
    func testOfferingADeclinedPathDoesNothing() {
        MoveToApplications.recordDeclinedMove(from: Self.externalBundle, defaults: defaults)

        XCTAssertFalse(MoveToApplications.offerMoveIfNeeded(bundleURL: Self.externalBundle, defaults: defaults))
    }
}

/// ZONES-295: the installed copy does not keep its quarantine attribute.
final class MoveToApplicationsQuarantineTests: XCTestCase {
    /// What macOS writes on a download, near enough: flags, time, agent.
    private static let quarantineValue = "0081;00000000;ZonesTests;"

    /// A file inside the stand-in bundle.
    private static let nestedFilePath = "Contents/MacOS/Zones"

    /// The stand-in bundle, a directory tree under the temporary directory.
    private var bundleURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("zones_quarantine_\(UUID().uuidString)")
        .appendingPathComponent("Zones.app")

    /// Builds the stand-in bundle: nested directories and one file.
    ///
    /// - Throws: When the tree cannot be created.
    override func setUpWithError() throws {
        try super.setUpWithError()
        let fileURL = bundleURL.appendingPathComponent(Self.nestedFilePath)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("binary".utf8).write(to: fileURL)
    }

    /// Deletes the stand-in bundle and the directory made for it.
    override func tearDown() {
        try? FileManager.default.removeItem(at: bundleURL.deletingLastPathComponent())
        super.tearDown()
    }

    /// Every item of the stand-in bundle, root included.
    ///
    /// - Returns: The root, each directory and the file.
    private func allItems() -> [URL] {
        let nested = FileManager.default.enumerator(at: bundleURL, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL } ?? []

        return [bundleURL] + nested
    }

    /// Whether an item carries the quarantine attribute.
    ///
    /// - Parameter url: The item to check.
    /// - Returns: True when the attribute is present.
    private func isQuarantined(_ url: URL) -> Bool {
        getxattr(url.path, MoveToApplications.quarantineAttribute, nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    /// Puts the quarantine attribute on an item.
    ///
    /// - Parameter url: The item to quarantine.
    /// - Throws: `XCTSkip` when this filesystem refuses the attribute.
    private func quarantine(_ url: URL) throws {
        let value = Array(Self.quarantineValue.utf8)
        let status = setxattr(url.path, MoveToApplications.quarantineAttribute, value, value.count, 0, XATTR_NOFOLLOW)

        try XCTSkipIf(status != 0, "this filesystem will not store the quarantine attribute")
    }

    /// The attribute is taken off the root and everything inside it.
    func testRemovesTheAttributeFromTheWholeTree() throws {
        let items = allItems()
        XCTAssertGreaterThan(items.count, 2, "the tree must have a root, a directory and a file")

        for item in items {
            try quarantine(item)
        }

        XCTAssertTrue(items.allSatisfy(isQuarantined))

        XCTAssertTrue(MoveToApplications.removeQuarantine(from: bundleURL))

        XCTAssertFalse(items.contains(where: isQuarantined))
    }

    /// A tree that was never quarantined is left alone and counts as clear.
    func testATreeWithoutTheAttributeIsLeftAlone() throws {
        let fileURL = bundleURL.appendingPathComponent(Self.nestedFilePath)
        let before = try Data(contentsOf: fileURL)

        XCTAssertTrue(MoveToApplications.removeQuarantine(from: bundleURL))

        XCTAssertEqual(try Data(contentsOf: fileURL), before)
        XCTAssertFalse(allItems().contains(where: isQuarantined))
    }

    /// A bundle that is not there is reported, not crashed on.
    func testAMissingBundleIsReportedAsNotCleared() {
        let missing = bundleURL.deletingLastPathComponent().appendingPathComponent("Missing.app")

        XCTAssertFalse(MoveToApplications.removeQuarantine(from: missing))
    }
}
