import BackgroundTasks
import Foundation

public enum BackgroundSyncScheduler {
    public static let taskIdentifier = "com.harsha.recollect.sync"

    public static func register(syncHandler: @escaping @Sendable () async -> Void) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: nil) { task in
            guard let processingTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            scheduleNext()

            let work = Task {
                await syncHandler()
                processingTask.setTaskCompleted(success: true)
            }
            processingTask.expirationHandler = {
                work.cancel()
            }
        }
    }

    public static func scheduleNext() {
        let request = BGProcessingTaskRequest(identifier: taskIdentifier)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = true // Default policy: bulk sync while charging on Wi-Fi
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
