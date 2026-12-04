// holo's home-screen widgets and its recording Live Activity, as on Android
// (RecordWidgetProvider, RecentRecordingsWidgetProvider, the recording
// notification). Data comes from Dart through home_widget's App Group
// (widget_data_service.dart); wording from Dart or Localizable.strings.

import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct HoloWidgetsBundle: WidgetBundle {
  var body: some Widget {
    RecordWidget()
    RecentRecordingsWidget()
    RecordingLiveActivity()
  }
}

// Android's widget_background (#DD1E1E2E) and text colours.
private enum Look {
  static let background = Color(red: 0x1E / 255, green: 0x1E / 255, blue: 0x2E / 255)
  static let title = Color.white
  static let item = Color(white: 0xEE / 255)
  static let duration = Color(white: 0xAA / 255)
  static let date = Color(white: 0x88 / 255)
  static let recording = Color.red
}

// MARK: Data

struct RecentItem: Identifiable {
  let id: String
  let title: String
  let durationMs: Int
  let createdAt: String
}

struct HoloEntry: TimelineEntry {
  let date: Date
  let isRecording: Bool
  let recent: [RecentItem]
}

struct HoloProvider: TimelineProvider {
  func placeholder(in context: Context) -> HoloEntry {
    HoloEntry(date: Date(), isRecording: false, recent: [])
  }

  func getSnapshot(in context: Context, completion: @escaping (HoloEntry) -> Void) {
    completion(read())
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<HoloEntry>) -> Void) {
    // Dart reloads the widgets when anything changes (HomeWidget.updateWidget).
    completion(Timeline(entries: [read()], policy: .never))
  }

  private func read() -> HoloEntry {
    let prefs = HoloShared.defaults
    var recent: [RecentItem] = []
    if let json = prefs?.string(forKey: "widget_recent_recordings"),
       let list = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]] {
      recent = list.prefix(5).map {
        RecentItem(
          id: $0["id"] as? String ?? "",
          title: $0["title"] as? String ?? "",
          durationMs: ($0["durationMs"] as? NSNumber)?.intValue ?? 0,
          createdAt: $0["createdAt"] as? String ?? "")
      }
    }
    return HoloEntry(
      date: Date(), isRecording: prefs?.bool(forKey: "widget_is_recording") ?? false, recent: recent)
  }
}

/// Same formats as RecentRecordingsWidgetProvider.kt: "3m 12s" / "45s", "MM/DD".
private func formatDuration(_ ms: Int) -> String {
  let total = ms / 1000
  return total / 60 > 0 ? "\(total / 60)m \(total % 60)s" : "\(total % 60)s"
}

private func formatDate(_ iso: String) -> String {
  let parts = iso.split(separator: "T").first?.split(separator: "-") ?? []
  return parts.count == 3 ? "\(parts[1])/\(parts[2])" : String(iso.prefix(10))
}

private func recordIcon(_ isRecording: Bool) -> String {
  isRecording ? "stop.fill" : "mic.fill"
}

// MARK: Record (1x1)

struct RecordWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "HoloRecordWidget", provider: HoloProvider()) { entry in
      // WidgetRecordIntent records without opening holo, or opens it when it can't.
      Button(intent: WidgetRecordIntent()) {
        Image(systemName: recordIcon(entry.isRecording))
          .font(.system(size: 44, weight: .semibold))
          .foregroundStyle(entry.isRecording ? Look.recording : Look.title)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text("widget_record_description"))
      .containerBackground(Look.background, for: .widget)
    }
    .configurationDisplayName(Text("widget_record_name"))
    .description(Text("widget_record_description"))
    .supportedFamilies([.systemSmall])
  }
}

// MARK: Recent recordings

struct RecentRecordingsView: View {
  let entry: HoloEntry
  @Environment(\.widgetFamily) private var family

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text("app_widget_title")
          .font(.system(size: 16, weight: .bold))
          .foregroundStyle(Look.title)
        Spacer()
        Button(intent: WidgetRecordIntent()) {
          Image(systemName: recordIcon(entry.isRecording))
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(entry.isRecording ? Look.recording : Look.title)
            .frame(width: 32, height: 32)
            .accessibilityLabel(Text("widget_record_description"))
        }
        .buttonStyle(.plain)
      }
      .padding(.bottom, 6)
      ForEach(entry.recent.prefix(family == .systemLarge ? 5 : 3)) { item in
        Link(destination: HoloShared.recordingLink(item.id)) {
          HStack(spacing: 8) {
            Text(item.title)
              .font(.system(size: 13))
              .foregroundStyle(Look.item)
              .lineLimit(1)
            Spacer(minLength: 0)
            Text(formatDuration(item.durationMs))
              .font(.system(size: 12))
              .foregroundStyle(Look.duration)
            Text(formatDate(item.createdAt))
              .font(.system(size: 11))
              .foregroundStyle(Look.date)
          }
          .padding(.vertical, 5)
        }
      }
      Spacer(minLength: 0)
    }
  }
}

struct RecentRecordingsWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "HoloRecentRecordingsWidget", provider: HoloProvider()) { entry in
      RecentRecordingsView(entry: entry)
        .containerBackground(Look.background, for: .widget)
    }
    .configurationDisplayName(Text("widget_recent_name"))
    .description(Text("widget_recent_description"))
    .supportedFamilies([.systemMedium, .systemLarge])
  }
}

// MARK: Recording Live Activity

private struct ActivityTimer: View {
  let state: RecordingActivityAttributes.ContentState

  var body: some View {
    if state.paused {
      Text(state.pausedText)
    } else {
      Text(timerInterval: state.startedAt...Date.distantFuture, countsDown: false)
    }
  }
}

private struct ActivityButtons: View {
  let attributes: RecordingActivityAttributes
  let state: RecordingActivityAttributes.ContentState

  var body: some View {
    HStack(spacing: 8) {
      Button(intent: RecordingToggleIntent()) {
        Label(state.toggleLabel, systemImage: state.paused ? "play.fill" : "pause.fill")
          .frame(maxWidth: .infinity)
      }
      Button(intent: RecordingStopIntent()) {
        Label(attributes.stopLabel, systemImage: "stop.fill")
          .frame(maxWidth: .infinity)
      }
      Button(intent: RecordingDeleteIntent()) {
        Label(attributes.deleteLabel, systemImage: "trash")
          .frame(maxWidth: .infinity)
      }
    }
    .font(.system(size: 14, weight: .semibold))
    .buttonStyle(.bordered)
    .tint(.white)
  }
}

struct RecordingLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: RecordingActivityAttributes.self) { context in
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 10) {
          Image(systemName: "mic.fill")
            .foregroundStyle(context.state.paused ? Look.duration : Look.recording)
          Text(context.attributes.title)
            .font(.system(size: 16, weight: .semibold))
          Spacer()
          ActivityTimer(state: context.state)
            .font(.system(size: 16, weight: .semibold).monospacedDigit())
            .multilineTextAlignment(.trailing)
        }
        ActivityButtons(attributes: context.attributes, state: context.state)
      }
      .foregroundStyle(.white)
      .padding(16)
      .activityBackgroundTint(Look.background)
      .activitySystemActionForegroundColor(.white)
      .widgetURL(context.attributes.openURL)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Image(systemName: "mic.fill")
            .foregroundStyle(context.state.paused ? Look.duration : Look.recording)
            .padding(.leading, 6)
        }
        DynamicIslandExpandedRegion(.center) {
          Text(context.attributes.title).font(.system(size: 15, weight: .semibold))
        }
        DynamicIslandExpandedRegion(.trailing) {
          ActivityTimer(state: context.state)
            .font(.system(size: 15, weight: .semibold).monospacedDigit())
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: 110)
        }
        DynamicIslandExpandedRegion(.bottom) {
          ActivityButtons(attributes: context.attributes, state: context.state)
        }
      } compactLeading: {
        Image(systemName: "mic.fill")
          .foregroundStyle(context.state.paused ? Look.duration : Look.recording)
      } compactTrailing: {
        if context.state.paused {
          Image(systemName: "pause.fill").foregroundStyle(Look.duration)
        } else {
          ActivityTimer(state: context.state)
            .monospacedDigit()
            .frame(maxWidth: 56)
        }
      } minimal: {
        Image(systemName: "mic.fill")
          .foregroundStyle(context.state.paused ? Look.duration : Look.recording)
      }
      .widgetURL(context.attributes.openURL)
    }
  }
}
