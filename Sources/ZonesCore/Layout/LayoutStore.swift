import Foundation

/// Everything persisted about layouts, in one versioned envelope.
///
/// Versioned from the first release. Migrating a format is cheap; recovering
/// layouts a user hand-built after an unversioned format changed shape is not
/// possible at all.
struct LayoutArchive: Codable {
    /// The schema version this build reads and writes.
    static let currentVersion = 1

    /// The schema version the archive was written with.
    var version: Int = LayoutArchive.currentVersion
    /// Every layout the user has, built-in and custom.
    var layouts: [ZoneLayout] = []
    /// Display identity key -> layout UUID.
    var assignments: [String: UUID] = [:]
}

/// Just the version field, decoded on its own.
///
/// The version has to be read *before* the rest of the archive, because a
/// newer Zones may have changed the schema in ways this version cannot decode.
/// Decoding the whole archive first and checking the version afterwards means
/// a schema change throws, lands in the error path, and is treated as
/// corruption — which is writable, and overwrites the very data the version
/// check exists to protect.
private struct LayoutArchiveVersion: Codable {
    /// The schema version the stored archive claims.
    var version: Int
}

/// Owns the user's layouts and which display each one is assigned to.
public final class LayoutStore {
    /// The store backed by the app's own defaults.
    public static let shared = LayoutStore()

    /// The defaults key the archive is stored under.
    static let storageKey = "com.pinyridgelabs.Zones.layouts"

    /// The prefix on this store's log lines.
    private static let logPrefix = "Zones"

    /// Where the archive is read from and written to.
    private let storage: SettingsStorage

    /// The layouts and persistent assignments, as last read or written.
    private var archive: LayoutArchive

    /// Assignments for displays that could not supply a UUID.
    ///
    /// Held in memory for the session only. A geometry key names a position,
    /// not a display, so persisting one means the next monitor plugged into
    /// that position silently inherits the layout — and there is no way to
    /// tell that apart from the same monitor coming back. Losing the
    /// assignment at quit is the safer failure.
    private var sessionAssignments: [String: UUID] = [:]

    /// True when the stored archive was written by a newer Zones.
    ///
    /// In that state the store runs read-only in memory. Saying "ignore it"
    /// and then writing built-in layouts over the top would destroy exactly
    /// the data the version check exists to protect.
    public private(set) var isReadOnlyDueToNewerArchive = false

    /// What reading the stored archive produced.
    private struct LoadResult {
        /// The archive to start from; empty when nothing usable was stored.
        let archive: LayoutArchive
        /// Whether the stored archive came from a newer Zones and must not be overwritten.
        let isFromNewerVersion: Bool
    }

    /// Create a store and read whatever is already persisted.
    ///
    /// - Parameter storage: Where the archive lives; the app's defaults unless a test supplies its own.
    public init(storage: SettingsStorage = UserDefaults.standard) {
        self.storage = storage
        let loaded = LayoutStore.load(from: storage)
        self.archive = loaded.archive
        self.isReadOnlyDueToNewerArchive = loaded.isFromNewerVersion
    }

    // MARK: - Layouts

    /// Every layout, in the order they were added.
    public var layouts: [ZoneLayout] { archive.layouts }

    /// Look a layout up by identity.
    ///
    /// - Parameter id: The layout's id.
    /// - Returns: The layout, or `nil` when it has been deleted.
    public func layout(id: UUID) -> ZoneLayout? {
        archive.layouts.first { $0.id == id }
    }

    /// Insert or replace by identity.
    ///
    /// - Parameter layout: The layout to store.
    public func save(_ layout: ZoneLayout) {
        guard !isReadOnlyDueToNewerArchive else { return }

        if let index = archive.layouts.firstIndex(where: { $0.id == layout.id }) {
            archive.layouts[index] = layout
        } else {
            archive.layouts.append(layout)
        }

        persist()
    }

    /// Remove a layout and any assignment pointing at it.
    ///
    /// Assignments are cleaned up here rather than left dangling, so a deleted
    /// layout cannot leave a display pointing at nothing.
    ///
    /// - Parameter id: The layout to remove.
    public func delete(id: UUID) {
        guard !isReadOnlyDueToNewerArchive else { return }

        archive.layouts.removeAll { $0.id == id }
        archive.assignments = archive.assignments.filter { $0.value != id }
        sessionAssignments = sessionAssignments.filter { $0.value != id }
        persist()
    }

    // MARK: - Assignment

    /// Make a layout the one a display uses.
    ///
    /// - Parameters:
    ///   - layoutID: The layout to assign.
    ///   - display: The display to assign it to.
    public func assign(layoutID: UUID, to display: DisplayIdentity) {
        guard !isReadOnlyDueToNewerArchive else { return }

        switch display.source {
        case .uuid:
            archive.assignments[display.key] = layoutID
            persist()
        case .geometry:
            sessionAssignments[display.key] = layoutID
        }
    }

    /// The layout assigned to a display, if it still exists.
    ///
    /// - Parameter display: The display to look up.
    /// - Returns: Its layout, or `nil` when none is assigned.
    public func assignedLayout(for display: DisplayIdentity) -> ZoneLayout? {
        let id: UUID?

        switch display.source {
        case .uuid:     id = archive.assignments[display.key]
        case .geometry: id = sessionAssignments[display.key]
        }

        guard let id else { return nil }

        return layout(id: id)
    }

    /// Leave a display with no layout.
    ///
    /// - Parameter display: The display to clear.
    public func clearAssignment(for display: DisplayIdentity) {
        guard !isReadOnlyDueToNewerArchive else { return }

        switch display.source {
        case .uuid:
            archive.assignments.removeValue(forKey: display.key)
            persist()
        case .geometry:
            sessionAssignments.removeValue(forKey: display.key)
        }
    }

    /// Seed the built-in layouts on a first run.
    ///
    /// - Returns: `true` when the built-ins were installed.
    @discardableResult
    public func installBuiltInsIfEmpty() -> Bool {
        guard !isReadOnlyDueToNewerArchive else { return false }

        guard archive.layouts.isEmpty else { return false }

        archive.layouts = LayoutTemplate.builtIns
        persist()

        return true
    }

    // MARK: - Persistence

    /// Read and validate the stored archive.
    ///
    /// - Parameter storage: Where the archive lives.
    /// - Returns: The archive to start from and whether it must be left untouched on disk.
    private static func load(from storage: SettingsStorage) -> LoadResult {
        guard let data = storage.data(forKey: storageKey) else {
            return LoadResult(archive: LayoutArchive(), isFromNewerVersion: false)
        }

        // Version first, on its own. See LayoutArchiveVersion. A failure to
        // read even the version is not handled here: the full decode below
        // fails on the same data and reports it.
        if let envelope = try? JSONDecoder().decode(LayoutArchiveVersion.self, from: data),
           envelope.version > LayoutArchive.currentVersion {
            ZonesLog.error(logPrefix, "layout archive version \(envelope.version) is newer "
                           + "than \(LayoutArchive.currentVersion); running read-only")

            return LoadResult(archive: LayoutArchive(), isFromNewerVersion: true)
        }

        do {
            let decoded = try JSONDecoder().decode(LayoutArchive.self, from: data)

            return LoadResult(archive: validated(decoded), isFromNewerVersion: false)
        } catch {
            // Matches AppSettings: unreadable data must not stop the app.
            // Corrupt is not the same as newer — corrupt data is safe to
            // replace, so this path stays writable.
            ZonesLog.error(logPrefix, "layout archive unreadable, starting empty: \(error)")

            return LoadResult(archive: LayoutArchive(), isFromNewerVersion: false)
        }
    }

    /// Remove the parts of a decoded archive that the rest of the store
    /// assumes cannot exist.
    ///
    /// The archive is a defaults value anyone can edit. Zone rects and
    /// indices are already repaired as they decode; what is left is
    /// structure the store itself relies on: zones with some area, layouts
    /// with at least one zone, one layout per id, and assignments that point
    /// at a layout. A zone with no area can never be hit or snapped to, a
    /// layout with no zones leaves its display with nothing to snap to, a
    /// second layout with the same id could never be reached, saved over or
    /// deleted, and an assignment to a missing layout already resolves to
    /// nothing.
    ///
    /// - Parameter archive: The archive as decoded.
    /// - Returns: The archive with zero-area zones, empty and unreachable
    ///   layouts and dangling assignments dropped.
    private static func validated(_ archive: LayoutArchive) -> LayoutArchive {
        var result = archive
        var seenIDs: Set<UUID> = []
        let populated = archive.layouts.map(withoutDegenerateZones).filter { !$0.isEmpty }
        result.layouts = populated.filter { seenIDs.insert($0.id).inserted }
        result.assignments = archive.assignments.filter { seenIDs.contains($0.value) }

        let degenerateCount = zoneCount(in: archive.layouts) - zoneCount(in: populated)
        let emptyCount = archive.layouts.count - populated.count
        let duplicateCount = populated.count - result.layouts.count
        let danglingCount = archive.assignments.count - result.assignments.count

        if degenerateCount > 0 || emptyCount > 0 || duplicateCount > 0 || danglingCount > 0 {
            ZonesLog.error(logPrefix, "layout archive repaired: dropped \(degenerateCount) zones with no "
                           + "area, \(emptyCount) layouts with no zones, \(duplicateCount) layouts with a "
                           + "repeated id and \(danglingCount) assignments to missing layouts")
        }

        return result
    }

    /// A layout with its zero-area zones taken out.
    ///
    /// The survivors are renumbered by `replaceZones(_:)`, as they are on
    /// every other change to a layout: the rest of the app looks zones up by
    /// an index that equals array position, so leaving a hole where a zone
    /// was dropped would make a number key or a remembered window miss.
    ///
    /// - Parameter layout: The layout as decoded.
    /// - Returns: The layout with only the zones that occupy some area; the
    ///   same value when every zone does.
    private static func withoutDegenerateZones(_ layout: ZoneLayout) -> ZoneLayout {
        let usable = layout.zones.filter { !$0.isDegenerate }

        guard usable.count != layout.zones.count else {
            return layout
        }

        var repaired = layout
        repaired.replaceZones(usable)

        return repaired
    }

    /// How many zones a set of layouts holds between them.
    ///
    /// - Parameter layouts: The layouts to count across.
    /// - Returns: The total number of zones.
    private static func zoneCount(in layouts: [ZoneLayout]) -> Int {
        layouts.reduce(0) { $0 + $1.zones.count }
    }

    /// Write the archive back to storage.
    private func persist() {
        guard !isReadOnlyDueToNewerArchive else {
            ZonesLog.info(LayoutStore.logPrefix, "not writing layouts: stored archive is from a newer version")

            return
        }

        do {
            storage.set(try JSONEncoder().encode(archive) as Any?, forKey: LayoutStore.storageKey)
        } catch {
            // Encoding fails only for a rect holding a non-finite number,
            // which zone clamping does not rule out. Nothing is written, so
            // the previous archive stays intact on disk; the in-memory
            // layouts remain usable for this session and the next change
            // tries the write again.
            ZonesLog.error(LayoutStore.logPrefix, "layout archive could not be written: \(error)")
        }
    }
}
