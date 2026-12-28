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
/// input method composes into it the way it does anywhere on a Mac, and Return
/// puts the finished text on the phone in one piece.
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

    /// Whether the Mac's current input source composes — pinyin, zhuyin, kana —
    /// as opposed to a layout whose keys are the letters printed on them.
    static func inputSourceComposes() -> Bool {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsASCIICapable)
        else { return false }
        return !CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(property).takeUnretainedValue())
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
        host.isHidden = false
        host.needsLayout = true
        guard window.makeFirstResponder(host.textView) else {
            host.isHidden = true
            return false
        }
        isOpen = true
        host.textView.inputContext?.activate()
        host.textView.keyDown(with: event)
        return true
    }

    /// Closes the field and drops what was in it.
    func close() {
        guard isOpen, let host else { isOpen = false; return }
        isOpen = false
        host.textView.inputContext?.discardMarkedText()
        host.textView.string = ""
        host.isHidden = true
        if host.window?.firstResponder === host.textView { host.window?.makeFirstResponder(nil) }
    }

    /// Return, or the arrow button.
    @objc func commit() {
        guard isOpen, let host, !host.textView.hasMarkedText() else { return }
        let text = host.textView.string
        let deliver = send
        close()
        if !text.isEmpty { deliver?(text) }
    }

    // MARK: NSTextViewDelegate

    /// The input method has first claim on every key. What arrives here is
    /// what it had no use for, so Return while choosing a candidate chooses
    /// the candidate and never reaches this.
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                textView.insertNewlineIgnoringFieldEditor(nil)
            } else {
                commit()
            }
            return true
        case #selector(NSResponder.cancelOperation(_:)), #selector(NSResponder.complete(_:)):
            close()
            return true
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            return true
        default:
            return false
        }
    }

    func textDidChange(_ notification: Notification) {
        host?.needsLayout = true
    }
}

/// The dimmed phone and the field at its foot.
final class ComposerHostView: NSView {
    let textView = NSTextView()
    private let scroll = NSScrollView()
    private let dim = FillView(.black.withAlphaComponent(0.45))
    /// A colour of its own and not a material: a material takes its tone from
    /// the phone behind it, and over a white page it left white text on pale
    /// grey.
    private let panel = FillView(NSColor(calibratedWhite: 0.11, alpha: 0.96), radius: 22, squareFoot: true)
    private let well = FillView(.white.withAlphaComponent(0.1), radius: 18)
    private let sendButton = NSButton()
    private let hint = NSTextField(labelWithString: "Return sends this to the phone. Esc cancels.")

    private static let font = NSFont.systemFont(ofSize: 15)
    private static let maxLines: CGFloat = 6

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
        textView.insertionPointColor = NSColor(calibratedRed: 0x3D / 255, green: 0xDC / 255, blue: 0x84 / 255, alpha: 1)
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

        sendButton.image = NSImage(systemSymbolName: "arrow.up.circle.fill", accessibilityDescription: "Send to the phone")?
            .withSymbolConfiguration(.init(pointSize: 24, weight: .regular))
        sendButton.isBordered = false
        sendButton.imagePosition = .imageOnly
        sendButton.contentTintColor = textView.insertionPointColor
        sendButton.target = Composer.shared
        sendButton.action = #selector(Composer.commit)
        sendButton.refusesFirstResponder = true
        panel.addSubview(sendButton)

        hint.font = .systemFont(ofSize: 10)
        hint.textColor = NSColor.white.withAlphaComponent(0.55)
        hint.lineBreakMode = .byTruncatingTail
        panel.addSubview(hint)

        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// The dimmed part takes clicks and does nothing with them: a stray one
    /// should neither reach the phone nor lose what was typed.
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        let side: CGFloat = 14
        let button: CGFloat = 30
        let padX: CGFloat = 12, padY: CGFloat = 8
        let line = ceil(Self.font.ascender - Self.font.descender + Self.font.leading)
        let textWidth = max(bounds.width - side * 2 - button - 8 - padX * 2, 40)

        var textHeight = line
        if let container = textView.textContainer, let manager = textView.layoutManager {
            container.containerSize = NSSize(width: textWidth, height: .greatestFiniteMagnitude)
            manager.ensureLayout(for: container)
            textHeight = max(line, ceil(manager.usedRect(for: container).height))
        }
        let shown = min(textHeight, line * Self.maxLines)
        let wellHeight = shown + padY * 2
        // The foot of the phone's screen is round: the hint keeps clear of it.
        let hintHeight: CGFloat = 14, bottom: CGFloat = 22, top: CGFloat = 12, gap: CGFloat = 6
        let panelHeight = top + wellHeight + gap + hintHeight + bottom

        dim.frame = bounds
        panel.frame = NSRect(x: 0, y: bounds.height - panelHeight, width: bounds.width, height: panelHeight)
        // The panel is not flipped: its y runs up from its foot.
        hint.frame = NSRect(x: side + padX, y: bottom, width: bounds.width - (side + padX) * 2, height: hintHeight)
        well.frame = NSRect(x: side, y: bottom + hintHeight + gap, width: textWidth + padX * 2, height: wellHeight)
        scroll.frame = NSRect(x: padX, y: padY, width: textWidth, height: shown)
        textView.frame.size = NSSize(width: textWidth, height: max(textHeight, shown))
        sendButton.frame = NSRect(x: well.frame.maxX + 8, y: well.frame.minY + (min(wellHeight, 36) - button) / 2,
                                  width: button, height: button)
        textView.scrollRangeToVisible(textView.selectedRange())
    }
}

/// A rectangle of one colour, drawn and not given to a layer: under the
/// SwiftUI host these views are drawn into a layer further up, and a colour
/// set on their own layer is never shown (measured: the layer kept a clear
/// background, the text above it drew, the fill did not).
private final class FillView: NSView {
    private let color: NSColor
    private let radius: CGFloat
    private let squareFoot: Bool

    /// `squareFoot` rounds the upper corners only.
    init(_ color: NSColor, radius: CGFloat = 0, squareFoot: Bool = false) {
        self.color = color
        self.radius = radius
        self.squareFoot = squareFoot
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        guard radius > 0 else { return bounds.fill(using: .sourceOver) }
        // Not flipped, so the foot is at y = 0: a shape that runs on below it
        // has its lower corners cut off by the view's own edge.
        var shape = bounds
        if squareFoot { shape.origin.y -= radius; shape.size.height += radius }
        NSBezierPath(roundedRect: shape, xRadius: radius, yRadius: radius).fill()
    }
}

/// Lays the composer over the phone's screen.
struct ComposerHost: NSViewRepresentable {
    func makeNSView(context: Context) -> ComposerHostView {
        let view = ComposerHostView(frame: .zero)
        Composer.shared.host = view
        return view
    }

    func updateNSView(_ view: ComposerHostView, context: Context) {}

    static func dismantleNSView(_ view: ComposerHostView, coordinator: ()) {
        Composer.shared.close()
    }
}
