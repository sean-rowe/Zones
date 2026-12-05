import AppKit
import PinyridgeLicensing

/// The clipboard, as the License pane needs it: what it holds and whether it
/// has changed since it was last looked at.
struct LicenseClipboard {
    /// The clipboard's text, or nil when it holds none.
    var read: () -> String?

    /// A number that changes each time something new is copied.
    var changeCount: () -> Int

    /// What an unread clipboard's change count is taken to be in a test run.
    private static let untouchedChangeCount = 0

    /// The real clipboard. A test run never reads it: the pane's tests give
    /// their own, and any other test that builds the pane sees an empty one.
    static let system = LicenseClipboard(
        read: { RuntimeEnvironment.isRunningTests ? nil : NSPasteboard.general.string(forType: .string) },
        changeCount: { RuntimeEnvironment.isRunningTests ? untouchedChangeCount : NSPasteboard.general.changeCount }
    )
}

/// What the License pane shows and does, with no view attached.
///
/// The pane draws this and forwards its clicks here; tests drive it directly,
/// so nothing about the trial, the key, the store's answer or the clipboard
/// needs a window to be checked. Everything here runs on the main thread: the
/// pane calls it from its actions and the license store answers there.
final class LicensePaneModel {
    /// What the pane says. The wording follows Tack's License pane.
    enum Text {
        static let licensed = "Licensed — thank you!"
        static let oneDayLeft = "Trial: 1 day left"
        static let trialExpired = "Trial expired — a license brings snapping back"
        static let keyMissing = "Paste the key from your purchase email first."
        static let checking = "Checking with the store…"
        static let unreachable = "Could not reach the store — check your connection and try again."
        static let noFeedback = ""

        /// The status line while more than one day of trial is left.
        ///
        /// - Parameter days: The days of trial left.
        /// - Returns: The line.
        static func daysLeft(_ days: Int) -> String {
            "Trial: \(days) days left"
        }

        /// What is said when the store turns a key down.
        ///
        /// - Parameter reason: The store's own reason.
        /// - Returns: The line, ending with that reason.
        static func refused(_ reason: String) -> String {
            "The store refused this key: \(reason)"
        }
    }

    /// The days of trial left that read in the singular.
    private static let singleDay = 1

    /// What the model reads and calls outside itself.
    struct Dependencies {
        /// Activates a key and remembers, or forgets, the activation.
        var store: LicenseStore

        /// Says whether the install is in its trial, past it or licensed.
        var trialManager: TrialManager

        /// The clipboard a copied key is picked up from.
        var clipboard: LicenseClipboard = .system

        /// Opens the page where Zones is bought.
        var openURL: (URL) -> Void

        /// Called after a key is activated or the license is forgotten, so
        /// whatever else shows the trial (the status menu) can catch up.
        var licenseDidChange: () -> Void = {}
    }

    /// The status line: days left, expired, or licensed.
    private(set) var statusText = Text.noFeedback

    /// What the last attempt to activate came to, or nothing.
    private(set) var feedbackText = Text.noFeedback

    /// Whether the key field and the Activate button are shown.
    private(set) var takesKey = false

    /// Whether the Buy button is shown.
    private(set) var offersPurchase = false

    /// Whether the button that forgets the license is shown.
    private(set) var offersDeactivation = false

    /// Whether the store is being asked about a key right now.
    private(set) var isActivating = false

    /// The key in the field, as typed, pasted or picked off the clipboard.
    var enteredKey = ""

    /// Called whenever something the pane shows has changed.
    var onChange: () -> Void = {}

    private let dependencies: Dependencies
    private let licenseURL: LicenseURL

    /// The clipboard change count already looked at, so each copy is read once.
    private var inspectedClipboardChangeCount: Int?

    /// - Parameter dependencies: The store, the trial clock, the clipboard and
    ///   the ways out to the browser and the status menu.
    init(dependencies: Dependencies) {
        self.dependencies = dependencies
        licenseURL = LicenseURL(product: dependencies.store.product)
        refresh()
    }

    /// Makes the model say what is true right now.
    ///
    /// The clipboard is not looked at here: this runs at launch and whenever
    /// Settings opens on any tab, and reading the clipboard then would be
    /// reading it behind the user's back. `paneBecameVisible()` does that.
    func refresh() {
        switch dependencies.trialManager.state {
        case .licensed:
            // Whatever an earlier attempt said no longer applies.
            feedbackText = Text.noFeedback
            show(status: Text.licensed, isLicensed: true)

        case .trial(let days):
            show(status: days == Self.singleDay ? Text.oneDayLeft : Text.daysLeft(days), isLicensed: false)

        case .trialExpired:
            show(status: Text.trialExpired, isLicensed: false)
        }

        onChange()
    }

    /// Brings the model up to date for a user who is now looking at the
    /// License tab, and offers a key sitting on the clipboard.
    func paneBecameVisible() {
        offerClipboardKey()
        refresh()
    }

    /// Asks the store to activate the key in the field.
    func activate() {
        guard !isActivating else {
            return
        }

        guard !enteredKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            feedbackText = Text.keyMissing
            onChange()

            return
        }

        feedbackText = Text.checking
        isActivating = true
        onChange()

        dependencies.store.activate(key: enteredKey) { [weak self] result in
            self?.finishActivating(with: result)
        }
    }

    /// Opens the page where Zones is bought.
    func buy() {
        dependencies.openURL(dependencies.store.product.store.checkoutURL)
    }

    /// Forgets the license on this Mac. The store is not told: the seat stays
    /// taken there until support frees it, exactly as with Tack.
    func deactivate() {
        dependencies.store.deactivate()
        feedbackText = Text.noFeedback
        refresh()
        dependencies.licenseDidChange()
    }

    // MARK: - Private

    /// Sets the status line and which controls are shown.
    ///
    /// - Parameters:
    ///   - status: The status line.
    ///   - isLicensed: Whether the install holds a license; a licensed install
    ///     is offered only the way to forget it.
    private func show(status: String, isLicensed: Bool) {
        statusText = status
        takesKey = !isLicensed
        offersPurchase = !isLicensed
        offersDeactivation = isLicensed
    }

    /// Records what the store said about the key.
    ///
    /// - Parameter result: Success, or why the key was not activated.
    private func finishActivating(with result: Result<Void, LicenseStore.ActivationError>) {
        isActivating = false

        // A link may have licensed the install while this request was out;
        // a refusal of the typed key is then beside the point.
        if case .failure = result, dependencies.trialManager.state == .licensed {
            refresh()

            return
        }

        switch result {
        case .success:
            feedbackText = Text.noFeedback
            refresh()
            dependencies.licenseDidChange()

        case .failure(.refused(let reason)):
            feedbackText = Text.refused(reason)
            onChange()

        case .failure(.unreachable):
            feedbackText = Text.unreachable
            onChange()
        }
    }

    /// Puts a key sitting on the clipboard into an empty field, so the buyer
    /// who just copied it off the thanks page finds it waiting.
    ///
    /// Only text shaped exactly like a Zones key qualifies. The clipboard is
    /// read once per copy, not on every refresh: reading it is visible to the
    /// user on current macOS, and re-reading unprompted reads as snooping.
    private func offerClipboardKey() {
        guard takesKey, enteredKey.isEmpty else {
            return
        }

        let changeCount = dependencies.clipboard.changeCount()

        guard changeCount != inspectedClipboardChangeCount else {
            return
        }

        inspectedClipboardChangeCount = changeCount

        guard let copied = dependencies.clipboard.read()?
            .trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
              licenseURL.looksLikeLicenseKey(copied)
        else {
            return
        }

        enteredKey = copied
    }
}
