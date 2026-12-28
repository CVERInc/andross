import AppKit
import ObjectiveC

/// Lets andross's window take the keyboard.
///
/// The window is borderless, and AppKit answers `canBecomeKey` with no for a
/// window that has no title bar. It makes the window key all the same when
/// the app first comes forward, and refuses once the window was hidden and
/// is shown again. Keys are sent only to the key window, so from then on
/// nothing typed arrived: a click put the cursor in a name field and the
/// letters went nowhere. A window of our own class would simply override the
/// answer. This one is made by SwiftUI, whose class cannot be subclassed
/// from here, so the answer is changed on that class, for this one window:
/// every other window of the class keeps what it answered before.
@MainActor
enum KeyWindow {
    private static var allowed = false

    static func allow(_ window: NSWindow) {
        guard !allowed else { return }
        // The class as the window names it, which is not the one key-value
        // observing may have put in front of it.
        guard let cls: AnyClass = NSClassFromString(window.className) ?? object_getClass(window),
              cls != NSWindow.self else { return }
        allowed = true
        typealias Answer = @convention(c) (AnyObject, Selector) -> Bool
        for selector in [#selector(getter: NSWindow.canBecomeKey), #selector(getter: NSWindow.canBecomeMain)] {
            guard let method = class_getInstanceMethod(cls, selector) else { continue }
            let before = unsafeBitCast(method_getImplementation(method), to: Answer.self)
            let answer: @convention(block) (AnyObject) -> Bool = { [weak window] asked in
                asked === window ? true : before(asked, selector)
            }
            class_replaceMethod(cls, selector, imp_implementationWithBlock(answer), method_getTypeEncoding(method))
        }
    }
}
