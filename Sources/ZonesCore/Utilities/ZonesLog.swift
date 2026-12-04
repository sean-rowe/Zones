import Foundation
import os

/// Logging with a stable subsystem so Console can filter on Zones alone.
///
/// Prefixes match the layer doing the work, following Tack's convention:
/// `[Zones]` general, `[Snap]` window snapping, `[Drag]` drag detection,
/// `[Overlay]` the zone overlays.
public enum ZonesLog {
    private static let subsystem = "com.pinyridgelabs.Zones"
    private static let category = "general"
    private static let log = Logger(subsystem: subsystem, category: category)

    /// Records something that happened as intended and is worth seeing when
    /// reading back what the app did.
    ///
    /// - Parameters:
    ///   - prefix: The layer doing the work, without brackets.
    ///   - message: What happened. Logged in the clear, so it must not carry
    ///     anything private.
    public static func info(_ prefix: String, _ message: String) {
        log.info("[\(prefix, privacy: .public)] \(message, privacy: .public)")
    }

    /// Records something that went wrong, or that had to be put right.
    ///
    /// - Parameters:
    ///   - prefix: The layer doing the work, without brackets.
    ///   - message: What went wrong. Logged in the clear, so it must not
    ///     carry anything private.
    public static func error(_ prefix: String, _ message: String) {
        log.error("[\(prefix, privacy: .public)] \(message, privacy: .public)")
    }
}
