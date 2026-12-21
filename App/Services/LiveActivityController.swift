import Foundation
import ActivityKit
import AviationCore

/// Starts, updates and ends the flight Live Activity with **local** ActivityKit updates (no push: the free
/// Personal Team has no APNs). Updates only happen while the app runs; in between, the system keeps the
/// countdown ticking and marks content stale after `staleDate`.
@MainActor
final class LiveActivityController {
    private(set) var lastError: String?
    private var current: Activity<FlightActivityAttributes>?
    private var lastState: FlightActivityState?
    /// Aircraft whose activity the user swiped away. Not restarted for that aircraft; cleared when the target changes
    /// or Live Activities are switched off and on.
    private var dismissedTargetID: String?

    init() {
        // Adopt an activity left from a previous launch; end any duplicates.
        let existing = Activity<FlightActivityAttributes>.activities
        current = existing.first { $0.activityState == .active || $0.activityState == .stale }
        for a in existing where a.id != current?.id {
            // ActivityKit's Activity is not marked Sendable, but its update/end APIs are safe to call from any context.
            nonisolated(unsafe) let duplicate = a
            Task { await duplicate.end(nil, dismissalPolicy: .immediate) }
        }
        lastState = current?.content.state
    }

    var areActivitiesEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }
    var isRunning: Bool { current != nil }

    /// Brings the activity in line with the tracking state. Safe to call often: unchanged content is not re-sent.
    func sync(targetID: String?, state: FlightActivityState?, enabled: Bool, staleAfter: TimeInterval) async {
        guard enabled, let targetID, let state else {
            if !enabled { dismissedTargetID = nil }
            await endCurrent(finalState: nil, dismissal: .immediate)
            return
        }
        if dismissedTargetID != targetID { dismissedTargetID = nil }
        if let activity = current, activity.attributes.targetID == targetID,
           activity.activityState == .dismissed || activity.activityState == .ended {
            // Removed by the user (or by iOS after its time limit): do not bring it back for the same aircraft.
            dismissedTargetID = targetID
            current = nil
            lastState = nil
        }
        if dismissedTargetID == targetID { return }
        let content = ActivityContent(state: state, staleDate: state.staleDate(staleAfter: staleAfter))

        if let activity = current, activity.attributes.targetID == targetID,
           activity.activityState == .active || activity.activityState == .stale {
            if state != lastState {
                nonisolated(unsafe) let target = activity
                await target.update(content)
                lastState = state
            }
            if state.endedText != nil {
                // Leave the final state on the Lock Screen for a while, then let iOS remove it.
                await endCurrent(finalState: state, dismissal: .after(.now.addingTimeInterval(30 * 60)))
            }
            return
        }

        // A different aircraft (or none running): replace.
        await endCurrent(finalState: nil, dismissal: .immediate)
        guard state.endedText == nil else { return }   // never start an activity for a flight that already ended
        guard areActivitiesEnabled else {
            lastError = "Live Activities are turned off for Aviation Live in iOS Settings."
            return
        }
        do {
            current = try Activity.request(attributes: FlightActivityAttributes(targetID: targetID, startedAt: .now),
                                           content: content, pushType: nil)
            lastState = state
            lastError = nil
        } catch {
            // Typically: app not in the foreground, or the system limit on activities.
            lastError = "Could not start the Live Activity: \(error.localizedDescription)"
        }
    }

    private func endCurrent(finalState: FlightActivityState?, dismissal: ActivityUIDismissalPolicy) async {
        guard let activity = current else { return }
        let content = finalState.map { ActivityContent(state: $0, staleDate: nil) }
        nonisolated(unsafe) let target = activity
        await target.end(content, dismissalPolicy: dismissal)
        current = nil
        lastState = nil
    }

}
