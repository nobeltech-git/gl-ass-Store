import BackgroundTasks

enum RefreshScheduler {
    static let identifier = "com.illia.glassstore.refresh"

    static func schedule() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date().addingTimeInterval(4 * 60 * 60)
        // iOS controls scheduling and can decline a request; manual refresh is
        // always available in My Apps. Nothing is marked refreshed here.
        try? BGTaskScheduler.shared.submit(request)
    }
}
