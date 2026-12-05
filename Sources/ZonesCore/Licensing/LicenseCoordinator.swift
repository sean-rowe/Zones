import AppKit
import PinyridgeLicensing

/// Everything the app does with a license key: the License pane's model, the
/// `zones://activate?key=…` link from the thanks page, and the check of a
/// remembered license at launch.
///
/// `ZonesController` makes one of these and asks it; the licensing itself is
/// the shared `PinyridgeLicensing` code, and this follows what Tack does with
/// it. Everything here runs on the main thread.
final class LicenseCoordinator {
    /// What an attempt to activate a key came to.
    typealias Outcome = Result<Void, LicenseStore.ActivationError>

    /// What the alert after a link's activation says: a headline and a line
    /// of detail.
    struct Announcement: Equatable {
        let title: String
        let detail: String
    }

    /// The alert's wording. It follows Tack's.
    private enum Text {
        static let licensedTitle = "Zones is licensed — thank you!"
        static let licensedDetail = "This Mac is activated. The same key covers up to 3 Macs."
        static let refusedTitle = "That key was refused"
        static let unreachableTitle = "Could not reach the store"
        static let unreachableDetail = "Check your connection and try again from Settings → License."
    }

    /// The prefix this class's log lines carry.
    private static let logPrefix = "License"

    /// What a link with no scheme or no host is logged as having.
    private static let unknownPart = "?"

    /// The License pane's model.
    let paneModel: LicensePaneModel

    /// Seam: how a link's outcome is told to the user. An alert outside
    /// tests, which cannot answer one.
    var announce: (Outcome) -> Void = LicenseCoordinator.showAlert(for:)

    private let store: LicenseStore
    private let licenseURL: LicenseURL
    private let licenseDidChange: () -> Void

    /// - Parameters:
    ///   - licensing: The license store and the trial clock.
    ///   - clipboard: The clipboard the pane picks a copied key up from.
    ///   - openURL: Opens the page where Zones is bought.
    ///   - licenseDidChange: Called after a license is gained or lost, so the
    ///     status menu's trial line can catch up.
    init(licensing: ZonesLicensing,
         clipboard: LicenseClipboard = .system,
         openURL: @escaping (URL) -> Void,
         licenseDidChange: @escaping () -> Void) {
        store = licensing.store
        licenseURL = LicenseURL(product: licensing.product)
        self.licenseDidChange = licenseDidChange

        paneModel = LicensePaneModel(dependencies: .init(
            store: licensing.store,
            trialManager: licensing.trialManager,
            clipboard: clipboard,
            openURL: openURL,
            licenseDidChange: licenseDidChange
        ))
    }

    /// Answers a link the app was opened with: `zones://activate?key=…`
    /// activates the key it carries and tells the user how that went.
    /// Anything else is ignored.
    ///
    /// - Parameter url: The link.
    /// - Returns: Whether the link was an activate link and was acted on.
    @discardableResult
    func handleLink(_ url: URL) -> Bool {
        // Never the query: that is where the key is.
        ZonesLog.info(Self.logPrefix,
                      "link received: \(url.scheme ?? Self.unknownPart)://\(url.host ?? Self.unknownPart)")

        guard let key = licenseURL.activationKey(from: url) else {
            return false
        }

        store.activate(key: key) { [weak self] outcome in
            self?.finishLinkActivation(with: outcome)
        }

        return true
    }

    /// Asks the store whether a remembered license still stands. Only an
    /// explicit "no" (a refund, a disabled key) drops it; a store that cannot
    /// be reached changes nothing.
    func revalidateRemembered() {
        guard store.isActivated else {
            return
        }

        store.revalidateRemembered { [weak self] isStillLicensed in
            guard !isStillLicensed else {
                return
            }

            ZonesLog.info(Self.logPrefix, "the store no longer honours the remembered license; it was dropped")
            self?.showLicenseChange()
        }
    }

    /// What the alert says about a link's outcome.
    ///
    /// - Parameter outcome: Success, or why the key was not activated.
    /// - Returns: The headline and the detail.
    static func announcement(for outcome: Outcome) -> Announcement {
        switch outcome {
        case .success:
            return Announcement(title: Text.licensedTitle, detail: Text.licensedDetail)

        case .failure(.refused(let reason)):
            return Announcement(title: Text.refusedTitle, detail: reason)

        case .failure(.unreachable):
            return Announcement(title: Text.unreachableTitle, detail: Text.unreachableDetail)
        }
    }

    // MARK: - Private

    /// Shows a link's outcome: the pane and the menu first, when a license
    /// was gained, then the alert.
    ///
    /// - Parameter outcome: Success, or why the key was not activated.
    private func finishLinkActivation(with outcome: Outcome) {
        if case .success = outcome {
            showLicenseChange()
        }

        announce(outcome)
    }

    /// Brings the License pane and the status menu up to date after a
    /// license was gained or lost somewhere other than the pane.
    private func showLicenseChange() {
        paneModel.refresh()
        licenseDidChange()
    }

    /// Tells the user, in an alert, how a link's activation went.
    ///
    /// Zones is a menu bar app with no Dock icon, so it activates itself
    /// first; otherwise the alert would open behind the browser the link was
    /// clicked in.
    ///
    /// - Parameter outcome: Success, or why the key was not activated.
    private static func showAlert(for outcome: Outcome) {
        let announcement = announcement(for: outcome)
        let alert = NSAlert()
        alert.messageText = announcement.title
        alert.informativeText = announcement.detail
        NSApplication.shared.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

extension ZonesController {
    /// Answers a link the app was opened with. Only `zones://activate?key=…`
    /// does anything; see `LicenseCoordinator.handleLink(_:)`.
    ///
    /// - Parameter url: The link.
    /// - Returns: Whether the link was an activate link and was acted on.
    @discardableResult
    public func handleLink(_ url: URL) -> Bool {
        licenseCoordinator.handleLink(url)
    }
}
