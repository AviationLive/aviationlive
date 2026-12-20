import SwiftUI
import WidgetKit
import ActivityKit
import AviationCore

@main
struct AviationLiveWidgetsBundle: WidgetBundle {
    var body: some Widget {
        FlightLiveActivity()
    }
}

struct FlightLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FlightActivityAttributes.self) { context in
            // Lock Screen and the banner on devices without Dynamic Island.
            FlightLockScreenView(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(Color.black.opacity(0.78))
                .activitySystemActionForegroundColor(.white)
                .environment(\.colorScheme, .dark)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { FlightIslandExpandedLeading(state: context.state) }
                DynamicIslandExpandedRegion(.trailing) { FlightIslandExpandedTrailing(state: context.state) }
                DynamicIslandExpandedRegion(.bottom) { FlightIslandExpandedBottom(state: context.state, isStale: context.isStale) }
            } compactLeading: {
                FlightIslandGlyph(state: context.state)
            } compactTrailing: {
                FlightIslandCompactTrailing(state: context.state)
            } minimal: {
                FlightIslandGlyph(state: context.state)
            }
            .keylineTint(FlightActivityStyle.accent)
        }
    }
}
