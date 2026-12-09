import DesignSystem
import Foundation
import MonthFeature
import OSLog
import SyncActivity

#if os(iOS)
    import ActivityKit
    import BackgroundTasks
#endif

/// Runs a bank sync under a continued-processing task, so it may finish in the background with system progress.
/// The system draws that task's own Live Activity; ours starts only when the task is refused, so one shows at a time.
/// Logs carry only states and error codes.
@MainActor final class SyncSession: SyncReporter {
    static let taskPrefix = "dev.void-echo.zanachka.sync"
    nonisolated static let log = Logger(subsystem: "dev.void-echo.zanachka", category: "sync")

    #if os(iOS)
        private var hasActivity = false
        private var task: BGContinuedProcessingTask?
        private var cancel: (@MainActor () -> Void)?
        private var running = false
        private var lastState: SyncActivityState?
        private var latest = SyncProgress(stage: .starting)
        private var stepStartedAt = Date()
        /// Re-estimates the percent while a step runs, so it moves between bank answers; only while syncing.
        private var ticker: Task<Void, Never>?
    #endif

    func syncStarted(cancel: @escaping @MainActor () -> Void) {
        #if os(iOS)
            running = true
            self.cancel = cancel
            latest = SyncProgress(stage: .starting)
            stepStartedAt = Date()
            let state = SyncActivityState(stage: .starting, percent: 0)
            lastState = state
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(2))
                    self?.show()
                }
            }
            submitTask(state)
        #endif
    }

    func syncProgressed(_ progress: SyncProgress) {
        #if os(iOS)
            guard running else { return }
            if progress.overallDone != latest.overallDone { stepStartedAt = Date() }
            latest = progress
            show()
        #endif
    }

    #if os(iOS)
        private func show() {
            guard running else { return }
            let percent = latest.percent(stepElapsed: Date().timeIntervalSince(stepStartedAt))
            let state = SyncActivityState(stage: latest.stage, percent: percent)
            guard state != lastState else { return }
            lastState = state
            if hasActivity {
                // Activities are not Sendable, so each update looks them up off the main actor.
                Task.detached {
                    for activity in Activity<SyncActivityAttributes>.activities {
                        await activity.update(ActivityContent(state: state, staleDate: Self.staleDate()))
                    }
                }
            }
            if let task { report(state, to: task) }
        }
    #endif

    func syncEnded(success: Bool) {
        #if os(iOS)
            running = false
            cancel = nil
            ticker?.cancel()
            ticker = nil
            lastState = nil
            if hasActivity {
                hasActivity = false
                Task.detached {
                    // A finished sync leaves its check on the lock screen briefly; a failed one goes at once.
                    let content = success ? ActivityContent(state: SyncActivityState.done, staleDate: nil) : nil
                    let policy: ActivityUIDismissalPolicy = success ? .after(Date().addingTimeInterval(120)) : .immediate
                    for activity in Activity<SyncActivityAttributes>.activities { await activity.end(content, dismissalPolicy: policy) }
                }
            }
            if let task {
                Self.log.info("task completed, success: \(success)")
                // The system keeps showing the last subtitle beside its checkmark, so it must say how the sync ended.
                if success { task.progress.completedUnitCount = 100 }
                let outcome = success ? String(localized: "activity.done", bundle: #bundle) : String(localized: "activity.stopped", bundle: #bundle)
                task.updateTitle(task.title, subtitle: outcome)
                task.setTaskCompleted(success: success)
            }
            task = nil
        #endif
    }

    #if os(iOS)
        private func submitTask(_ state: SyncActivityState) {
            let scheduler = BGTaskScheduler.shared
            // Continued-processing handlers may register after launch; a fresh id per sync never registers twice.
            let identifier = "\(Self.taskPrefix).\(UUID().uuidString)"
            let registered = scheduler.register(forTaskWithIdentifier: identifier, using: .main) { task in
                MainActor.assumeIsolated { self.began(task) }
            }
            guard registered else {
                Self.log.error("task registration refused")
                return startActivity()
            }
            let title = String(localized: "activity.title", bundle: #bundle)
            let subtitle = state.stage.title
            // Submission must not run on the main thread.
            Task.detached {
                let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
                request.strategy = .fail
                do {
                    if #available(iOS 27, *) {
                        try await BGTaskScheduler.shared.submitTaskRequest(request)
                    } else {
                        try BGTaskScheduler.shared.submit(request)
                    }
                    SyncSession.log.info("task submitted")
                } catch {
                    SyncSession.log.error("task submission failed: \((error as NSError).code)")
                    await self.startActivity()
                }
            }
        }

        /// Three paced bank steps without an update means the sync has stalled.
        nonisolated static func staleDate(now: Date = Date()) -> Date { now.addingTimeInterval(3 * SyncProgress.stepDuration) }

        /// Our own Live Activity, for a sync the system would not let run in the background.
        private func startActivity() {
            guard running, !hasActivity, let state = lastState, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            hasActivity =
                (try? Activity.request(attributes: SyncActivityAttributes(), content: ActivityContent(state: state, staleDate: Self.staleDate()))) != nil
        }

        private func began(_ bgTask: BGTask) {
            guard let task = bgTask as? BGContinuedProcessingTask else { return bgTask.setTaskCompleted(success: false) }
            // The sync may have ended between submit and launch.
            guard running, let state = lastState else { return task.setTaskCompleted(success: true) }
            Self.log.info("task began")
            self.task = task
            task.progress.totalUnitCount = 100
            task.expirationHandler = { [weak self] in
                SyncSession.log.info("task expired")
                Task { @MainActor in self?.cancel?() }
            }
            report(state, to: task)
        }

        private func report(_ state: SyncActivityState, to task: BGContinuedProcessingTask) {
            task.progress.completedUnitCount = Int64(state.percent)
            task.updateTitle(task.title, subtitle: state.stage.title)
        }
    #endif
}
