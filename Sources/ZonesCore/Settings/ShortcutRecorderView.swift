import AppKit
import Carbon.HIToolbox

public extension Notification.Name {
    /// Posted to suspend the hot key tap while a shortcut is being recorded.
    static let hotKeyInterceptionChanged = Notification.Name("Zones.hotKeyInterceptionChanged")
}

/// A clickable field that records a keyboard shortcut (key combo), asking
/// before it takes a chord other applications commonly own.
public final class ShortcutRecorderView: NSView {
    /// The `userInfo` key of `hotKeyInterceptionChanged` whose Bool says
    /// whether the hot key tap should stand down.
    public static let suspendedUserInfoKey = "suspended"

    /// Sizes and colours of the field.
    private enum Metrics {
        static let fieldSize = NSSize(width: 140, height: 24)
        static let cornerRadius: CGFloat = 4
        /// Half a point, so the one-point border lands on whole pixels.
        static let borderInset: CGFloat = 0.5
        static let fontSize: CGFloat = 12
        static let recordingTintOpacity: CGFloat = 0.15
        /// Halves the spare room to centre the label.
        static let centringDivisor: CGFloat = 2
    }

    /// The font the shortcut is drawn in.
    private static let font = NSFont.systemFont(ofSize: Metrics.fontSize)

    /// What the field shows while it is waiting for a chord.
    private static let recordingPrompt = "Type shortcut..."

    /// Cancels recording and keeps the current shortcut.
    private static let cancelKeyCode = UInt16(kVK_Escape)

    /// Clears the shortcut.
    private static let clearKeyCode = UInt16(kVK_Delete)

    /// The shortcut the field shows.
    public var keyCombo: KeyCombo = .empty {
        didSet {
            needsDisplay = true
        }
    }

    /// Called with the new shortcut when the user records or clears one.
    public var onKeyComboChanged: ((KeyCombo) -> Void)?

    /// Asked before a chord other applications commonly own is recorded,
    /// with the chord and a sentence saying what it would shadow. Returning
    /// false ends the recording and keeps the shortcut the field had. With
    /// no handler the chord is recorded.
    public var confirmShadowedChord: ((KeyCombo, String) -> Bool)?

    /// Whether the field is waiting for a chord.
    public private(set) var isRecording = false

    /// Whether a shadowed-chord confirmation prompt is open.
    private var isConfirming = false
    private var localMonitor: Any?
    private var windowObserver: NSObjectProtocol?

    /// The field's fixed size.
    public override var intrinsicContentSize: NSSize {
        Metrics.fieldSize
    }

    /// Where the drawn shortcut's baseline sits, so a label in a row aligned
    /// on first baselines lines up with the text and not with the field's
    /// bottom edge (a plain view's baseline).
    public override var firstBaselineOffsetFromTop: CGFloat {
        Self.baselineFromTop(inHeight: Metrics.fieldSize.height)
    }

    /// The same baseline, measured from the bottom: the field draws one line.
    public override var lastBaselineOffsetFromBottom: CGFloat {
        Metrics.fieldSize.height - firstBaselineOffsetFromTop
    }

    /// The field takes focus so that losing it can end a recording.
    public override var acceptsFirstResponder: Bool {
        true
    }

    /// A recorder showing no shortcut.
    ///
    /// - Parameter frame: The field's frame in its superview.
    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = Metrics.cornerRadius
    }

    /// The recorder is only ever built in code, so decoding one yields nothing.
    ///
    /// - Parameter coder: The archive, which is not read.
    public required init?(coder: NSCoder) {
        return nil
    }

    /// Draw the field: tinted while recording, with the prompt or the
    /// current shortcut centred in it.
    ///
    /// - Parameter dirtyRect: The area needing redraw; the whole field is drawn.
    public override func draw(_ dirtyRect: NSRect) {
        let background: NSColor = isRecording
            ? .controlAccentColor.withAlphaComponent(Metrics.recordingTintOpacity)
            : .controlBackgroundColor
        background.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: Metrics.cornerRadius, yRadius: Metrics.cornerRadius).fill()

        NSColor.separatorColor.setStroke()
        let border = bounds.insetBy(dx: Metrics.borderInset, dy: Metrics.borderInset)
        NSBezierPath(roundedRect: border, xRadius: Metrics.cornerRadius, yRadius: Metrics.cornerRadius).stroke()

        let label = (isRecording ? Self.recordingPrompt : keyCombo.displayString) as NSString

        let attributes: [NSAttributedString.Key: Any] = [
            .font: Self.font,
            .foregroundColor: isRecording ? NSColor.controlAccentColor : NSColor.labelColor,
        ]

        let labelSize = label.size(withAttributes: attributes)
        let origin = NSPoint(x: (bounds.width - labelSize.width) / Metrics.centringDivisor,
                             y: (bounds.height - Self.lineHeight) / Metrics.centringDivisor)
        label.draw(at: origin, withAttributes: attributes)
    }

    /// Height of one line of the field's font, as AppKit lays text out.
    private static var lineHeight: CGFloat {
        NSLayoutManager().defaultLineHeight(for: font)
    }

    /// The baseline of a line of the field's font centred in a given height.
    ///
    /// - Parameter height: The height the line is centred in.
    /// - Returns: Points from the top of that height down to the baseline.
    private static func baselineFromTop(inHeight height: CGFloat) -> CGFloat {
        (height - lineHeight) / Metrics.centringDivisor + NSLayoutManager().defaultBaselineOffset(for: font)
    }

    /// A click starts recording, and a second click abandons it.
    ///
    /// - Parameter event: The click.
    public override func mouseDown(with event: NSEvent) {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    /// Begin waiting for a chord: take focus, stand the hot key tap down so
    /// the chord reaches this field, and watch key presses until one is
    /// recorded or the window loses key.
    public func startRecording() {
        guard !isRecording else {
            return
        }

        isRecording = true
        needsDisplay = true
        window?.makeFirstResponder(self)

        postHotKeyInterception(suspended: true, sender: self)

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.consumeKeyDown(event)
        }

        windowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            self?.stopRecording()
        }
    }

    /// Stop waiting for a chord and hand key presses back to the hot key tap.
    public func stopRecording() {
        guard isRecording else {
            return
        }

        isRecording = false
        needsDisplay = true
        removeObservers()
        postHotKeyInterception(suspended: false, sender: self)
    }

    /// Losing focus ends a recording, so the hot key tap is never left
    /// suspended by a field nobody is looking at.
    ///
    /// - Returns: What AppKit decides about giving up focus.
    public override func resignFirstResponder() -> Bool {
        if !isConfirming {
            stopRecording()
        }

        return super.resignFirstResponder()
    }

    /// Leaving a window ends a recording, for the same reason losing focus does.
    ///
    /// - Parameter newWindow: The window the field is moving to, if any.
    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        stopRecording()
    }

    /// Act on a key press made while recording.
    ///
    /// Escape cancels, Delete clears the shortcut, bare keys and Shift-only
    /// chords are ignored on non-function keys (they would swallow ordinary
    /// typing system-wide), and anything else becomes the new shortcut.
    /// Function keys F1 through F20 may stand alone or with Shift.
    ///
    /// - Parameter event: The key press.
    public func handleKeyDown(_ event: NSEvent) {
        guard isRecording, !isConfirming else {
            return
        }

        if event.keyCode == Self.cancelKeyCode {
            stopRecording()

            return
        }

        if event.keyCode == Self.clearKeyCode {
            record(.empty)

            return
        }

        let modifiers = event.modifierFlags.intersection(KeyCombo.chordModifiers)
        let combo = KeyCombo(keyCode: event.keyCode, modifierFlags: modifiers.rawValue)

        guard combo.isValidShortcut else {
            return
        }

        if let warning = KeyCombo.shadowingWarning(for: combo),
           let confirm = confirmShadowedChord {
            confirmAndFinish(combo, warning: warning, using: confirm)

            return
        }

        record(combo)
    }

    /// Asks whether to take a shadowed chord after detaching the recorder's
    /// own observers, so a modal prompt becoming key cannot interrupt the
    /// recording mid-dialog, then applies the decision once.
    ///
    /// - Parameters:
    ///   - combo: The shadowed chord to ask about.
    ///   - warning: What the chord is commonly used for.
    ///   - confirm: The handler returning true to accept the chord.
    private func confirmAndFinish(_ combo: KeyCombo,
                                  warning: String,
                                  using confirm: (KeyCombo, String) -> Bool) {
        removeObservers()
        isConfirming = true
        let accepted = confirm(combo, warning)
        isConfirming = false

        guard isRecording else {
            return
        }

        if accepted {
            record(combo)
        } else {
            stopRecording()
        }
    }

    /// Take a key press for the recorder and keep it from the rest of the app.
    ///
    /// - Parameter event: The key press the local monitor saw.
    /// - Returns: Always nil, which tells AppKit the event has been consumed;
    ///   otherwise the chord being recorded would also fire as a menu shortcut.
    private func consumeKeyDown(_ event: NSEvent) -> NSEvent? {
        handleKeyDown(event)

        return nil
    }

    /// Adopt a shortcut, tell the owner, and end the recording.
    ///
    /// - Parameter combo: The new shortcut, or `.empty` to clear it.
    private func record(_ combo: KeyCombo) {
        keyCombo = combo
        onKeyComboChanged?(combo)
        stopRecording()
    }

    /// Remove the key monitor and the window observer, if they are installed.
    private func removeObservers() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }

        if let windowObserver {
            NotificationCenter.default.removeObserver(windowObserver)
        }

        localMonitor = nil
        windowObserver = nil
    }

    /// Tell the hot key tap to stand down or resume.
    ///
    /// - Parameters:
    ///   - suspended: Whether the tap should stop intercepting keys.
    ///   - sender: The notification's object; nil when posting from `deinit`.
    private func postHotKeyInterception(suspended: Bool, sender: ShortcutRecorderView?) {
        NotificationCenter.default.post(
            name: .hotKeyInterceptionChanged,
            object: sender,
            userInfo: [Self.suspendedUserInfoKey: suspended]
        )
    }

    deinit {
        removeObservers()

        if isRecording {
            // No sender here: a notification holding `self` would retain an
            // object that is already being torn down, and anything that kept
            // the notification past this call would be left with a dead view.
            postHotKeyInterception(suspended: false, sender: nil)
        }
    }
}
