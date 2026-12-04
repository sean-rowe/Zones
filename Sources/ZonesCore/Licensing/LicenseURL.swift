import Foundation

/// The `zones://activate?key=…` link the thanks page offers, so the Mac that
/// just bought a license never has to retype it.
public enum LicenseURL {
    /// The scheme and host of a published activate link, and the name of the
    /// query item that carries the key.
    private static let scheme = "zones"
    private static let activateHost = "activate"
    private static let keyQueryItem = "key"

    /// What a Zones key looks like: the prefix, then three groups of four
    /// characters from an alphabet without the easily confused I, O, 0 and 1.
    private static let keyPattern = #"^ZONE[S]?(-[A-HJ-NP-Z2-9]{4}){3}$"#

    /// The key an activate link carries.
    ///
    /// - Parameter url: The link the app was opened with.
    /// - Returns: The key, upper-cased, or nil for anything that is not a
    ///   well-formed activate link.
    public static func activationKey(from url: URL) -> String? {
        // The path has to be empty: `zones://activate/anything?key=` is not a
        // link this app publishes, and accepting it widens what a handler for
        // this scheme can be talked into doing.
        guard url.scheme?.lowercased() == scheme,
              url.host?.lowercased() == activateHost,
              url.path.isEmpty || url.path == "/",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let key = items.first(where: { $0.name == keyQueryItem })?.value
        else {
            return nil
        }

        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        return looksLikeLicenseKey(trimmed) ? trimmed : nil
    }

    /// Whether a string has the shape of a Zones key. Pasteboard pre-fill uses
    /// this too — clipboard junk must never land in the field.
    ///
    /// - Parameter candidate: The string to check, already trimmed and upper-cased.
    /// - Returns: Whether it has the shape of a key.
    public static func looksLikeLicenseKey(_ candidate: String) -> Bool {
        candidate.range(of: keyPattern,
                        options: .regularExpression) != nil
    }
}
