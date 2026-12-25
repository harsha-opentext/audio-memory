import ActivityKit
import SwiftUI
import WidgetKit

struct RecollectLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecollectSessionAttributes.self) { context in
            // Lock Screen / Banner Live Activity
            HStack(spacing: 12) {
                Circle()
                    .fill(context.state.isPaused ? Color.orange : Color.red)
                    .frame(width: 10, height: 10)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(context.attributes.captureMode.displayName)
                            .font(.subheadline.weight(.bold))
                        Text("·")
                        Text(context.attributes.consentTag.displayName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if context.state.isPaused {
                        Text(context.state.pauseReason ?? "Paused — tap to resume")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        Text(context.attributes.startedAt, style: .timer)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text("Chunk #\(context.state.chunkCount)")
                        .font(.caption2.weight(.semibold))
                    if context.state.pinCount > 0 {
                        Label("\(context.state.pinCount)", systemImage: "bookmark.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .padding(14)
            .activityBackgroundTint(.black.opacity(0.65))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.captureMode.shortLabel, systemImage: "waveform.circle.fill")
                        .font(.caption.bold())
                        .foregroundStyle(context.state.isPaused ? .orange : .red)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.attributes.startedAt, style: .timer)
                        .font(.caption.monospacedDigit().bold())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(context.attributes.consentTag.displayName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("Chunk #\(context.state.chunkCount) · Pins: \(context.state.pinCount)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            } compactLeading: {
                Image(systemName: "waveform")
                    .foregroundStyle(context.state.isPaused ? .orange : .red)
            } compactTrailing: {
                Text(context.attributes.startedAt, style: .timer)
                    .font(.caption2.monospacedDigit())
                    .frame(width: 44)
            } minimal: {
                Image(systemName: "waveform")
                    .foregroundStyle(context.state.isPaused ? .orange : .red)
            }
        }
    }
}
