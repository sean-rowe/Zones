import AppKit
import Foundation

/// Offers to move Zones into /Applications when it is running from somewhere
/// it should not stay.
///
/// Two cases matter. Running straight off a mounted DMG means the app vanishes
/// when the disk image is ejected. App Translocation is the subtler one: macOS
/// runs a quarantined app from a randomised read-only path, which silently
/// breaks anything that writes next to the bundle — and makes Accessibility
/// grants stick to a path that will not exist next launch.
public enum MoveToApplications {

    /// Where a bundle is running from, as far as moving it is concerned.
    public enum Location: Equatable {
        /// In /Applications or the user's own Applications folder.
        case alreadyInApplications
        /// On a mounted volume, which for a download is the disk image.
        case mountedDiskImage
        /// Run by macOS from a randomised read-only App Translocation path.
        case translocated
        /// Anywhere else, such as a development build directory.
        case elsewhere
    }

    /// Every filesystem location this type reads or writes, declared once.
    private enum Paths {
        /// Where the bundle is installed.
        static let applicationsDirectory = URL(fileURLWithPath: "/Applications", isDirectory: true)
        /// A bundle whose path starts with this is installed for all users.
        static let systemApplicationsPrefix = "/Applications/"
        /// A bundle whose path starts with this is installed for this user.
        static let userApplicationsPrefix = NSHomeDirectory() + "/Applications/"
        /// A bundle whose path starts with this is on a mounted volume.
        static let mountedVolumesPrefix = "/Volumes/"
        /// Translocated bundles run from a generated mount point under
        /// /private/var/folders/.../AppTranslocation/<uuid>/d/
        static let translocationMarker = "/AppTranslocation/"
        /// The extension of an application bundle.
        static let applicationExtension = "app"
        /// Marks the hidden copy staged beside the destination before the swap.
        static let stagingSuffix = "incoming"
    }

    /// Tag on every log line this type writes.
    private static let logPrefix = "Zones"

    /// The defaults key holding the bundle paths the user declined to move
    /// from, as an array of strings.
    static let declinedPathsKey = "com.pinyridgelabs.Zones.declinedMoveBundlePaths"

    /// The extended attribute macOS puts on a download. An app that carries
    /// it is the one macOS runs translocated.
    static let quarantineAttribute = "com.apple.quarantine"

    /// Classify where the bundle is running from.
    ///
    /// - Parameter bundleURL: The bundle to classify; the running one by default.
    /// - Returns: The kind of place the bundle is in.
    public static func location(of bundleURL: URL = Bundle.main.bundleURL) -> Location {
        let path = bundleURL.path

        if path.hasPrefix(Paths.systemApplicationsPrefix) || path.hasPrefix(Paths.userApplicationsPrefix) {
            return .alreadyInApplications
        }

        if path.hasPrefix(Paths.mountedVolumesPrefix) {
            return .mountedDiskImage
        }

        if path.contains(Paths.translocationMarker) {
            return .translocated
        }

        return .elsewhere
    }

    /// Whether Zones should offer to move itself.
    ///
    /// Only an application bundle is ever offered. A bare executable's
    /// "bundle" is the directory it sits in, so a development build run from
    /// a checkout on an external volume would otherwise be offered a move
    /// that copies its whole build directory into /Applications, replacing
    /// whatever already had that name there.
    ///
    /// - Parameter bundleURL: The bundle to consider; the running one by default.
    /// - Returns: Whether the bundle is an app in a place it should not stay.
    public static func shouldOfferMove(from bundleURL: URL = Bundle.main.bundleURL) -> Bool {
        guard bundleURL.pathExtension == Paths.applicationExtension else {
            return false
        }

        switch location(of: bundleURL) {
        case .mountedDiskImage, .translocated: return true
        case .alreadyInApplications, .elsewhere: return false
        }
    }

    /// Whether Zones should offer to move itself, given what the user has
    /// already said.
    ///
    /// Every path under /Volumes/ counts as a disk image, but an app kept on
    /// an external drive lives there for good. Its owner says "Not Now"
    /// once; without this they were asked again on every launch.
    ///
    /// - Parameters:
    ///   - bundleURL: The bundle to consider.
    ///   - defaults: Where declined paths are remembered.
    /// - Returns: Whether the bundle is an app in a place it should not
    ///   stay and the user has not declined to move it from there.
    public static func shouldOfferMove(from bundleURL: URL, defaults: UserDefaults) -> Bool {
        guard shouldOfferMove(from: bundleURL) else {
            return false
        }

        return !hasDeclinedMove(from: bundleURL, defaults: defaults)
    }

    /// Whether the user has already declined to move this bundle.
    ///
    /// - Parameters:
    ///   - bundleURL: The bundle to look up.
    ///   - defaults: Where declined paths are remembered.
    /// - Returns: Whether this bundle's path is among the declined ones.
    static func hasDeclinedMove(from bundleURL: URL, defaults: UserDefaults) -> Bool {
        declinedPaths(in: defaults).contains(bundleURL.path)
    }

    /// Remember that the user declined to move this bundle, so they are not
    /// asked again while it stays where it is.
    ///
    /// A translocated path is not remembered: macOS generates a new one on
    /// every launch, so it would never match again and the list would only
    /// grow. That case also needs the offer repeated, because the app stays
    /// broken until it is moved.
    ///
    /// - Parameters:
    ///   - bundleURL: The bundle the user chose to leave in place.
    ///   - defaults: Where declined paths are remembered.
    static func recordDeclinedMove(from bundleURL: URL, defaults: UserDefaults) {
        guard location(of: bundleURL) != .translocated else {
            return
        }

        var paths = declinedPaths(in: defaults)

        guard !paths.contains(bundleURL.path) else {
            return
        }

        paths.append(bundleURL.path)
        defaults.set(paths, forKey: declinedPathsKey)
    }

    /// The bundle paths the user has declined to move from.
    ///
    /// - Parameter defaults: Where declined paths are remembered.
    /// - Returns: The stored paths; empty when none are stored or the stored
    ///   value is not an array of strings.
    private static func declinedPaths(in defaults: UserDefaults) -> [String] {
        defaults.stringArray(forKey: declinedPathsKey) ?? []
    }

    /// Ask, and move if the user agrees.
    ///
    /// Declining must leave the app running exactly where it is — never quit.
    /// A user who says "no" wants to keep using the app, not lose it.
    ///
    /// - Parameters:
    ///   - bundleURL: The bundle to move; the running one by default.
    ///   - onRelaunchFailed: Called on the main thread when the bundle was
    ///     moved but the installed copy did not start, so this copy is the
    ///     only one running and has to carry on.
    ///   - defaults: Where a "Not Now" is remembered, so the same bundle
    ///     path is not offered again.
    /// - Returns: Whether the bundle was moved. False when no move was
    ///   needed, the user declined now or earlier, or the move failed.
    @discardableResult
    public static func offerMoveIfNeeded(bundleURL: URL = Bundle.main.bundleURL,
                                         onRelaunchFailed: @escaping () -> Void = {},
                                         defaults: UserDefaults = .standard) -> Bool {
        guard shouldOfferMove(from: bundleURL, defaults: defaults) else {
            return false
        }

        let alert = NSAlert()
        alert.messageText = "Move Zones to Applications?"
        alert.informativeText =
            "Zones is running from a temporary location. Moving it to your Applications "
            + "folder keeps it available after you eject the disk image, and keeps the "
            + "Accessibility permission you grant it."
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")

        // Zones runs as an accessory, so it is not frontmost by default and an
        // alert can open behind whatever the user is looking at.
        NSApplication.shared.activate(ignoringOtherApps: true)

        guard alert.runModal() == .alertFirstButtonReturn else {
            ZonesLog.info(logPrefix, "user declined the move to /Applications")
            recordDeclinedMove(from: bundleURL, defaults: defaults)

            return false
        }

        return move(from: bundleURL, onRelaunchFailed: onRelaunchFailed)
    }

    /// Install the bundle in /Applications and relaunch from there.
    ///
    /// - Parameters:
    ///   - bundleURL: The bundle to install.
    ///   - onRelaunchFailed: Called when the installed copy did not start.
    ///   - fileManager: The filesystem to work through.
    /// - Returns: Whether the bundle is now installed. On failure the user
    ///   has been told and nothing is left behind.
    private static func move(from bundleURL: URL,
                             onRelaunchFailed: @escaping () -> Void,
                             fileManager: FileManager = .default) -> Bool {
        let bundleName = bundleURL.lastPathComponent
        let destination = Paths.applicationsDirectory.appendingPathComponent(bundleName)

        // Stage beside the destination, then swap. Deleting the installed copy
        // first and then copying would destroy a working installation if the
        // copy failed — leaving the user with no app at all.
        let staging = Paths.applicationsDirectory
            .appendingPathComponent(".\(bundleName).\(Paths.stagingSuffix)-\(UUID().uuidString)")

        do {
            try install(bundleURL, at: destination, stagingAt: staging, fileManager: fileManager)
        } catch {
            discardStagedCopy(at: staging, fileManager: fileManager)
            ZonesLog.error(logPrefix, "move to /Applications failed: \(error)")
            reportFailure("Zones could not move itself",
                          "Drag Zones into your Applications folder manually.")

            return false
        }

        // Before the relaunch, so the installed copy is not itself run
        // translocated. A failure here is logged and does not undo the move.
        removeQuarantine(from: destination, fileManager: fileManager)
        relaunch(at: destination, onFailure: onRelaunchFailed)

        return true
    }

    /// Take the quarantine attribute off an installed bundle and everything
    /// inside it.
    ///
    /// The copy made from a quarantined download keeps the attribute, and
    /// macOS translocates a quarantined app wherever it sits, so the copy in
    /// /Applications would be run from a randomised path just as the
    /// download was.
    ///
    /// - Parameters:
    ///   - bundleURL: The installed bundle.
    ///   - fileManager: The filesystem to walk the bundle through.
    /// - Returns: Whether nothing under the bundle is left quarantined.
    ///   False when an item's attribute could not be removed or the bundle
    ///   could not be walked; each failure has been logged.
    @discardableResult
    static func removeQuarantine(from bundleURL: URL, fileManager: FileManager = .default) -> Bool {
        guard let contents = fileManager.enumerator(at: bundleURL, includingPropertiesForKeys: nil) else {
            ZonesLog.error(logPrefix, "could not list \(bundleURL.path) to remove its quarantine attribute")

            return false
        }

        var isCleared = removeQuarantineAttribute(at: bundleURL)

        for case let itemURL as URL in contents where !removeQuarantineAttribute(at: itemURL) {
            isCleared = false
        }

        return isCleared
    }

    /// Take the quarantine attribute off one item, without following a
    /// symbolic link to whatever it points at.
    ///
    /// - Parameter itemURL: The file, directory or link to clear.
    /// - Returns: Whether the item is now free of the attribute, which
    ///   includes never having had it. A failure has been logged.
    private static func removeQuarantineAttribute(at itemURL: URL) -> Bool {
        guard removexattr(itemURL.path, quarantineAttribute, XATTR_NOFOLLOW) != 0 else {
            return true
        }

        let code = errno

        guard code != ENOATTR else {
            return true
        }

        ZonesLog.error(logPrefix, "quarantine attribute could not be removed from \(itemURL.path): "
                       + String(cString: strerror(code)))

        return false
    }

    /// Copy the bundle to the staging path, then put it at the destination,
    /// replacing an installed copy if there is one.
    ///
    /// - Parameters:
    ///   - bundleURL: The bundle to copy.
    ///   - destination: Where the bundle should end up.
    ///   - staging: Where the copy is made before the swap.
    ///   - fileManager: The filesystem to work through.
    /// - Throws: The filesystem error from the copy, the replacement or the
    ///   move. The staged copy may still exist when this throws.
    private static func install(_ bundleURL: URL,
                                at destination: URL,
                                stagingAt staging: URL,
                                fileManager: FileManager) throws {
        try fileManager.copyItem(at: bundleURL, to: staging)

        if fileManager.fileExists(atPath: destination.path) {
            _ = try fileManager.replaceItemAt(destination, withItemAt: staging)
        } else {
            try fileManager.moveItem(at: staging, to: destination)
        }
    }

    /// Never leave the staging copy behind on failure.
    ///
    /// - Parameters:
    ///   - staging: Where the copy was being made.
    ///   - fileManager: The filesystem to work through.
    private static func discardStagedCopy(at staging: URL, fileManager: FileManager) {
        guard fileManager.fileExists(atPath: staging.path) else {
            return
        }

        do {
            try fileManager.removeItem(at: staging)
        } catch {
            // The staged copy could not be deleted, most likely for the same
            // permissions reason the move itself failed. Carrying on is safe:
            // the move is already being reported as failed, and all that is
            // left is a hidden folder, which this line records the path of.
            ZonesLog.error(logPrefix, "staged copy at \(staging.path) could not be removed: \(error)")
        }
    }

    /// Launch the moved copy, and only then quit this one.
    ///
    /// Terminating regardless of the result would quit the running app even
    /// when the relaunch failed, leaving the user with nothing running.
    ///
    /// - Parameters:
    ///   - url: The installed bundle to launch.
    ///   - onFailure: Called on the main thread when the launch failed.
    private static func relaunch(at url: URL, onFailure: @escaping () -> Void) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true

        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { application, error in
            let failure = application == nil || error != nil ? String(describing: error) : nil

            DispatchQueue.main.async {
                finishRelaunch(failure: failure, onFailure: onFailure)
            }
        }
    }

    /// Quit this copy once the installed one is running, or say why it is not.
    ///
    /// Runs on the main thread: it shows an alert or terminates the app.
    ///
    /// A failed launch leaves this copy as the only one running, so the
    /// caller is told and can start the work it had held back.
    ///
    /// - Parameters:
    ///   - failure: Why the installed copy did not launch, or nil when it did.
    ///   - onFailure: Called after the user has been told the launch failed.
    ///   - report: Seam: shows the failure to the user.
    ///   - terminate: Seam: quits this copy.
    static func finishRelaunch(failure: String?,
                               onFailure: () -> Void,
                               report: (String, String) -> Void = reportFailure,
                               terminate: () -> Void = { NSApplication.shared.terminate(nil) }) {
        if let failure {
            ZonesLog.error(logPrefix, "relaunch from /Applications failed: \(failure)")
            report("Zones was moved but could not restart",
                   "Zones is now in your Applications folder. "
                   + "This copy keeps running until you quit it.")
            onFailure()

            return
        }

        terminate()
    }

    /// Tell the user something went wrong, in front of whatever they are doing.
    ///
    /// - Parameters:
    ///   - message: The alert's headline.
    ///   - detail: What the user can do about it.
    static func reportFailure(_ message: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        NSApplication.shared.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
