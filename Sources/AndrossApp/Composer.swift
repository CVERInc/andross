import AppKit
import SwiftUI
import Carbon.HIToolbox
import AndrossCore

/// Typing into the phone with the Mac's own input method.
///
/// The phone hears keys, not text: the key monitor in ScreenAppView reads each
/// one before any input method has composed anything, which is right for
/// plain letters and useless for Chinese or Japanese. So when the Mac's
/// current input source is one that composes, the first key opens this
/// instead — an ordinary Mac text field laid over the phone's screen. The
/// input method composes into it, and Return puts the finished text on the
/// phone in one piece.
///
/// AppKit all the way down, not SwiftUI: the phone's screen is covered by an
/// NSView that takes every click, and anything SwiftUI draws over that view
/// is seen but not clicked.
@MainActor
final class Composer: NSObject, NSTextViewDelegate {
    static let shared = Composer()

    private(set) var isOpen = false
    /// Where the finished text goes. Set by the screen while it is streaming.
    var send: ((String) -> Void)?
    fileprivate weak var host: ComposerHostView?

    /// Text the field held when the window was hidden or minimised, or the
    /// stream stopped, with the field open. It is back in the field the next
    /// time it opens. Leaving on purpose drops it (`forget`): it was written
    /// for one place on the phone, and nothing here knows which.
    private var draft = ""
    /// The key that closed the field, until it is let go. Held a moment too
    /// long, Return would otherwise go on as Enter on the phone, which in a
    /// chat sends the message, and Esc as Back.
    private var closedBy: UInt16?
    /// A click closed the field, and the same run of clicks may not be over.
    private var closedByClick = false
    /// The field's own, emptied when it closes: the window's would carry
    /// steps from a text that has been sent into the next one.
    private let undo = UndoManager()

    /// Whether the Mac's current input source composes — pinyin, zhuyin, kana —
    /// as opposed to a layout whose keys are the letters printed on them.
    ///
    /// Two marks, both the system's own: it is not a keyboard layout, and it
    /// cannot type ASCII. Either alone is wrong. Russian, Greek, Thai cannot
    /// type ASCII and compose nothing; the Roman mode of the Japanese input
    /// method is not a layout and types plain letters. Not covered: an input
    /// method that composes and can type ASCII, as Vietnamese Telex does.
    /// Its keys go to the phone as they are, as they did before.
    static func inputSourceComposes() -> Bool {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let ascii = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsASCIICapable),
              let type = TISGetInputSourceProperty(source, kTISPropertyInputSourceType)
        else { return false }
        let isLayout = CFEqual(Unmanaged<CFString>.fromOpaque(type).takeUnretainedValue(), kTISTypeKeyboardLayout)
        let typesASCII = CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(ascii).takeUnretainedValue())
        return !isLayout && !typesASCII
    }

    /// Opens the field, gives it the keyboard, and hands it the key that
    /// caused this, so that key is the first one composed.
    ///
    /// The input context is activated by hand first. Becoming first responder
    /// does not do that in time: without the call the field opened and the
    /// key was gone — the first letter of every message, found by hand and
    /// then measured both ways (with the line: "n" is composed; without it:
    /// the field is empty).
    func open(with event: NSEvent) -> Bool {
        guard !isOpen, send != nil, let host, let window = host.window, window.isKeyWindow else { return false }
        closedByClick = false
        host.isHidden = false
        host.needsLayout = true
        guard window.makeFirstResponder(host.textView) else {
            host.isHidden = true
            return false
        }
        isOpen = true
        closedBy = nil
        // Set every time, kept text or none: whatever an input method wrote
        // into the hidden field after it closed goes with this.
        host.textView.string = draft
        host.textView.setSelectedRange(NSRange(location: (draft as NSString).length, length: 0))
        draft = ""
        host.textView.inputContext?.activate()
        host.textView.keyDown(with: event)
        return true
    }

    /// True for the repeats of the key that closed the field. The first key
    /// pressed afresh ends it.
    func swallowsRepeat(of event: NSEvent) -> Bool {
        guard let key = closedBy else { return false }
        if event.isARepeat, event.keyCode == key { return true }
        closedBy = nil
        return false
    }

    /// Gives the keyboard back to the field if something took it: while the
    /// field is open every key is meant for it, and one that went elsewhere
    /// would reach neither the field nor the phone.
    func refocus() {
        guard isOpen, let host, let window = host.window, window.firstResponder !== host.textView else { return }
        window.makeFirstResponder(host.textView)
        host.textView.inputContext?.activate()   // as in `open`: not done in time otherwise
    }

    /// A double click on Send, or on the dimmed phone, is one click that closes
    /// the field and a second that finds the phone under it: on Android's
    /// keyboard, as likely as not, whose own Enter is down there. So after a
    /// click has closed the field, the clicks that belong to the same run of
    /// clicks go nowhere. The mouse's form of `swallowsRepeat`.
    func swallowsClick(_ event: NSEvent) -> Bool {
        guard closedByClick else { return false }
        if event.clickCount > 1 { return true }
        closedByClick = false
        return false
    }

    /// Closes the field and keeps its text for the next time: for when it is
    /// not the user who closed it.
    func suspend() {
        shut(keepingText: true)
    }

    /// Closes the field and drops its text, kept text included: the user is
    /// going somewhere else on the phone.
    func forget() {
        shut(keepingText: false)
        draft = ""
    }

    /// Esc, the Cancel button, or a click on the dimmed phone: closes the
    /// field and drops what was in it.
    func cancel() {
        shut(keepingText: false)
    }

    /// Return, or the Send button.
    @objc func commit() {
        guard isOpen, let host else { return }
        // Only the button gets here in mid-composition: Return is the input
        // method's then. What is being composed is taken as it stands.
        if host.textView.hasMarkedText() {
            host.textView.unmarkText()
            host.textView.inputContext?.discardMarkedText()
        }
        let text = host.textView.string
        let deliver = send
        shut(keepingText: false)
        if !text.isEmpty { deliver?(text) }
    }

    private func shut(keepingText: Bool) {
        guard isOpen else { return }
        isOpen = false
        if let event = NSApp.currentEvent {
            if event.type == .keyDown { closedBy = event.keyCode }
            if event.type == .leftMouseUp || event.type == .leftMouseDown { closedByClick = true }
        }
        guard let host else { return }
        host.releasePresses()
        let view = host.textView
        // What was still being composed is not text yet: it goes, kept or
        // not. Worked out before the input method is told, while the range
        // still points at what it was read from.
        var text = view.string as NSString
        let marked = view.markedRange()
        if marked.location != NSNotFound, NSMaxRange(marked) <= text.length {
            text = text.replacingCharacters(in: marked, with: "") as NSString
        }
        draft = keepingText ? text as String : ""
        view.inputContext?.discardMarkedText()
        view.unmarkText()
        view.string = ""
        undo.removeAllActions()
        host.isHidden = true
        if host.window?.firstResponder === view { host.window?.makeFirstResponder(nil) }
    }

    // MARK: NSTextViewDelegate

    func undoManager(for view: NSTextView) -> UndoManager? { undo }

    /// The input method has first claim on every key. What arrives here is
    /// what it had no use for, so Return while choosing a candidate chooses
    /// the candidate and never reaches this.
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        // A key held down sends and cancels once. Without this, Esc held to
        // drop a composition goes on to drop the whole text, and Return held
        // to take a candidate goes on to send.
        let held: Bool = {
            guard let event = NSApp.currentEvent, event.type == .keyDown else { return false }
            return event.isARepeat
        }()
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                breakLine(in: textView)
            } else if !held {
                commit()
            }
            return true
        case #selector(NSResponder.insertLineBreak(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            // The other bindings for a line break. Left to the text view, one
            // of them puts in a line separator the phone has no use for.
            breakLine(in: textView)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            if !held { cancel() }
            return true
        case #selector(NSResponder.complete(_:)):
            // Esc can arrive under this name, and so do F5 and Option-Esc,
            // which ask for a word to be completed: only Esc closes.
            if !held, let event = NSApp.currentEvent, event.type == .keyDown, event.keyCode == 53,
               !event.modifierFlags.contains(.option) {
                cancel()
            }
            return true
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)),
             #selector(NSWindow.selectNextKeyView(_:)), #selector(NSWindow.selectPreviousKeyView(_:)):
            return true   // nowhere to go: the keyboard stays in the field
        default:
            return false
        }
    }

    private func breakLine(in textView: NSTextView) {
        textView.insertText("\n", replacementRange: textView.selectedRange())
    }

    func textDidChange(_ notification: Notification) {
        host?.needsLayout = true
    }
}

/// The dimmed phone, and over the part of it where Android's keyboard sits,
/// a field to type in with two buttons under it.
final class ComposerHostView: NSView {
    let textView = NSTextView()
    private let scroll = NSScrollView()
    private let dim = FillView(.black.withAlphaComponent(0.45))
    /// The radius of the phone screen's corners, and how far this view
    /// reaches past the screen on every side (see where it is laid over the
    /// screen): what the panel's own corners are worked out from.
    var screenCorner: CGFloat = 0 { didSet { if screenCorner != oldValue { needsLayout = true } } }
    var outset: CGFloat = 0 { didSet { if outset != oldValue { needsLayout = true } } }
    /// A colour of its own and not a material: a material takes its tone from
    /// the phone behind it, and over a white page it left white text on pale
    /// grey. And all of the colour: at 97% in the build that was photographed
    /// it came out at about 80 (read off the pixels), and Android's keyboard
    /// showed through it.
    private let panel = FillView(NSColor(calibratedWhite: 0.11, alpha: 1))
    private let well = FillView(.white.withAlphaComponent(0.1))
    /// The two ways out, each named with its key, so nothing has to explain
    /// them.
    private let cancelButton = ActionButton(title: "Cancel", symbol: "escape", symbolLeads: true,
                                            fill: NSColor(calibratedWhite: 1, alpha: 0.14), ink: .white) {
        Composer.shared.cancel()
    }
    private let sendButton = ActionButton(title: "Send", symbol: "return", symbolLeads: false,
                                          fill: ComposerHostView.green, ink: .black) {
        Composer.shared.commit()
    }

    static let green = NSColor(calibratedRed: 0x3D / 255, green: 0xDC / 255, blue: 0x84 / 255, alpha: 1)
    private static let font = NSFont.systemFont(ofSize: 15)
    /// How much of the phone's height the panel takes: about what Android's
    /// keyboard takes (835 of 2400 pixels on the phone this was measured on),
    /// which is the part of the screen nobody needs while typing on a Mac.
    private static let share: CGFloat = 0.36
    /// Room for two whole lines in the field when the phone lies on its side.
    private static let leastHeight: CGFloat = 168
    /// One space on every side of what is in the panel: uneven, the narrower
    /// side reads as a mistake. 20, because the buttons are capsules, as
    /// Apple's buttons now are, and a capsule's end sits well in a round
    /// corner only when it turns about the corner's own centre: its radius
    /// is the corner's less this space, and its height twice that. On a
    /// screen with corners of 45 that is 25 and 50.
    private static let inset: CGFloat = 20
    private static let gap: CGFloat = 10
    /// For a screen whose corners are too square or too round to take the
    /// buttons' height from.
    private static let cornerRange: ClosedRange<CGFloat> = 22...28

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        appearance = NSAppearance(named: .darkAqua)
        // The phone goes dark behind the field: what is typed now is not
        // going to it yet.
        addSubview(dim)
        addSubview(panel)
        panel.addSubview(well)

        textView.delegate = Composer.shared
        textView.font = Self.font
        textView.textColor = .white
        textView.insertionPointColor = Self.green
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.textContainerInset = NSSize(width: 0, height: 0)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.setAccessibilityLabel("Text for the phone")

        scroll.documentView = textView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.borderType = .noBorder
        well.addSubview(scroll)

        panel.addSubview(cancelButton)
        panel.addSubview(sendButton)

        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// A click on the dimmed phone is Cancel, as a tap beside a sheet is on an
    /// iPhone, and it stops there: the phone does not get it. A click on the
    /// panel beside the field and the buttons only makes sure the field still
    /// has the keyboard.
    ///
    /// A click, and not a drag: somebody who drags there is trying to scroll
    /// the chat behind, and should not lose a long text for it. ⌘-drag moves
    /// the window, as it does on the phone itself.
    private var pressedOutsideAt: NSPoint?
    private static let clickSlop: CGFloat = 4

    /// Outside the panel's shape, which is not all of its frame: beside its
    /// round upper corners the phone shows.
    private func isOutside(_ point: NSPoint) -> Bool {
        !panel.corners.path(in: panel.bounds).contains(panel.convert(point, from: self))
    }

    override func mouseDown(with event: NSEvent) {
        pressedOutsideAt = nil
        let point = convert(event.locationInWindow, from: nil)
        guard isOutside(point) else {
            Composer.shared.refocus()
            return
        }
        if event.modifierFlags.contains(.command) {
            window?.performDrag(with: event)
            return
        }
        // The second click of a double click is not a second wish to cancel:
        // coming back from another app, the first only brought andross
        // forward, and this one would drop the text.
        guard event.clickCount <= 1 else { return }
        pressedOutsideAt = point
    }
    override func mouseDragged(with event: NSEvent) {
        // Once it has gone far enough to be a drag it stays one, wherever it
        // is let go.
        guard let start = pressedOutsideAt else { return }
        let point = convert(event.locationInWindow, from: nil)
        if hypot(point.x - start.x, point.y - start.y) >= Self.clickSlop { pressedOutsideAt = nil }
    }
    override func mouseUp(with event: NSEvent) {
        guard let start = pressedOutsideAt else { return }
        pressedOutsideAt = nil
        let point = convert(event.locationInWindow, from: nil)
        if isOutside(point), hypot(point.x - start.x, point.y - start.y) < Self.clickSlop {
            Composer.shared.cancel()
        }
    }

    /// The field has closed: a press that was on its way is over.
    func releasePresses() {
        pressedOutsideAt = nil
        cancelButton.release()
        sendButton.release()
    }
    override func rightMouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}
    /// The click that comes back from another app only brings andross
    /// forward: it should not drop the text. (The buttons do take it.)
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    override func layout() {
        super.layout()
        let inset = Self.inset + outset, gap = Self.gap
        let padX: CGFloat = 18, padY: CGFloat = 14
        let panelHeight = min(max(bounds.height * Self.share, Self.leastHeight), bounds.height)
        let inner = max(bounds.width - inset * 2, 80)

        // The panel's upper corners are the screen's own, as its lower ones
        // are by being cut to the screen. What lies in it has one radius,
        // the screen's less the space round it: the field's four corners,
        // and the ends of the two capsules under it.
        let outer = screenCorner + outset
        let corner = min(max(outer - inset, Self.cornerRange.lowerBound), Self.cornerRange.upperBound)
        let buttonHeight = corner * 2
        panel.corners = Corners(topLeft: outer, topRight: outer)
        well.corners = .all(corner)
        cancelButton.corners = .all(corner)
        sendButton.corners = .all(corner)

        dim.frame = bounds
        panel.frame = NSRect(x: 0, y: bounds.height - panelHeight, width: bounds.width, height: panelHeight)
        // The panel is not flipped: its y runs up from its foot.
        let half = (inner - gap) / 2
        cancelButton.frame = NSRect(x: inset, y: inset, width: half, height: buttonHeight)
        sendButton.frame = NSRect(x: inset + half + gap, y: inset, width: half, height: buttonHeight)
        let wellY = inset + buttonHeight + gap
        well.frame = NSRect(x: inset, y: wellY, width: inner, height: max(panelHeight - wellY - inset, 30))

        let textWidth = max(inner - padX * 2, 40)
        let shown = max(well.frame.height - padY * 2, 18)
        var textHeight = shown
        if let container = textView.textContainer, let manager = textView.layoutManager {
            container.containerSize = NSSize(width: textWidth, height: .greatestFiniteMagnitude)
            manager.ensureLayout(for: container)
            textHeight = max(shown, ceil(manager.usedRect(for: container).height))
        }
        scroll.frame = NSRect(x: padX, y: padY, width: textWidth, height: shown)
        textView.frame.size = NSSize(width: textWidth, height: textHeight)
        textView.scrollRangeToVisible(textView.selectedRange())
    }
}

/// A button drawn by hand, for the same reason `FillView` is: a title with the
/// key that does the same thing, on one colour.
private final class ActionButton: NSView {
    private let label: NSAttributedString
    private let fill: NSColor
    private let action: () -> Void
    private var pressed = false { didSet { needsDisplay = true } }
    var corners = Corners() { didSet { if corners != oldValue { needsDisplay = true } } }

    func release() { pressed = false }

    init(title: String, symbol: String, symbolLeads: Bool, fill: NSColor, ink: NSColor, action: @escaping () -> Void) {
        self.fill = fill
        self.action = action
        let font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        let text = NSMutableAttributedString(string: title, attributes: [.font: font, .foregroundColor: ink])
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            .applying(.init(paletteColors: [ink.withAlphaComponent(0.75)]))
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
            let attachment = NSTextAttachment()
            attachment.image = image
            let mark = NSAttributedString(attachment: attachment)
            let space = NSAttributedString(string: "  ", attributes: [.font: font])
            if symbolLeads {
                text.insert(space, at: 0)
                text.insert(mark, at: 0)
            } else {
                text.append(space)
                text.append(mark)
            }
        }
        label = text
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override var isOpaque: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        corners.fill(bounds, with: pressed ? fill.blended(withFraction: 0.25, of: .black) ?? fill : fill)
        let size = label.size()
        label.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
    }

    /// A button is its shape and not the rectangle round it: beside a
    /// capsule's round end is the panel, where a click changes nothing.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        return isHidden || !covers(convert(point, from: superview)) ? nil : self
    }

    private func covers(_ point: NSPoint) -> Bool { corners.path(in: bounds).contains(point) }
    private func covers(_ event: NSEvent) -> Bool { covers(convert(event.locationInWindow, from: nil)) }

    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseDragged(with event: NSEvent) { pressed = covers(event) }
    override func mouseUp(with event: NSEvent) {
        let inside = covers(event)
        pressed = false
        if inside { action() }
    }
    override func accessibilityPerformPress() -> Bool {
        action()
        return true
    }
}

/// A rectangle of one colour, drawn and not given to a layer: under the
/// SwiftUI host these views are drawn into a layer further up, and a colour
/// set on their own layer is never shown (measured: the layer kept a clear
/// background, the text above it drew, the fill did not).
private final class FillView: NSView {
    private let color: NSColor
    var corners: Corners { didSet { if corners != oldValue { needsDisplay = true } } }

    init(_ color: NSColor, corners: Corners = Corners()) {
        self.color = color
        self.corners = corners
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override var isOpaque: Bool { false }
    // A view that is not opaque lets a drag move the window unless it says no.
    override var mouseDownCanMoveWindow: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        corners.fill(bounds, with: color)
    }
}

/// The radius of each corner of a rectangle, for a view that is not flipped:
/// "top" is the edge at the greater y.
///
/// Each one its own, for the panel, which is round above and square below
/// (the screen's own shape cuts it there).
struct Corners: Equatable {
    var topLeft: CGFloat = 0
    var topRight: CGFloat = 0
    var bottomLeft: CGFloat = 0
    var bottomRight: CGFloat = 0

    static func all(_ radius: CGFloat) -> Corners {
        Corners(topLeft: radius, topRight: radius, bottomLeft: radius, bottomRight: radius)
    }

    /// The shape, with the curve the phone's screen is cut with (SwiftUI's
    /// "continuous" corner) and not a plain arc: the same radius is not the
    /// same curve, and beside the screen's own corner the difference shows.
    func path(in rect: NSRect) -> CGPath {
        // Two corners on one side cannot take more than the side.
        func fit(_ a: CGFloat, _ b: CGFloat, _ side: CGFloat) -> CGFloat { a + b > side && a + b > 0 ? side / (a + b) : 1 }
        let scale = max(0, min(fit(topLeft, topRight, rect.width), fit(bottomLeft, bottomRight, rect.width),
                               fit(topLeft, bottomLeft, rect.height), fit(topRight, bottomRight, rect.height)))
        // SwiftUI's "top" is the lesser y, which in a view that is not
        // flipped is the foot: the two are handed over crossed.
        let radii = RectangleCornerRadii(topLeading: bottomLeft * scale, bottomLeading: topLeft * scale,
                                         bottomTrailing: topRight * scale, topTrailing: bottomRight * scale)
        return UnevenRoundedRectangle(cornerRadii: radii, style: .continuous).path(in: rect).cgPath
    }

    func fill(_ rect: NSRect, with color: NSColor) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.addPath(path(in: rect))
        context.setFillColor(color.cgColor)
        context.fillPath()
    }
}

/// Lays the composer over the phone's screen.
struct ComposerHost: NSViewRepresentable {
    /// The radius of the screen's corners, and how far past the screen this
    /// is laid on every side.
    let screenCorner: CGFloat
    let outset: CGFloat

    func makeNSView(context: Context) -> ComposerHostView {
        let view = ComposerHostView(frame: .zero)
        view.screenCorner = screenCorner
        view.outset = outset
        Composer.shared.host = view
        return view
    }

    func updateNSView(_ view: ComposerHostView, context: Context) {
        view.screenCorner = screenCorner
        view.outset = outset
    }

    static func dismantleNSView(_ view: ComposerHostView, coordinator: ()) {
        Composer.shared.suspend()
    }
}
