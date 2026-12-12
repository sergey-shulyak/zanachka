import DesignSystem
import Foundation
import MonthFeature
import OSLog
import SyncActivity

#if os(iOS)
    import ActivityKit
    import BackgroundTasks
    import UIKit
#endif

/// Runs a bank sync under a continued-processing task, so it may finish in the background with system progress.
/// The system draws that task's own Live Activity; ours starts only when the task is refused, so one shows at a time.
/// Logs carry only states and error codes.
@MainActor final class SyncSession: SyncReporter {
    static let taskPrefix = "dev.void-echo.zanachka.sync"
    nonisolated static let log = Logger(subsystem: "dev.void-echo.zanachka", category: "sync")

    #if os(iOS)
        /// The id of our own Live Activity, so one sync never updates or ends another's.
        private var activityID: String?
        private var task: BGContinuedProcessingTask?
        private var taskIdentifier: String?
        /// Counts syncs, so a late submission result from an earlier one is ignored.
        private var generation = 0
        private var expired = false
        /// The highest percent shown; the system and the Live Activity never see it go back.
        private var reported = 0
        /// Activity updates run in order, so a late update never lands after the end.
        private var activityChain: Task<Void, Never>?
        private var cancel: (@MainActor () -> Void)?
        private var running = false
        private var lastState: SyncActivityState?
        private var latest = SyncProgress(stage: .starting)
        private var stepStartedAt = Date()
        /// Re-estimates the percent while a step runs, so it moves between bank answers; only while syncing.
        private var ticker: Task<Void, Never>?
    #endif

    /// Never lower than what was already shown, and within 0...100.
    nonisolated static func monotonic(_ percent: Int, after shown: Int) -> Int { min(100, max(percent, shown, 0)) }

    init() {
        #if os(iOS)
            _ = Self.launchCleanup
        #endif
    }

    func syncStarted(cancel: @escaping @MainActor () -> Void) {
        #if os(iOS)
            running = true
            generation += 1
            expired = false
            reported = 0
            SyncNotice.clear()
            self.cancel = cancel
            latest = SyncProgress(stage: .starting)
            stepStartedAt = Date()
            let state = SyncActivityState(stage: .starting, percent: 0)
            lastState = state
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(2))
                    guard let self else { return }
                    show()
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
            let percent = Self.monotonic(latest.percent(stepElapsed: Date().timeIntervalSince(stepStartedAt)), after: reported)
            reported = percent
            let state = SyncActivityState(stage: latest.stage, percent: percent)
            guard state != lastState else { return }
            lastState = state
            if let id = activityID {
                // Activities are not Sendable, so each update looks them up off the main actor.
                enqueueActivity {
                    for activity in Activity<SyncActivityAttributes>.activities where activity.id == id {
                        await activity.update(ActivityContent(state: state, staleDate: Self.staleDate()))
                    }
                }
            }
            if let task { report(state, to: task) }
        }
    #endif

    func syncEnded(success: Bool) {
        #if os(iOS)
            guard running else { return }
            running = false
            cancel = nil
            ticker?.cancel()
            ticker = nil
            lastState = nil
            taskIdentifier = nil
            let inBackground = UIApplication.shared.applicationState == .background
            if let id = activityID {
                activityID = nil
                enqueueActivity {
                    // A finished sync leaves its check on the lock screen briefly; a failed one goes at once.
                    let content = success ? ActivityContent(state: SyncActivityState.done, staleDate: nil) : nil
                    let policy: ActivityUIDismissalPolicy = success ? .after(Date().addingTimeInterval(120)) : .immediate
                    for activity in Activity<SyncActivityAttributes>.activities where activity.id == id { await activity.end(content, dismissalPolicy: policy) }
                }
            }
            let finishing = task
            task = nil
            let wasExpired = expired
            if let finishing {
                Self.log.info("task completed, success: \(success)")
                // The system keeps showing the last subtitle beside its checkmark, so it must say how the sync ended.
                if success { finishing.progress.completedUnitCount = 100 }
                let outcome = success ? String(localized: "activity.done", bundle: #bundle) : String(localized: "activity.stopped", bundle: #bundle)
                finishing.updateTitle(finishing.title, subtitle: outcome)
            }
            // The task ends once, after the notice is queued; an expired one ends first, as the system is about to stop the app.
            if wasExpired { finishing?.setTaskCompleted(success: success) }
            // The system shows its own banner when a task it kept alive ends; an expired one or none leaves the notice to us.
            let carriedByTask = finishing != nil && !wasExpired
            if inBackground {
                Task {
                    await SyncNotice.post(success: success, inBackground: true, carriedByTask: carriedByTask)
                    if !wasExpired { finishing?.setTaskCompleted(success: success) }
                }
            } else if !wasExpired {
                finishing?.setTaskCompleted(success: success)
            }
        #endif
    }

    #if os(iOS)
        private func submitTask(_ state: SyncActivityState) {
            let scheduler = BGTaskScheduler.shared
            // Continued-processing handlers may register after launch; a fresh id per sync never registers twice.
            let identifier = "\(Self.taskPrefix).\(UUID().uuidString)"
            let mine = generation
            let registered = scheduler.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
                MainActor.assumeIsolated {
                    guard let self else { return task.setTaskCompleted(success: true) }
                    self.began(task)
                }
            }
            guard registered else {
                Self.log.error("task registration refused")
                return startActivity(generation: mine)
            }
            taskIdentifier = identifier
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
                    await self.startActivity(generation: mine)
                }
            }
        }

        /// Three paced bank steps without an update means the sync has stalled.
        nonisolated static func staleDate(now: Date = Date()) -> Date { now.addingTimeInterval(3 * SyncProgress.stepDuration) }

        /// Our own Live Activity, for a sync the system would not let run in the background.
        private func startActivity(generation mine: Int) {
            guard running, mine == generation, activityID == nil, let state = lastState, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            activityID = (try? Activity.request(attributes: SyncActivityAttributes(), content: ActivityContent(state: state, staleDate: Self.staleDate())))?.id
        }

        private func enqueueActivity(_ work: @escaping @Sendable () async -> Void) {
            let previous = activityChain
            activityChain = Task.detached {
                await previous?.value
                await work()
            }
        }

        /// A Live Activity outlives its process, so one left by a killed app would show "syncing" for good.
        private static let launchCleanup: Void = {
            Task.detached {
                for activity in Activity<SyncActivityAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
            }
        }()

        private func began(_ bgTask: BGTask) {
            guard let task = bgTask as? BGContinuedProcessingTask else { return bgTask.setTaskCompleted(success: false) }
            // The sync may have ended between submit and launch, or a newer sync may own the screen.
            guard running, task.identifier == taskIdentifier, self.task == nil, let state = lastState else { return task.setTaskCompleted(success: true) }
            Self.log.info("task began")
            self.task = task
            task.progress.totalUnitCount = 100
            let mine = generation
            task.expirationHandler = { [weak self] in
                SyncSession.log.info("task expired")
                Task { @MainActor in
                    guard let self, self.generation == mine else { return }
                    self.expired = true
                    self.cancel?()
                }
            }
            report(state, to: task)
        }

        private func report(_ state: SyncActivityState, to task: BGContinuedProcessingTask) {
            task.progress.completedUnitCount = Int64(state.percent)
            task.updateTitle(task.title, subtitle: state.stage.title)
        }
    #endif
}
