import AppIntents
import Foundation

/// Bindable directly to the iPhone 16 Pro Max Action Button, Lock Screen, or Control Center.
public struct QuickVoiceNoteIntent: AppIntent {
    public static var title: LocalizedStringResource = "Toggle Quick Voice Note"
    public static var description = IntentDescription("Starts or stops a private Recollect quick voice note.")
    public static var openAppWhenRun: Bool = true

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let engine = AppContainer.shared.captureEngine
        if engine.isRecording {
            await engine.stopRecording(reason: .normalStop)
            return .result(dialog: "Saved voice note to local buffer.")
        } else {
            await engine.startRecording(mode: .voiceNote, consent: .solo, tags: ["quick"])
            return .result(dialog: "Recording quick voice note.")
        }
    }
}

public struct DropMomentPinIntent: AppIntent {
    public static var title: LocalizedStringResource = "Bookmark Current Moment"
    public static var description = IntentDescription("Drops a timestamp bookmark in the active Recollect session.")
    public static var openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        AppContainer.shared.captureEngine.dropMomentPin()
        return .result(dialog: "Bookmarked moment.")
    }
}

public struct ForgetLastFiveMinutesIntent: AppIntent {
    public static var title: LocalizedStringResource = "Forget Last 5 Minutes"
    public static var description = IntentDescription("Immediately deletes the last 5 minutes of local audio and queues Mac redaction.")
    public static var openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let msg = await AppContainer.shared.redactionService.forgetLast(
            minutes: 5,
            activeEngine: AppContainer.shared.captureEngine
        )
        return .result(dialog: "\(msg)")
    }
}

public struct RecollectShortcutsProvider: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: QuickVoiceNoteIntent(),
            phrases: [
                "Record a voice note in \(.applicationName)",
                "Start \(.applicationName) note"
            ],
            shortTitle: "Quick Voice Note",
            systemImageName: "waveform.circle.fill"
        )
        AppShortcut(
            intent: DropMomentPinIntent(),
            phrases: ["Bookmark moment in \(.applicationName)"],
            shortTitle: "Bookmark Moment",
            systemImageName: "bookmark.fill"
        )
        AppShortcut(
            intent: ForgetLastFiveMinutesIntent(),
            phrases: ["Forget last 5 minutes in \(.applicationName)"],
            shortTitle: "Forget Last 5m",
            systemImageName: "trash.slash.fill"
        )
    }
}
