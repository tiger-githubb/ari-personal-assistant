import SwiftUI
import WidgetKit

@main struct MemoWidgets: WidgetBundle {
  var body: some Widget {
    CaptureWidget()
    MemoControl()
  }
}

struct MemoControl: ControlWidget {
  var body: some ControlWidgetConfiguration {
    StaticControlConfiguration(kind: "fr.aristide.Memo.record") {
      ControlWidgetButton(action: ToggleRecording()) {
        Label("Enregistrer avec Aris", systemImage: "waveform.circle.fill")
      }
    }
    .displayName("Aris — Enregistrer")
    .description("Démarrer ou arrêter une prise audio sur ce Mac.")
  }
}

private struct CaptureEntry: TimelineEntry {
  let date = Date()
}

private struct CaptureProvider: TimelineProvider {
  func placeholder(in context: Context) -> CaptureEntry { CaptureEntry() }
  func getSnapshot(in context: Context, completion: @escaping (CaptureEntry) -> Void) {
    completion(CaptureEntry())
  }
  func getTimeline(in context: Context, completion: @escaping (Timeline<CaptureEntry>) -> Void) {
    completion(Timeline(entries: [CaptureEntry()], policy: .never))
  }
}

private struct CaptureWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "fr.aristide.Memo.quick", provider: CaptureProvider()) { _ in
      VStack(alignment: .leading, spacing: 10) {
        Label("Aris", systemImage: "waveform").font(.headline)
        Spacer()
        Button(intent: ToggleRecording()) {
          Label("Démarrer ou arrêter", systemImage: "record.circle")
            .font(.caption.bold()).fixedSize(horizontal: false, vertical: true)
        }.buttonStyle(.borderedProminent).tint(.red)
      }.containerBackground(.fill.tertiary, for: .widget)
    }
    .configurationDisplayName("Aris")
    .description("Enregistrer une note sur ce Mac.")
    .supportedFamilies([.systemSmall])
  }
}
