import SwiftUI

public enum RecollectTheme {
    public static let recordingCoral = Color(red: 0.98, green: 0.30, blue: 0.28)
    public static let warmAmber = Color(red: 0.96, green: 0.65, blue: 0.22)
    public static let verifiedEmerald = Color(red: 0.16, green: 0.78, blue: 0.56)
    public static let inferredViolet = Color(red: 0.55, green: 0.45, blue: 0.98)
    public static let evidenceCyan = Color(red: 0.20, green: 0.72, blue: 0.96)
    public static let conflictOrange = Color(red: 0.97, green: 0.52, blue: 0.20)

    public static func epistemicColor(for status: EpistemicStatus) -> Color {
        switch status {
        case .userConfirmed, .userEdited: return verifiedEmerald
        case .extractedUnverified: return inferredViolet
        case .disputed, .retracted: return recordingCoral
        case .superseded: return .secondary
        }
    }

    public static func sectionColor(for kind: GroundedSectionKind) -> Color {
        switch kind {
        case .verified: return verifiedEmerald
        case .inferred: return inferredViolet
        case .conflicting: return conflictOrange
        }
    }
}

public struct AmbientGlassBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme
    public var isRecording: Bool

    public init(isRecording: Bool = false) {
        self.isRecording = isRecording
    }

    public var body: some View {
        ZStack {
            (colorScheme == .dark
                ? Color(red: 0.05, green: 0.06, blue: 0.09)
                : Color(red: 0.94, green: 0.96, blue: 0.99))
            .ignoresSafeArea()

            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            (isRecording ? RecollectTheme.recordingCoral : RecollectTheme.evidenceCyan)
                                .opacity(colorScheme == .dark ? 0.26 : 0.18),
                            .clear
                        ],
                        center: .center,
                        startRadius: 20,
                        endRadius: 260
                    )
                )
                .frame(width: 520, height: 520)
                .offset(x: -110, y: -230)
                .blur(radius: 36)

            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            (isRecording ? RecollectTheme.warmAmber : RecollectTheme.inferredViolet)
                                .opacity(colorScheme == .dark ? 0.22 : 0.14),
                            .clear
                        ],
                        center: .center,
                        startRadius: 10,
                        endRadius: 240
                    )
                )
                .frame(width: 480, height: 480)
                .offset(x: 130, y: 240)
                .blur(radius: 44)
        }
        .animation(.easeInOut(duration: 0.7), value: isRecording)
        .ignoresSafeArea()
    }
}
