#if os(macOS)
  import AppIntents
  import Foundation

  struct ToggleRecording: AudioRecordingIntent {
    static var title: LocalizedStringResource = "Démarrer ou arrêter Aris"
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    // macOS can dispatch a background intent to the sandboxed widget instead of the recorder.
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @MainActor func perform() async throws -> IntentResultContainer<Never, Never, Never, Never> {
      #if CONTROL_EXTENSION
        throw NSError(
          domain: "Memo", code: 1,
          userInfo: [NSLocalizedDescriptionKey: "Ouvre Aris pour démarrer la prise."])
      #else
        let desk = Desk.shared
        let before = desk.recording
        await desk.toggleAndWait()
        guard desk.recording != before else {
          throw Problem(desk.notice.isEmpty ? "Aris est occupé." : desk.notice)
        }
        return .result()
      #endif
    }
  }
#endif

#if os(macOS) && !CONTROL_EXTENSION
  struct ArisShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
      AppShortcut(
        intent: ToggleRecording(),
        phrases: [
          "Enregistrer avec \(.applicationName)",
          "Basculer la capture dans \(.applicationName)",
        ], shortTitle: "Enregistrer avec Aris", systemImageName: "waveform.circle.fill")
    }
  }
#endif
