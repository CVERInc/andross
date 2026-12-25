import SwiftUI
import AndrossCore
import Signet

/// A phone on its way up, from the press that started it to the moment its
/// screen takes over.
struct BootRun: Equatable {
    enum End: Equatable { case up, failed }

    let id = UUID()
    let avdName: String
    let caption: String
    let startedAt = Date()
    var end: End?
    var endedAt: Date?

    func pose(at now: Date) -> LogoPose {
        guard let end, let endedAt else {
            return LogoMotion.starting(after: now.timeIntervalSince(startedAt))
        }
        let from = LogoMotion.starting(after: endedAt.timeIntervalSince(startedAt))
        let t = now.timeIntervalSince(endedAt)
        return end == .up ? LogoMotion.finishing(from: from, after: t) : LogoMotion.failing(from: from, after: t)
    }
}

/// Takes the home grid's place while a phone starts. The dock stays, so a slow
/// boot never holds the rest of the window hostage.
struct BootStageView: View {
    let run: BootRun
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Past this, silence starts to look like a hang.
    private static let slowAfter: TimeInterval = 45

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            if reduceMotion {
                LogoMarkView(pose: run.end == .up ? .lit : .atRest)
            } else {
                TimelineView(.animation) { context in
                    LogoMarkView(pose: run.pose(at: context.date))
                }
            }
            VStack(spacing: 6) {
                Text(run.caption)
                    .font(.callout)
                    .foregroundStyle(Color.white.opacity(0.85))
                TimelineView(.periodic(from: run.startedAt, by: 1)) { context in
                    Text("Still starting — a phone's first start takes longer.")
                        .font(.caption2)
                        .foregroundStyle(Color.slateTextDim)
                        .opacity(run.end == nil
                                 && context.date.timeIntervalSince(run.startedAt) > Self.slowAfter ? 1 : 0)
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(run.caption)
    }
}

/// The mark in one pose. The phone and the notification are holes: whatever is
/// behind the mark shows through them.
struct LogoMarkView: View {
    let pose: LogoPose
    var width: CGFloat = 176

    /// Top to bottom, nine even steps through OKLCH, as in the app icon.
    private static let lit = Gradient(colors: [
        0x8CF6A5, 0x7CF09A, 0x6AE98E, 0x57E283, 0x3FDB78,
        0x30C96D, 0x1FB763, 0x0AA559, 0x099251,
    ].map { Color(hex: $0) })

    var body: some View {
        let height = width * LogoMotion.size.height / LogoMotion.size.width
        Canvas { context, size in
            context.translateBy(x: size.width / 2, y: size.height / 2)
            let scale = size.width / LogoMotion.size.width
            context.scaleBy(x: scale, y: scale)
            context.drawLayer { layer in
                let screen = Path(LogoMotion.screenPath(door: pose.door))
                // The spec's resting ink is for light grounds; this window is
                // dark, so at rest the mark is a dim white instead.
                layer.fill(screen, with: .color(.white.opacity(0.2 * (1 - pose.light))))
                if pose.light > 0 {
                    layer.opacity = pose.light
                    layer.fill(screen, with: .linearGradient(Self.lit,
                                                             startPoint: CGPoint(x: 0, y: -30),
                                                             endPoint: CGPoint(x: 0, y: 30)))
                    layer.opacity = 1
                }
                layer.blendMode = .destinationOut
                layer.fill(Path(LogoMotion.notePath(pose.note)), with: .color(.black))
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}
