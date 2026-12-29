import SwiftUI
import AppKit
import AndrossCore
import Signet

/// The moment a scroll event belongs to, distilled from NSEvent's
/// `phase`/`momentumPhase` into the three moments a finger actually has —
/// plus `wheel` for a notched mouse, which reports no phase at all and so
/// needs an idle timer to know when the finger has left.
///
/// This is the whole reason a two-finger swipe can pull the shade the way a
/// thumb does: `.begin`/`.move`/`.end` map straight onto touch down/move/up,
/// so the finger lifts exactly when the real fingers leave the trackpad —
/// not after an arbitrary pause, which used to drop the shade mid-pull.
private enum ScrollMoment { case begin, move, end, momentum, wheel }

/// AppKit interaction layer for the embedded screen. A plain SwiftUI gesture
/// can't be used here: the window is movable-by-background, and a mouse-down
/// on a non-control view starts a window drag instead of the gesture. This
/// NSView opts out of window dragging and reports live down/move/up points
/// in top-left coordinates (real per-move touch, not a deferred replay — see
/// `sendTouch...` below). It also intercepts key down events and forwards
/// them to the running virtual device.
private struct ScreenInteraction: NSViewRepresentable {
    let onDown: (_ point: CGPoint, _ viewSize: CGSize) -> Void
    let onMove: (_ point: CGPoint, _ viewSize: CGSize) -> Void
    let onUp: (_ point: CGPoint, _ viewSize: CGSize) -> Void
    let onScroll: (_ point: CGPoint, _ viewSize: CGSize, _ deltaX: CGFloat, _ deltaY: CGFloat, _ moment: ScrollMoment) -> Void

    final class InteractionView: NSView {
        var onDown: ((CGPoint, CGSize) -> Void)?
        var onMove: ((CGPoint, CGSize) -> Void)?
        var onUp: ((CGPoint, CGSize) -> Void)?
        var onScroll: ((CGPoint, CGSize, CGFloat, CGFloat, ScrollMoment) -> Void)?
        private var tracking = false

        override var mouseDownCanMoveWindow: Bool { false }
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }

        // Written when the borderless window was often not key, so that a
        // click arrived as a "first mouse" — accept it or we'd never see
        // any events. Kept now that it can be key (KeyWindow): the first
        // click after another app should still be a finger on the phone.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            // ⌘-drag anywhere moves the window — the hidden fallback for a
            // borderless window whose only visible handle (the island) now
            // stays out of the mouse's way. Hand the event to AppKit's own
            // drag loop and send no touch.
            if event.modifierFlags.contains(.command) {
                window?.performDrag(with: event)
                return
            }
            // The rest of a double click that closed the text field.
            if Composer.shared.swallowsClick(event) { return }
            window?.makeFirstResponder(self)
            tracking = true
            onDown?(convert(event.locationInWindow, from: nil), bounds.size)
        }

        override func mouseDragged(with event: NSEvent) {
            guard tracking else { return }
            onMove?(convert(event.locationInWindow, from: nil), bounds.size)
        }

        override func mouseUp(with event: NSEvent) {
            guard tracking else { return }
            tracking = false
            onUp?(convert(event.locationInWindow, from: nil), bounds.size)
        }

        override func scrollWheel(with event: NSEvent) {
            // Pixel-precise devices (trackpad, Magic Mouse) report scrollingDelta
            // in points; a notched wheel reports lines, so scale those up to
            // something the phone will actually feel.
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 16
            let deltaX = event.scrollingDeltaX * scale
            let deltaY = event.scrollingDeltaY * scale

            // Distil the raw phases into one moment. A notched wheel carries no
            // phase at all (both sets empty) — that's the `.wheel` fallback.
            let moment: ScrollMoment
            if !event.momentumPhase.isEmpty {
                moment = .momentum
            } else if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
                moment = .begin
            } else if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                moment = .end
            } else if event.phase.contains(.changed) {
                moment = .move
            } else {
                moment = .wheel
            }

            // A .begin or .end can legitimately carry a zero delta — those still
            // have to open or close the finger — so only a pure move is dropped
            // for being empty.
            if (moment == .move || moment == .wheel || moment == .momentum),
               deltaX == 0, deltaY == 0 { return }

            // Not negated: macOS already flips the sign for "natural" scrolling,
            // so passing it through is what makes the phone follow the same
            // direction as the rest of the user's Mac.
            onScroll?(convert(event.locationInWindow, from: nil), bounds.size, deltaX, deltaY, moment)
        }

        // No keyDown override here on purpose. One lived here once and was
        // called exactly zero times, which is why "click screen to type"
        // never typed anything: the window was borderless and, as believed
        // then, never key. What was measured later is finding 39 in
        // docs/SPEC-apps-first.md: it was key at first and not after being
        // hidden and shown, and since KeyWindow it can always be. Keys are
        // picked up by a local event monitor in ScreenAppView instead, which
        // sees them before any window does and so never depended on this.
    }

    func makeNSView(context: Context) -> InteractionView {
        let view = InteractionView()
        view.onDown = onDown
        view.onMove = onMove
        view.onUp = onUp
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ view: InteractionView, context: Context) {
        view.onDown = onDown
        view.onMove = onMove
        view.onUp = onUp
        view.onScroll = onScroll
    }
}

/// The phone's screen, embedded in the andross window.
///
/// Streams over scrcpy (hardware H.264, real-time touch injection) via
/// `ScrcpyClient` + `ScrcpyDisplayView` — replacing the old `adb exec-out
/// screencap` polling loop (~2fps, deferred-swipe-only gestures, all-CPU
/// decode). Falls back to a static `captureScreen` poster if the scrcpy
/// handshake fails for any reason (see ScrcpyClient's file header).
struct ScreenAppView: View {
    @ObservedObject var model: AppModel

    @State private var displayView = ScrcpyDisplayView(frame: .zero)
    @State private var client: ScrcpyClient?
    @State private var audioPlayer: AudioPlayer?
    @State private var devicePixels: CGSize = .zero
    @State private var isStreaming = false
    @State private var posterImage: NSImage?
    @State private var keyMonitor: Any?
    @State private var pasteNoticeQuieted = false
    /// Where the scroll gesture's finger currently rests, or nil when it's lifted.
    @State private var scrollFinger: CGPoint?
    @State private var scrollLift: DispatchWorkItem?

    /// Concentric with the window's own corner (the 55pt glass mask in
    /// configureWindow, not the 44pt content clip that sits further in): a
    /// screen inset by the bezel has to lose exactly the bezel from that radius,
    /// or the two curves run at different speeds and the phone reads as a
    /// squared-off sticker on a very round slab.
    private static let windowCornerRadius: CGFloat = 55
    private static let screenCornerRadius: CGFloat = windowCornerRadius - embeddedScreenBezel
    /// Half the width of the hairline round the screen.
    private static let composerOutset: CGFloat = 0.5

    /// Falls back to the window's own aspect until scrcpy reports the real one,
    /// which keeps the first frames from being squeezed through a stale shape.
    private var screenAspect: CGFloat {
        guard devicePixels.width > 0, devicePixels.height > 0 else {
            return max(model.currentWidth, 1) / max(model.currentHeight, 1)
        }
        return devicePixels.width / devicePixels.height
    }

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                if model.activeSerial == nil {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "iphone.slash")
                            .font(.system(size: 28))
                            .foregroundStyle(Color.slateTextDim)
                        Text("No phone is running.")
                            .font(.caption)
                            .foregroundStyle(Color.slateTextDim)
                    }
                    Spacer()
                } else if isStreaming {
                    // `aspectRatio` (not a plain fill) makes this view's frame the
                    // video's own rect, so the clip and the border land on the
                    // screen's edges instead of on a pane the video is letterboxed
                    // inside. With the window already shaped to the stream, the fit
                    // is exact and nothing is left over; if the two ever disagree
                    // for a frame — a rotation, a resize mid-stream — the border
                    // still hugs the phone rather than floating off in the margin.
                    GeometryReader { geo in
                        ScrcpyVideoView(displayView: displayView)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .overlay(
                                ScreenInteraction(
                                    onDown: { point, viewSize in sendTouch(.down, at: point, in: viewSize) },
                                    onMove: { point, viewSize in sendTouch(.move, at: point, in: viewSize) },
                                    onUp: { point, viewSize in sendTouch(.up, at: point, in: viewSize) },
                                    onScroll: { point, viewSize, dx, dy, moment in
                                        sendScroll(at: point, in: viewSize, deltaX: dx, deltaY: dy, moment: moment)
                                    }
                                )
                            )
                    }
                    .aspectRatio(screenAspect, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: Self.screenCornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Self.screenCornerRadius, style: .continuous)
                            .stroke(Color.white.opacity(0.1), lineWidth: 1)
                    )
                    // Above the touch layer, so that while it is open it is
                    // what a click lands on, and above the screen's hairline
                    // too: under it, the line ran bright along the dark panel's
                    // edge and round its corners, and read as a gap. Half a
                    // point wider than the screen all round, which is the
                    // half of the hairline that lies outside it: cut to the
                    // screen's own shape, the two soft edges fell on the same
                    // pixels and the phone showed between them in the corners.
                    .overlay(
                        // Cut first and widened after: the other way round
                        // the cut is made at the screen's own size, with a
                        // rounder corner, and shows more of the phone.
                        ComposerHost(screenCorner: Self.screenCornerRadius, outset: Self.composerOutset)
                            .clipShape(RoundedRectangle(
                                cornerRadius: Self.screenCornerRadius + Self.composerOutset, style: .continuous
                            ))
                            .padding(-Self.composerOutset)
                    )
                } else if let posterImage {
                    // Degraded fallback: scrcpy failed to start (bad/missing
                    // server, handshake failure) — a static poster still
                    // beats a blank pane. No live interaction in this mode.
                    Image(nsImage: posterImage)
                        .resizable()
                        .interpolation(.medium)
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: Self.screenCornerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Self.screenCornerRadius, style: .continuous)
                                .stroke(Color.white.opacity(0.1), lineWidth: 1)
                        )
                } else {
                    Spacer()
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Connecting to the phone's screen…")
                            .font(.caption)
                            .foregroundStyle(Color.slateTextDim)
                    }
                    Spacer()
                }

                // Only while there's nothing live to show. A caption under a
                // running phone is a line of chrome charged to the screen's
                // height — and the streaming hint it carried ("click to type")
                // is answered by the phone itself the moment you click it.
                if !isStreaming {
                    Text("Click the screen to type")
                        .font(.system(size: 8))
                        .foregroundStyle(Color.slateTextDim.opacity(0.7))
                        .padding(.top, 4)
                }
            }
            .padding(embeddedScreenBezel)
            // The same black as the bar above it, so the two read as one body.
            .background(Color.black)

            // The phone's notch/status bar isn't drawn here. It rides the
            // top-level ChipBarView host (see AndrossApp's configureWindow),
            // which sits *above* this view's touch NSView — the only place its
            // buttons and window-drag actually receive the mouse. Drawn as a
            // sibling of the touch layer, the NSView ate every click.
        }
        .task(id: model.activeSerial) {
            await streamScreen()
        }
        .onChange(of: isStreaming) { streaming in
            streaming ? startKeyMonitor() : stopKeyMonitor()
        }
        .onChange(of: model.audioMuted) { muted in
            audioPlayer?.setMuted(muted)
        }
        .onDisappear(perform: stopKeyMonitor)
    }

    // MARK: - Keyboard

    /// Keys can only be caught with a local monitor here.
    ///
    /// The window was borderless and often not key, and keyDown is only ever
    /// delivered to a key window's first responder — the view's own keyDown
    /// override never fired once. The events did reach the *process* (andross
    /// is the frontmost app when you're typing at it); they had nowhere to be
    /// routed. A local monitor reads them off the app's event stream before
    /// that routing, and returning nil swallows them so the phone is the only
    /// thing that hears the keystroke. That still holds now that the window
    /// can be key (KeyWindow): the monitor comes first either way.
    private func startKeyMonitor() {
        guard keyMonitor == nil else { return }
        let composer = Composer.shared
        composer.send = { sendText($0) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // While the composer is open every key is its own: the Mac's
            // input method needs them all, Return and Esc included.
            if composer.swallowsRepeat(of: event) { return nil }
            if composer.isOpen {
                composer.refocus()
                return event
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let commandHeld = flags.contains(.command)
            if composerOpens(characters: event.characters,
                             shortcutHeld: commandHeld || flags.contains(.control),
                             inputSourceComposes: Composer.inputSourceComposes()),
               composer.open(with: event) {
                quietPasteNoticeOnce()   // well before Return, which is when it matters
                return nil   // the composer has it: the key that opens it is the first one composed
            }
            switch routeMacKey(virtualKey: event.keyCode,
                               characters: event.characters,
                               commandHeld: commandHeld,
                               clipboard: NSPasteboard.general.string(forType: .string)) {
            case .text(let text):
                sendText(text)
                return nil
            case .keycode(let code):
                sendKeycode(code)
                return nil
            case .ignore:
                return event   // Cmd+Q and friends still belong to macOS
            }
        }
    }

    private func stopKeyMonitor() {
        Composer.shared.suspend()
        Composer.shared.send = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    // MARK: - Input (live, over the scrcpy control socket)

    private func sendTouch(_ action: ScrcpyControl.TouchAction, at viewPoint: CGPoint, in viewSize: CGSize) {
        guard let client, devicePixels.width > 0, devicePixels.height > 0 else { return }
        let fitted = fittedDeviceRect(devicePixels: devicePixels, container: viewSize)
        guard let device = devicePoint(viewPoint, fitted: fitted, devicePixels: devicePixels) else { return }
        let width = UInt16(clamping: Int(devicePixels.width))
        let height = UInt16(clamping: Int(devicePixels.height))
        // Called straight, not on a detached task: the down→move→…→up burst has
        // to reach the control socket in this exact order or edge swipes fall
        // apart (see ScrcpyClient.controlQueue). The client's own write is async,
        // so this only enqueues — the main thread isn't blocked.
        client.sendTouch(action: action, x: Int32(device.x), y: Int32(device.y),
                         screenWidth: width, screenHeight: height)
    }

    /// Wheel/trackpad scroll → a finger dragging on the phone.
    ///
    /// Not INJECT_SCROLL, which is what this obviously should be and measurably
    /// isn't: injected as a mouse wheel, scrolling *up* moves the list and
    /// scrolling *down* does nothing at all — verified on Settings with the
    /// wire bytes dumped and confirmed symmetric, so the events leave correct
    /// and the device drops half of them. A phone is scrolled with a finger,
    /// and finger injection is the path this app already proves works.
    ///
    /// So a scroll becomes a real gesture: touch down on the first event, move
    /// with each one after, lift once the scrolling stops. Android reads the
    /// velocity of those moves the way it reads a thumb's, which is where the
    /// fling comes from for free — and it works in apps that ignore a wheel
    /// entirely, which on a phone is most of them.
    private func sendScroll(at viewPoint: CGPoint, in viewSize: CGSize, deltaX: CGFloat, deltaY: CGFloat, moment: ScrollMoment) {
        guard devicePixels.width > 0, devicePixels.height > 0 else { return }

        // Momentum is macOS coasting *after* the fingers have already left the
        // glass. The touch finger is lifted by now (we lift on `.end`), and
        // replaying it would pit macOS's inertia against Android's own fling —
        // two physics engines on one list. Drop it; let the device coast.
        if moment == .momentum { return }

        let fitted = fittedDeviceRect(devicePixels: devicePixels, container: viewSize)

        // Fingers left the trackpad: lift right here, carrying the last move's
        // velocity, so Android flings from a real release instead of a timer's
        // guess. No momentum events follow this into injection (dropped above).
        if moment == .end {
            scrollLift?.cancel()
            scrollLift = nil
            if let finger = scrollFinger {
                sendTouch(.up, at: finger, in: viewSize)
                scrollFinger = nil
            }
            return
        }

        // .begin / .move / .wheel all continue — or, on the first event, open —
        // the finger. The gesture lives in view coordinates and is converted on
        // the way out, so the same mapping the mouse uses applies here too.
        if scrollFinger == nil {
            guard fitted.contains(viewPoint) else { return }
            scrollFinger = viewPoint
            sendTouch(.down, at: viewPoint, in: viewSize)
        }
        // macOS reports scroll deltas the direction the *content* should move,
        // which is the direction the finger goes. Pass them straight through.
        let base = scrollFinger ?? viewPoint
        let moved = CGPoint(x: base.x + deltaX, y: base.y + deltaY)
        // Keep the finger on the glass: a scroll that runs past the edge would
        // otherwise map outside the screen and be dropped mid-gesture.
        let clamped = CGPoint(x: min(max(moved.x, fitted.minX + 1), fitted.maxX - 1),
                              y: min(max(moved.y, fitted.minY + 1), fitted.maxY - 1))
        scrollFinger = clamped
        sendTouch(.move, at: clamped, in: viewSize)

        // A notched wheel never says when it stopped — no `.end` will come — so
        // it still needs the idle timer: lift once the wheel goes quiet, each
        // event pushing the deadline out so one continuous flick stays one
        // gesture. A trackpad closes precisely on `.end`, so it never gets here.
        if moment == .wheel {
            scrollLift?.cancel()
            let lift = DispatchWorkItem {
                guard let finger = scrollFinger else { return }
                sendTouch(.up, at: finger, in: viewSize)
                scrollFinger = nil
            }
            scrollLift = lift
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: lift)
        }
    }

    private func sendText(_ text: String) {
        guard let client else { return }
        // ⌘V of Chinese gets here without the field having opened. The call
        // does not wait, so the first such paste may still show the notice.
        if ScrcpyControl.goesOverClipboard(text) { quietPasteNoticeOnce() }
        client.sendText(text)
    }

    /// Turns off Android's paste notice once for each showing of the screen,
    /// and only when andross is about to use the phone's clipboard itself:
    /// somebody who types plain letters keeps Android's setting as it was.
    /// On its own task, so that a slow adb holds up neither the picture nor
    /// the text; tried again next time if it is refused.
    private func quietPasteNoticeOnce() {
        guard !pasteNoticeQuieted, let serial = model.activeSerial else { return }
        pasteNoticeQuieted = true
        Task { @MainActor in
            let done = await Task.detached(priority: .utility) {
                EmulatorManager.shared.quietPasteNotice(serial: serial)
            }.value
            guard !done else { return }
            NSLog("[Andross] Android's paste notice could not be turned off")
            pasteNoticeQuieted = false
        }
    }

    private func sendKeycode(_ keycode: Int) {
        guard let client else { return }
        client.sendKeycode(action: .down, keycode: Int32(keycode))
        client.sendKeycode(action: .up, keycode: Int32(keycode))
    }

    // MARK: - Streaming lifecycle

    /// Meanwhile a watcher checks the foreground app: an app opened from
    /// andross and then left returns you to andross (see `HomeWatch`).
    /// Time-driven, not frame-count-driven
    /// — real streaming can run at 30-60fps, unlike the old ~2fps poll.
    private func streamScreen() async {
        guard let serial = model.activeSerial else { return }
        isStreaming = false
        posterImage = nil
        // A new session may be a different device with a different shape — never
        // let the last one's aspect size this one's window.
        model.streamAspect = nil
        devicePixels = .zero
        displayView.reset()
        pasteNoticeQuieted = false

        let launcher = await Task.detached(priority: .userInitiated) {
            EmulatorManager.shared.defaultLauncherPackage(serial: serial)
        }.value

        let newClient = ScrcpyClient(serial: serial)
        client = newClient

        guard let stream = await newClient.start() else {
            // Degrade to a static poster rather than a blank pane.
            // captureScreen returns raw `screencap` output (12-byte header
            // + RGBA pixels), not an encoded image — build the CGImage by
            // hand, same as the old raw-frame poll used to.
            let raw = await Task.detached(priority: .userInitiated) {
                EmulatorManager.shared.captureScreen(serial: serial)
            }.value
            if let raw, let header = AndrossParse.screencapHeader(from: [UInt8](raw.prefix(12))) {
                let pixelData = raw.dropFirst(12)
                if pixelData.count >= header.pixelByteCount,
                   let provider = CGDataProvider(data: pixelData as CFData),
                   let cgImage = CGImage(
                       width: header.width, height: header.height,
                       bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: header.width * 4,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
                   ) {
                    posterImage = NSImage(cgImage: cgImage, size: NSSize(width: header.width, height: header.height))
                }
            }
            return
        }

        isStreaming = true

        // Audio rides its own socket alongside video. A device that can't
        // capture — an emulator once booted `-no-audio`, Android < 11 — answers
        // `.unavailable` and the engine never starts, so the screen is
        // untouched by audio's absence. The reading task owns the whole engine
        // lifecycle (start on first packet, stop when the socket closes), so
        // teardown is just closing the client: that ends the stream, and the
        // task stops the player itself.
        let audioTask: Task<Void, Never>?
        if let player = AudioPlayer() {
            player.setMuted(model.audioMuted)
            audioPlayer = player
            audioTask = Task.detached(priority: .userInitiated) {
                guard let audioStream = newClient.makeAudioStream() else { return }
                var engineUp = false
                loop: for await audio in audioStream {
                    switch audio {
                    case .unavailable:
                        break loop
                    case .pcm(let pcm):
                        if !engineUp { engineUp = true; player.start() }
                        player.enqueue(pcm)
                    }
                }
                player.stop()
            }
        } else {
            audioTask = nil
        }

        defer {
            audioTask?.cancel()
            audioPlayer = nil
            newClient.stop()
        }

        // On its own clock: a still picture sends no frames, and Android's home
        // screen is mostly still.
        let watcher = Task {
            guard let launcher else { return }
            var homeWatch = HomeWatch()
            while true {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                let foreground = await Task.detached(priority: .userInitiated) {
                    EmulatorManager.shared.foregroundPackage(serial: serial)
                }.value
                guard !Task.isCancelled else { return }
                if homeWatch.shouldClose(foreground: foreground, launcher: launcher, openedForApp: model.screenIsForApp && model.bringingForward == 0) {
                    withAnimation(.easeOut(duration: 0.15)) { model.activeApp = nil }
                    return
                }
            }
        }
        defer { watcher.cancel() }

        for await event in stream {
            if Task.isCancelled { break }
            switch event {
            case .sessionMeta(let width, let height):
                devicePixels = CGSize(width: width, height: height)
                // Hand the phone's shape to the window, which resizes to match.
                // A device that rotates mid-stream re-announces itself here, so
                // the window turns with it.
                if height > 0 {
                    withAnimation(.easeOut(duration: 0.2)) {
                        model.streamAspect = CGFloat(width) / CGFloat(height)
                    }
                }
            case .frame(let frame):
                if frame.isConfig {
                    displayView.handle(configPacket: frame.data)
                } else {
                    displayView.enqueue(frame: frame.data, isKeyFrame: frame.isKeyFrame)
                }
            }
        }
        isStreaming = false
    }
}
