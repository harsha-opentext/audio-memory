import SwiftUI

public struct WaveformView: View {
    public let samples: [Float]
    public let isRecording: Bool
    public let accentColor: Color

    public init(
        samples: [Float],
        isRecording: Bool,
        accentColor: Color = RecollectTheme.recordingCoral
    ) {
        self.samples = samples
        self.isRecording = isRecording
        self.accentColor = accentColor
    }

    public var body: some View {
        GeometryReader { geo in
            HStack(alignment: .center, spacing: 3) {
                ForEach(Array(samples.enumerated()), id: \.offset) { _, value in
                    let clamped = max(0.08, min(1.0, CGFloat(value)))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    accentColor.opacity(isRecording ? 0.95 : 0.35),
                                    RecollectTheme.warmAmber.opacity(isRecording ? 0.75 : 0.20)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(height: max(6, geo.size.height * clamped))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .animation(.easeOut(duration: 0.12), value: samples)
        }
    }
}
