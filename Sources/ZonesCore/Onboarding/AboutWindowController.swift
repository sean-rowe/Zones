import AppKit

/// The documents Zones is sold and used under.
///
/// Held here rather than as loose strings at each call site so there is one
/// answer to "what has the buyer agreed to, and where does it live" — the
/// About card lists these, and anything else that needs to point at them
/// points at the same list.
///
/// They live on the website rather than inside the bundle: a licence agreement
/// that can only be corrected by shipping a new build is one that stays wrong
/// in every copy already installed.
public enum LegalDocument: String, CaseIterable {
    case license
    case privacy
    case terms
    case acknowledgements

    /// What the button says.
    public var title: String {
        switch self {
        case .license: return "License Agreement"
        case .privacy: return "Privacy Policy"
        case .terms: return "Terms of Purchase"
        case .acknowledgements: return "Acknowledgements"
        }
    }

    /// The canonical host, which is zones.pinyridgelabs.com
    private static let site = "https://zones.pinyridgelabs.com/"

    /// The document's page under the canonical host.
    private var path: String {
        switch self {
        case .license: return "eula"
        case .privacy: return "privacy"
        case .terms: return "terms"
        case .acknowledgements: return "acknowledgements"
        }
    }

    /// Where the document is published.
    ///
    /// Optional only because `URL(string:)` is: every part is a constant in
    /// this file, so nil would mean one of those constants is malformed.
    public var url: URL? {
        URL(string: Self.site + path + "/")
    }
}

/// The About card: what this copy of Zones is, who made it, and every document
/// it is used under.
///
/// A menu bar app has no application menu of its own, so there was nowhere at
/// all for a version number or a licence agreement to live — the status menu
/// went from "Check for Updates…" straight to Help. Someone asked to agree to
/// terms at purchase should be able to read them again afterwards without
/// going looking for the website.
public final class AboutWindowController: NSObject {
    /// Sizes, spacings and fonts of the card.
    private enum Metrics {
        /// The width the window is created at; the content's fitting size
        /// replaces both dimensions before it is shown.
        static let initialContentSize = NSSize(width: 380, height: 100)
        static let lineSpacing: CGFloat = 6
        static let iconSide: CGFloat = 72
        static let spacingBelowIcon: CGFloat = 12
        static let spacingBelowTagline: CGFloat = 16
        static let spacingAboveCopyright: CGFloat = 14
        static let nameFontSize: CGFloat = 17
        static let versionFontSize: CGFloat = 11
        static let taglineFontSize: CGFloat = 12
        static let buttonFontSize: CGFloat = 11
        static let copyrightFontSize: CGFloat = 10
        /// Two rows of two, so four documents do not make one long line that
        /// pushes the card wider than the icon needs it to be.
        static let documentsPerRow = 2
    }

    /// Info.plist keys the version line is read from, and what stands in for
    /// them where there is no Info.plist.
    private enum BundleVersion {
        static let shortVersionKey = "CFBundleShortVersionString"
        static let buildKey = "CFBundleVersion"
        static let missingShortVersion = "dev"
        static let missingBuild = "0"
    }

    /// Tag on every log line this type writes.
    private static let logPrefix = "Zones"

    /// The card's window, once it has been shown.
    internal private(set) var window: NSWindow?

    /// Seam: production opens the URL; a test records it.
    public var openURLHandler: (URL) -> Void = { NSWorkspace.shared.open($0) }

    /// Seam: the bundle answers in a built app, and answers nothing in a test
    /// binary, where the version would otherwise read as "dev".
    public var versionProvider: () -> (short: String, build: String) = AboutWindowController.bundleVersion

    /// Every document the card offers, in the order it offers them.
    public var documents: [LegalDocument] {
        LegalDocument.allCases
    }

    /// What the card says this copy is.
    public var versionLine: String {
        let version = versionProvider()

        return "Version \(version.short) (\(version.build))"
    }

    /// Who owns Zones, as the card's last line.
    public static let copyrightLine = "© 2026 Pinyridge Labs"

    /// How far the card's contents sit from its edges.
    public static let padding = (top: CGFloat(24), left: CGFloat(24),
                                 bottom: CGFloat(20), right: CGFloat(24))

    /// The gap between two document buttons in a row.
    public static let buttonSpacing: CGFloat = 10

    /// A controller that has not built its window yet.
    public override init() {
        super.init()
    }

    /// Show the card, building it the first time and bringing the same
    /// window forward every time after.
    public func show() {
        let card = window ?? makeWindow()
        window = card
        card.makeKeyAndOrderFront(nil)
        NSApp?.activate(ignoringOtherApps: true)
    }

    /// Open the document whose button was pressed.
    ///
    /// - Parameter sender: The button, whose identifier names the document.
    @objc public func openDocument(_ sender: NSButton) {
        guard let identifier = sender.identifier?.rawValue,
              let document = LegalDocument(rawValue: identifier) else {
            return
        }

        open(document)
    }

    /// Open a document where it is published.
    ///
    /// - Parameter document: The document to open.
    public func open(_ document: LegalDocument) {
        guard let url = document.url else {
            ZonesLog.error(Self.logPrefix, "no valid URL for the \(document.rawValue) document")

            return
        }

        openURLHandler(url)
    }

    /// The running bundle's version and build.
    ///
    /// - Returns: The Info.plist values, or "dev" and "0" where there is no
    ///   Info.plist to read them from.
    private static func bundleVersion() -> (short: String, build: String) {
        let info = Bundle.main.infoDictionary
        let short = info?[BundleVersion.shortVersionKey] as? String ?? BundleVersion.missingShortVersion
        let build = info?[BundleVersion.buildKey] as? String ?? BundleVersion.missingBuild

        return (short, build)
    }

    /// Build the card's window, sized to its content and centred.
    ///
    /// - Returns: The window, not yet on screen.
    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Metrics.initialContentSize),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )

        window.title = "About Zones"
        window.isReleasedWhenClosed = false

        let content = makeContentStack()
        window.contentView = makePaddedContainer(for: content)

        let fits = content.fittingSize
        window.setContentSize(NSSize(width: fits.width + Self.padding.left + Self.padding.right,
                                     height: fits.height + Self.padding.top + Self.padding.bottom))
        window.center()

        return window
    }

    /// Build the card's column: icon, name, version, tagline, the document
    /// buttons and the copyright line.
    ///
    /// - Returns: The column, with nothing constraining it to a superview yet.
    private func makeContentStack() -> NSStackView {
        let content = NSStackView()
        content.orientation = .vertical
        content.alignment = .centerX
        content.spacing = Metrics.lineSpacing
        content.translatesAutoresizingMaskIntoConstraints = false

        addIcon(to: content)
        content.addArrangedSubview(makeLabel("Zones", font: .systemFont(ofSize: Metrics.nameFontSize, weight: .semibold),
                                             color: .labelColor))
        content.addArrangedSubview(makeLabel(versionLine, font: .systemFont(ofSize: Metrics.versionFontSize),
                                             color: .secondaryLabelColor))

        let tagline = makeLabel("FancyZones for macOS — arrange your windows into tailored zones.",
                                font: .systemFont(ofSize: Metrics.taglineFontSize),
                                color: .secondaryLabelColor)
        content.addArrangedSubview(tagline)
        content.setCustomSpacing(Metrics.spacingBelowTagline, after: tagline)

        addDocumentButtons(to: content)

        // Whatever ends up directly above the copyright line gets the wider gap.
        if let aboveCopyright = content.arrangedSubviews.last {
            content.setCustomSpacing(Metrics.spacingAboveCopyright, after: aboveCopyright)
        }

        content.addArrangedSubview(makeLabel(Self.copyrightLine, font: .systemFont(ofSize: Metrics.copyrightFontSize),
                                             color: .tertiaryLabelColor))

        return content
    }

    /// Put the application icon at the top of the card, when there is one.
    ///
    /// - Parameter content: The card's column.
    private func addIcon(to content: NSStackView) {
        guard let icon = NSApp?.applicationIconImage else {
            return
        }

        let well = NSImageView(image: icon)
        well.imageScaling = .scaleProportionallyUpOrDown
        well.widthAnchor.constraint(equalToConstant: Metrics.iconSide).isActive = true
        well.heightAnchor.constraint(equalToConstant: Metrics.iconSide).isActive = true
        content.addArrangedSubview(well)
        content.setCustomSpacing(Metrics.spacingBelowIcon, after: well)
    }

    /// Build one line of the card's text.
    ///
    /// - Parameters:
    ///   - text: What the line says.
    ///   - font: The line's font.
    ///   - color: The line's colour.
    /// - Returns: A non-editable label.
    private func makeLabel(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = color

        return label
    }

    /// Add one button per document, in rows, all as wide as the widest so
    /// the rows line up.
    ///
    /// - Parameter content: The card's column.
    private func addDocumentButtons(to content: NSStackView) {
        var buttons: [NSButton] = []

        for rowStart in stride(from: 0, to: documents.count, by: Metrics.documentsPerRow) {
            let rowEnd = min(rowStart + Metrics.documentsPerRow, documents.count)
            let rowButtons = documents[rowStart..<rowEnd].map(makeButton(for:))

            let row = NSStackView(views: rowButtons)
            row.orientation = .horizontal
            row.spacing = Self.buttonSpacing
            content.addArrangedSubview(row)
            buttons.append(contentsOf: rowButtons)
        }

        let widest = buttons.map(\.fittingSize.width).max() ?? 0

        for button in buttons {
            button.widthAnchor.constraint(equalToConstant: widest).isActive = true
        }
    }

    /// Build the button that opens one document.
    ///
    /// - Parameter document: The document the button opens.
    /// - Returns: A button identified by the document's raw value, which is
    ///   how `openDocument(_:)` knows which one was pressed.
    private func makeButton(for document: LegalDocument) -> NSButton {
        let button = NSButton(title: document.title, target: self,
                              action: #selector(openDocument(_:)))
        button.bezelStyle = .rounded
        button.font = .systemFont(ofSize: Metrics.buttonFontSize)
        button.identifier = NSUserInterfaceItemIdentifier(document.rawValue)

        return button
    }

    /// Wrap the card's column in a view that holds it `padding` in from
    /// every edge.
    ///
    /// - Parameter content: The card's column.
    /// - Returns: The view to use as the window's content.
    private func makePaddedContainer(for content: NSStackView) -> NSView {
        let container = NSView()
        container.addSubview(content)

        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: container.topAnchor,
                                         constant: Self.padding.top),
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor,
                                             constant: Self.padding.left),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor,
                                              constant: -Self.padding.right),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor,
                                            constant: -Self.padding.bottom),
        ])

        return container
    }
}
