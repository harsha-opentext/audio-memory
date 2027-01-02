import Foundation
import Observation

@MainActor
@Observable
public final class AppContainer {
    public static let shared = AppContainer()

    public let bufferStore: LocalBufferStore
    public let mirrorStore: OfflineMirrorStore
    public let syncClient: MacHubSyncClient
    public let captureEngine: AudioCaptureEngine
    public let audioPlayer: AudioPlayerService
    public let lockManager: BiometricLockManager
    public let redactionService: RedactionService

    public var ambientModeEnabled: Bool {
        didSet { UserDefaults.standard.set(ambientModeEnabled, forKey: "recollect.ambientEnabled") }
    }
    public var ambientStartHour: Int {
        didSet { UserDefaults.standard.set(ambientStartHour, forKey: "recollect.ambientStartHour") }
    }
    public var ambientEndHour: Int {
        didSet { UserDefaults.standard.set(ambientEndHour, forKey: "recollect.ambientEndHour") }
    }

    public var mirrorRefreshNonce: Int = 0

    private init() {
        let args = ProcessInfo.processInfo.arguments
        let isUITesting = args.contains("--uitesting")
        let baseDir: URL
        if isUITesting {
            baseDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("RecollectUITests-\(UUID().uuidString)", isDirectory: true)
        } else {
            baseDir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.harsha.recollect")
                ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("Recollect", isDirectory: true)
        }

        do {
            try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
            self.bufferStore = try LocalBufferStore(baseDirectory: baseDir)
            self.mirrorStore = try OfflineMirrorStore(baseDirectory: baseDir)
        } catch {
            fatalError("Failed to initialize Recollect SQLite stores: \(error)")
        }

        let sync = MacHubSyncClient(bufferStore: bufferStore, mirrorStore: mirrorStore)
        self.syncClient = sync
        self.lockManager = BiometricLockManager()
        self.audioPlayer = AudioPlayerService(bufferStore: bufferStore, syncClient: sync)
        self.redactionService = RedactionService(
            bufferStore: bufferStore,
            mirrorStore: mirrorStore,
            syncClient: sync
        )
        self.captureEngine = AudioCaptureEngine(bufferStore: bufferStore) { [weak sync] chunk in
            await sync?.attemptFastPathUpload(for: chunk)
        }

        self.ambientModeEnabled = UserDefaults.standard.bool(forKey: "recollect.ambientEnabled")
        self.ambientStartHour = UserDefaults.standard.object(forKey: "recollect.ambientStartHour") as? Int ?? 9
        self.ambientEndHour = UserDefaults.standard.object(forKey: "recollect.ambientEndHour") as? Int ?? 19

        if isUITesting {
            self.lockManager.isLockEnabled = false
            self.ambientModeEnabled = args.contains("--uitesting-ambient-enabled")
            if args.contains("--uitesting-seed") {
                try? self.mirrorStore.seedSampleArchive()
            }
        }
        self.captureEngine.recoverInterruptedChunks()
        self.syncClient.refreshQueueStats()
    }

    public func notifyMirrorChanged() {
        mirrorRefreshNonce += 1
    }

    public func loadSampleArchive() {
        try? mirrorStore.seedSampleArchive()
        notifyMirrorChanged()
    }
}
