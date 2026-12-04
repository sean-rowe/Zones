import Foundation
import CoreGraphics

/// Recorded zone assignment for a window.
public struct ZoneAssignment: Hashable, Codable, Sendable {
    public let windowIdentity: WindowIdentity
    public let displayIdentity: DisplayIdentity
    public let layoutID: UUID
    public let zoneIndex: Int
    public let zoneIndices: [Int]
    public let snappedRect: CGRect
    public let timestamp: Date

    /// Records where a window was snapped.
    ///
    /// - Parameters:
    ///   - windowIdentity: the window's durable name.
    ///   - displayIdentity: the display it was snapped on.
    ///   - layoutID: the layout in use at the time.
    ///   - zoneIndex: the primary zone it was snapped into.
    ///   - zoneIndices: every zone it spans; empty means the primary zone alone.
    ///   - snappedRect: the frame it was given, in CG screen coordinates.
    ///   - timestamp: when the snap happened.
    public init(
        windowIdentity: WindowIdentity,
        displayIdentity: DisplayIdentity,
        layoutID: UUID,
        zoneIndex: Int,
        zoneIndices: [Int] = [],
        snappedRect: CGRect,
        timestamp: Date = Date()
    ) {
        self.windowIdentity = windowIdentity
        self.displayIdentity = displayIdentity
        self.layoutID = layoutID
        self.zoneIndex = zoneIndex
        self.zoneIndices = zoneIndices.isEmpty ? [zoneIndex] : zoneIndices
        self.snappedRect = snappedRect
        self.timestamp = timestamp
    }
}

/// The ways reading or writing the assignments file can fail.
public enum ZoneAssignmentStoreError: Error {
    /// The file exists but could not be read.
    case fileNotRead(URL, underlying: Error)
    /// The file was read but is not a list of assignments.
    case contentsNotDecoded(URL, underlying: Error)
    /// The folder the file lives in could not be created.
    case directoryNotCreated(URL, underlying: Error)
    /// The assignments could not be turned into JSON.
    case assignmentsNotEncoded(underlying: Error)
    /// The file could not be written.
    case fileNotWritten(URL, underlying: Error)
}

/// Persists and manages zone assignments across app relaunches and display changes.
///
/// A class because one store is shared by the controller and the restorer,
/// and guards its dictionary with a lock.
public final class ZoneAssignmentStore {
    /// Where the assignments file lives. Defined once so no call site builds
    /// the path for itself.
    private enum StoragePath {
        static let directoryName = "com.pinyridgelabs.Zones"
        static let fileName = "zone_assignments.json"
        /// Application Support under the home folder, for the case where the
        /// system will not name the directory itself.
        static let applicationSupportFallback = "Library/Application Support"
    }

    private static let queueLabel = "com.pinyridgelabs.Zones.ZoneAssignmentStore"
    private static let logCategory = "Memory"

    public static let shared = ZoneAssignmentStore()

    public let fileURL: URL
    private var assignments: [WindowIdentity: ZoneAssignment] = [:]
    private let lock = NSLock()
    private let queue = DispatchQueue(label: ZoneAssignmentStore.queueLabel, qos: .utility)

    /// Opens a store and reads whatever was saved before.
    ///
    /// - Parameter fileURL: the JSON file assignments are kept in.
    public init(fileURL: URL = ZoneAssignmentStore.defaultStorageURL) {
        self.fileURL = fileURL
        load()
    }

    /// The assignments file in the user's Application Support folder.
    public static var defaultStorageURL: URL {
        let fileManager = FileManager.default
        let applicationSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent(StoragePath.applicationSupportFallback, isDirectory: true)

        return applicationSupport
            .appendingPathComponent(StoragePath.directoryName, isDirectory: true)
            .appendingPathComponent(StoragePath.fileName)
    }

    /// Remembers which zone a window was snapped into, and saves.
    ///
    /// - Parameters:
    ///   - window: the window that was snapped.
    ///   - display: the display it was snapped on.
    ///   - layoutID: the layout in use.
    ///   - zoneIndex: the primary zone.
    ///   - zoneIndices: every zone it spans; empty means the primary zone alone.
    ///   - snappedRect: the frame it was given, in CG screen coordinates.
    public func assign(
        window: WindowInfo,
        display: DisplayIdentity,
        layoutID: UUID,
        zoneIndex: Int,
        zoneIndices: [Int] = [],
        snappedRect: CGRect
    ) {
        let identity = WindowIdentity(window: window)

        let assignment = ZoneAssignment(
            windowIdentity: identity,
            displayIdentity: display,
            layoutID: layoutID,
            zoneIndex: zoneIndex,
            zoneIndices: zoneIndices,
            snappedRect: snappedRect
        )

        lock.withLock { assignments[identity] = assignment }
        save()
    }

    /// The assignment remembered for a window identity.
    ///
    /// - Parameter identity: the window's durable name.
    /// - Returns: the assignment, or nil when the window has none.
    public func assignment(for identity: WindowIdentity) -> ZoneAssignment? {
        lock.withLock { assignments[identity] }
    }

    /// The assignment remembered for a window.
    ///
    /// - Parameter window: the window as the window server lists it.
    /// - Returns: the assignment, or nil when the window has none.
    public func assignment(for window: WindowInfo) -> ZoneAssignment? {
        assignment(for: WindowIdentity(window: window))
    }

    /// Forgets a window identity's assignment, and saves if there was one.
    ///
    /// - Parameter identity: the window's durable name.
    public func removeAssignment(for identity: WindowIdentity) {
        let wasRemoved = lock.withLock { assignments.removeValue(forKey: identity) != nil }

        if wasRemoved {
            save()
        }
    }

    /// Forgets a window's assignment, and saves if there was one.
    ///
    /// - Parameter window: the window as the window server lists it.
    public func removeAssignment(for window: WindowInfo) {
        removeAssignment(for: WindowIdentity(window: window))
    }

    /// Every assignment remembered, in no particular order.
    ///
    /// - Returns: a copy; later changes to the store do not show in it.
    public func allAssignments() -> [ZoneAssignment] {
        lock.withLock { Array(assignments.values) }
    }

    /// The assignment most recently recorded for any window of an application.
    ///
    /// An application with several remembered windows has several
    /// assignments, held in no order, so "the first" would be a different one
    /// from run to run. The newest is the zone the user last chose for it.
    ///
    /// - Parameter bundleIdentifier: the application's bundle identifier.
    /// - Returns: the newest assignment, or nil when the application has none.
    public func latestAssignment(forBundleIdentifier bundleIdentifier: String) -> ZoneAssignment? {
        allAssignments()
            .filter { $0.windowIdentity.bundleIdentifier == bundleIdentifier }
            .max { $0.timestamp < $1.timestamp }
    }

    /// Forgets every assignment, and saves.
    public func clear() {
        lock.withLock { assignments.removeAll() }
        save()
    }

    /// Reads the assignments file, replacing what is in memory.
    ///
    /// A file that cannot be read or decoded leaves memory as it was: an
    /// unreadable file is no reason to forget what is already known.
    ///
    /// - Returns: false when the file exists but could not be used. A file
    ///   that is not there yet is not a failure.
    @discardableResult
    public func load() -> Bool {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return true }

        do {
            let loaded = Self.validated(try Self.readAssignments(from: fileURL))
            lock.withLock { assignments = loaded }

            return true
        } catch {
            ZonesLog.error(Self.logCategory, "Failed to load zone assignments: \(error)")

            return false
        }
    }

    /// Writes the assignments to disk in the background.
    public func save() {
        let snapshot = allAssignments()

        queue.async { [fileURL] in
            do {
                try Self.write(snapshot, to: fileURL)
            } catch {
                // Nothing to undo: the assignments are still right in memory
                // and the next change writes the whole list again.
                ZonesLog.error(Self.logCategory, "Failed to save zone assignments: \(error)")
            }
        }
    }

    /// Blocks until every write `save()` has queued is on disk.
    ///
    /// Zones calls this as it quits, so a window snapped just before quitting
    /// is still remembered at the next launch.
    public func waitForPendingWrites() {
        queue.sync {}
    }

    /// Synchronous save for tests
    ///
    /// - Throws: `ZoneAssignmentStoreError` naming the step that failed.
    public func saveSynchronously() throws {
        try Self.write(allAssignments(), to: fileURL)
    }

    /// Reads and decodes the assignments file.
    ///
    /// - Parameter fileURL: the file to read.
    /// - Returns: the assignments exactly as stored, not yet checked.
    /// - Throws: `ZoneAssignmentStoreError.fileNotRead` or `.contentsNotDecoded`.
    private static func readAssignments(from fileURL: URL) throws -> [ZoneAssignment] {
        let contents: Data

        do {
            contents = try Data(contentsOf: fileURL)
        } catch {
            throw ZoneAssignmentStoreError.fileNotRead(fileURL, underlying: error)
        }

        do {
            return try JSONDecoder().decode([ZoneAssignment].self, from: contents)
        } catch {
            throw ZoneAssignmentStoreError.contentsNotDecoded(fileURL, underlying: error)
        }
    }

    /// Checks assignments read from disk before anything acts on them.
    ///
    /// The file is plain JSON a person or another program can edit. A
    /// negative zone index would be used as an array index when the window is
    /// restored, and two entries for one window would trap when the
    /// dictionary is built, so both are dealt with here: bad entries are
    /// dropped and, of duplicates, the most recent wins.
    ///
    /// - Parameter stored: the assignments as decoded.
    /// - Returns: the usable assignments, keyed by window identity.
    private static func validated(_ stored: [ZoneAssignment]) -> [WindowIdentity: ZoneAssignment] {
        let usable = stored.filter(isUsable)

        if usable.count < stored.count {
            ZonesLog.error(logCategory, "Ignored \(stored.count - usable.count) invalid zone assignment(s) on disk")
        }

        return Dictionary(usable.map { ($0.windowIdentity, normalized($0)) }) { first, second in
            first.timestamp >= second.timestamp ? first : second
        }
    }

    /// Whether a stored assignment is safe to act on.
    ///
    /// - Parameter assignment: an assignment as decoded.
    /// - Returns: false when it names no application or holds a negative index.
    private static func isUsable(_ assignment: ZoneAssignment) -> Bool {
        !assignment.windowIdentity.bundleIdentifier.isEmpty
            && assignment.windowIdentity.axIndex >= 0
            && assignment.zoneIndex >= 0
            && assignment.zoneIndices.allSatisfy { $0 >= 0 }
    }

    /// Rebuilds a decoded assignment through its initializer.
    ///
    /// Decoding fills the fields in directly, so a stored entry with no zone
    /// list would otherwise skip the rule that the list always holds the
    /// primary zone.
    ///
    /// - Parameter assignment: an assignment as decoded.
    /// - Returns: the same assignment with that rule applied.
    private static func normalized(_ assignment: ZoneAssignment) -> ZoneAssignment {
        ZoneAssignment(
            windowIdentity: assignment.windowIdentity,
            displayIdentity: assignment.displayIdentity,
            layoutID: assignment.layoutID,
            zoneIndex: assignment.zoneIndex,
            zoneIndices: assignment.zoneIndices,
            snappedRect: assignment.snappedRect,
            timestamp: assignment.timestamp
        )
    }

    /// Encodes assignments and writes them over the file in one step.
    ///
    /// - Parameters:
    ///   - assignments: the assignments to store.
    ///   - fileURL: the file to write; its folder is created if missing.
    /// - Throws: `ZoneAssignmentStoreError` naming the step that failed.
    private static func write(_ assignments: [ZoneAssignment], to fileURL: URL) throws {
        let directory = fileURL.deletingLastPathComponent()

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw ZoneAssignmentStoreError.directoryNotCreated(directory, underlying: error)
        }

        let encoded: Data

        do {
            encoded = try JSONEncoder().encode(assignments)
        } catch {
            throw ZoneAssignmentStoreError.assignmentsNotEncoded(underlying: error)
        }

        do {
            try encoded.write(to: fileURL, options: .atomic)
        } catch {
            throw ZoneAssignmentStoreError.fileNotWritten(fileURL, underlying: error)
        }
    }
}
