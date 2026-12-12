import ActivityKit
import SwiftUI
import WidgetKit

private struct SessionIcon: View {
    let state: MicSession.ContentState
    var body: some View {
        Image(systemName: state.symbol)
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(.black)
            .frame(width: 42, height: 42)
            .background(state.mode == .live ? Color(red: 0.59, green: 0.79, blue: 1) : .gray, in: Circle())
            .overlay(Circle().stroke(.white.opacity(0.22), style: StrokeStyle(lineWidth: 3, dash: [1.8, 2.4])).padding(-4))
            .padding(5)
            .accessibilityHidden(true)
    }
}

private struct SessionControl: View {
    let context: ActivityViewContext<MicSession>
    var body: some View {
        let isMuted = context.state.mode == .muted
        if !context.isStale && context.state.mode != .ended && context.state.mode != .interrupted {
            Button(intent: SetNearMicMute(session: context.attributes.sessionID, mute: !isMuted)) {
                Text(isMuted ? "Unmute" : "Mute").font(.subheadline.weight(.semibold))
                    .frame(minWidth: 60, minHeight: 34).lineLimit(1).minimumScaleFactor(0.8)
            }.buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.white)
        }
    }
}

@main
struct NearMicWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MicSession.self) { context in
            HStack(spacing: 13) {
                SessionIcon(state: context.state)
                VStack(alignment: .leading, spacing: 2) {
                    Text("NearMic").font(.headline)
                    Text(context.isStale ? "Check connection" : context.state.summary)
                        .font(.subheadline).foregroundStyle(.white.opacity(0.8))
                }.accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                SessionControl(context: context)
            }
            .foregroundStyle(.white)
            .padding(16)
            .activityBackgroundTint(Color(red: 0.055, green: 0.075, blue: 0.12))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 9) {
                        SessionIcon(state: context.state)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("NearMic").font(.headline)
                            Text(context.state.summary).font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(.leading, 2)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    SessionControl(context: context).padding(.top, 5)
                }
            } compactLeading: {
                Image(systemName: context.state.symbol).foregroundStyle(.white)
                    .accessibilityLabel("NearMic")
            } compactTrailing: {
                Text(context.state.mode == .live ? "NearMic" :
                    context.state.mode == .muted ? "Muted" : "Paused")
                    .font(.caption2.weight(.semibold)).monospacedDigit()
            } minimal: {
                Image(systemName: context.state.symbol)
                    .accessibilityLabel("NearMic, " + context.state.summary)
            }
        }
    }
}
