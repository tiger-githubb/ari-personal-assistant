import AVFoundation
import Carbon.HIToolbox
import SwiftUI

// MARK: - Dictée

/// Une phrase courte revient en texte modifiable. Un propos plus long devient une note, triée par Ari.
@MainActor final class Dictation: ObservableObject {
  static let shared = Dictation()
  enum Phase { case idle, starting, recording, transcribing }
  enum Heard {
    case text(String)
    case note(UUID)
    case nothing
  }
  @Published private(set) var phase = Phase.idle
  @Published private(set) var owner: UUID?
  private var recorder: AVAudioRecorder?
  private var input: SelectedInput?
  private var file: URL?
  private var started = Date()
  private var project = ""
  private var done: (Heard) -> Void = { _ in }

  var elapsed: Int { Int(input?.seconds ?? recorder?.currentTime ?? 0) }
  var level: Double {
    if let input { return input.level }
    guard let recorder else { return 0 }
    recorder.updateMeters()
    return max(0, min(1, (Double(recorder.averagePower(forChannel: 0)) + 60) / 60))
  }

  func start(_ owner: UUID, project: String = "", done: @escaping (Heard) -> Void) {
    guard phase == .idle else { return }
    guard Desk.shared.recording == nil && !Desk.shared.pending else {
      Toast.shared.show("Un enregistrement est déjà en cours", "Voir") {
        Desk.shared.show()
        if let id = Desk.shared.recording { Journal.shared.go(.note, id) }
      }
      return
    }
    phase = .starting
    self.owner = owner
    self.project = project
    self.done = done
    Task {
      do {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
          throw Problem("Autorise le microphone pour Ari dans Confidentialité et sécurité.")
        }
        Desk.shared.silence()
        let url = FileManager.default.temporaryDirectory.appending(
          path: "Ari-" + UUID().uuidString + ".m4a")
        file = url
        let uid = UserDefaults.standard.string(forKey: "inputUID") ?? ""
        if uid.isEmpty {
          let r = try AVAudioRecorder(
            url: url,
            settings: [
              AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
              AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96000,
            ])
          r.isMeteringEnabled = true
          guard r.record() else { throw Problem("Microphone indisponible.") }
          recorder = r
        } else {
          let source = SelectedInput()
          source.interrupted = { _ in Task { @MainActor in self.stop() } }
          try await source.start(uid: uid, url: url)
          input = source
        }
        started = Date()
        phase = .recording
      } catch {
        Toast.shared.show(error.localizedDescription, "OK") {}
        finish(.nothing)
      }
    }
  }

  private func close() async {
    recorder?.stop()
    await input?.stop()
    recorder = nil
    input = nil
  }
  private func finish(_ heard: Heard) {
    let done = done
    if let file { try? FileManager.default.removeItem(at: file) }
    file = nil
    self.done = { _ in }
    phase = .idle
    owner = nil
    done(heard)
  }

  func stop() {
    guard phase == .recording, let file else { return }
    phase = .transcribing
    Task {
      await close()
      let language = UserDefaults.standard.string(forKey: "language") ?? "fr-FR"
      do {
        let passages = try await Local.transcribe(
          file, label: "", language: language, names: Array(Lexicon.shared.vocabulary.prefix(100)))
        let text = Lexicon.shared.correct(passages.map(\.text).joined(separator: " "))
        if text.isEmpty {
          Toast.shared.show("Je n’ai rien entendu", "OK") {}
          finish(.nothing)
        } else if Self.single(text) {
          finish(.text(text.trimmingCharacters(in: CharacterSet(charactersIn: " ."))))
        } else {
          keep(file)
        }
      } catch {
        // La voix n'est jamais perdue : la prise reste dans Enregistrements.
        keep(file)
      }
    }
  }
  private func keep(_ file: URL) {
    if let id = Desk.shared.adopt(file, created: started, project: project) {
      finish(.note(id))
    } else {
      finish(.nothing)
    }
  }
  /// Abandonne une dictée courte. Au-delà de vingt secondes, elle est conservée.
  func cancel() {
    guard phase == .recording, let file else { return }
    let long = elapsed > 20
    phase = .transcribing
    Task {
      await close()
      if long { keep(file) } else { finish(.nothing) }
    }
  }

  /// Une seule action, assez courte pour tenir dans le champ.
  static func single(_ text: String) -> Bool {
    // La date, l'heure et le projet ne comptent pas : « à 16 heures et demie » n'est pas une seconde action.
    let text = Draft(text).name
    let words = text.split(separator: " ").count
    let sentences = text.split(whereSeparator: { ".!?".contains($0) }).filter {
      $0.contains(where: \.isLetter)
    }.count
    return words <= 14 && sentences <= 1
      && plain(text).range(
        of: "\\b(et|puis|ensuite|aussi|egalement)\\b", options: .regularExpression) == nil
  }
  static func tidy(_ text: String) -> String {
    let s = text.replacingOccurrences(of: "’", with: "'").replacingOccurrences(
      of:
        "^(?:alors |bon |euh |ok )*(?:(?:ajoute|crée|créer|ajouter)(?: une tâche)?\\s*[:,]?\\s+(?:de |d')?|note\\s*[:,]\\s*|note (?:de |d')(?=\\w+(?:er|ir|re)\\b)|rappelle[- ]moi,? (?:de |d')|n'oublie pas (?:de |d')|il faut (?!qu)|je dois |j'ai à |je veux |je voudrais |(?:est-ce que )?tu peux (?:me rappeler (?:de |d'))?)",
      with: "", options: [.regularExpression, .caseInsensitive]
    ).trimmingCharacters(in: CharacterSet(charactersIn: " .,:;"))
    return s.prefix(1).uppercased() + s.dropFirst()
  }
}

extension Desk {
  /// Range un fichier dicté parmi les prises, puis le traite comme une note vocale.
  func adopt(_ file: URL, created: Date, project: String = "") -> UUID? {
    var take = Take(created: created, title: "Note vocale", project: project)
    take.meeting = false
    do {
      try take.save()
      try FileManager.default.copyItem(at: file, to: take.folder.appending(path: take.audio))
      takes.insert(take, at: 0)
      Whereabouts.shared.note(take.id)
      process(take.id)
      return take.id
    } catch {
      report(error.localizedDescription)
      return nil
    }
  }
}

/// Le bouton micro d'un champ, avec son niveau et sa durée.
struct DictationButton: View {
  let owner: UUID
  let toggle: () -> Void
  @ObservedObject var dictation = Dictation.shared
  var body: some View {
    let mine = dictation.owner == owner
    HStack(spacing: 9) {
      if mine && dictation.phase == .recording {
        TimelineView(.periodic(from: .now, by: 0.12)) { _ in
          HStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { i in
              Capsule().fill(Color.red).frame(
                width: 3, height: 5 + 15 * dictation.level * [0.5, 0.8, 1, 0.8, 0.5][i])
            }
            Text(stamp(dictation.elapsed)).font(.callout.monospacedDigit()).padding(.leading, 4)
          }.frame(height: 20)
        }
      }
      if mine && (dictation.phase == .transcribing || dictation.phase == .starting) {
        ProgressView().controlSize(.small)
      } else {
        Button(
          mine ? "Terminer la dictée" : "Dicter",
          systemImage: mine ? "stop.circle.fill" : "mic.fill", action: toggle
        ).labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(mine ? .red : brand)
          .disabled(!mine && dictation.phase != .idle)
          .help(mine ? "Terminer" : "Dicte une tâche, ou toute ta journée")
      }
    }.font(.system(size: 16))
  }
}

// MARK: - Raccourci global

enum HotKey: Int, CaseIterable {
  case none, shiftOption, controlOption, commandShift
  var label: String {
    switch self {
    case .none: "Aucun"
    case .shiftOption: "⇧⌥ Espace"
    case .controlOption: "⌃⌥ Espace"
    case .commandShift: "⇧⌘ Espace"
    }
  }
  var modifiers: Int {
    switch self {
    case .none: 0
    case .shiftOption: shiftKey | optionKey
    case .controlOption: controlKey | optionKey
    case .commandShift: cmdKey | shiftKey
    }
  }
  static var current: HotKey {
    HotKey(rawValue: UserDefaults.standard.object(forKey: "hotkey") as? Int ?? 1) ?? .shiftOption
  }
}

@MainActor final class Shortcut {
  static let shared = Shortcut()
  private var key: EventHotKeyRef?
  private var installed = false
  func apply() {
    if !installed {
      var kind = EventTypeSpec(
        eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
      InstallEventHandler(
        GetApplicationEventTarget(),
        { _, _, _ in
          Task { @MainActor in CapturePanel.shared.trigger() }
          return noErr
        }, 1, &kind, nil, nil)
      installed = true
    }
    if let key { UnregisterEventHotKey(key) }
    key = nil
    let choice = HotKey.current
    guard choice != .none else { return }
    let status = RegisterEventHotKey(
      UInt32(kVK_Space), UInt32(choice.modifiers), EventHotKeyID(signature: 0x4152_4953, id: 1),
      GetApplicationEventTarget(), 0, &key)
    if status != noErr {
      Desk.shared.notice = "Le raccourci \(choice.label) est déjà pris. Choisis-en un autre dans Réglages."
    }
  }
}

private final class FloatingPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override func cancelOperation(_ sender: Any?) { CapturePanel.shared.escape() }
}

@MainActor final class CapturePanel: NSObject, ObservableObject, NSWindowDelegate {
  static let shared = CapturePanel()
  @Published var note: UUID?
  /// Change à chaque nouvel appui, pour lancer ou terminer la dictée.
  @Published private(set) var pulse = 0
  @Published private(set) var session = UUID()
  private var panel: FloatingPanel?

  func trigger() {
    if panel?.isVisible == true { pulse += 1 } else { open() }
  }
  func open() {
    note = nil
    session = UUID()
    let p =
      panel
      ?? {
        let p = FloatingPanel(
          contentRect: NSRect(x: 0, y: 0, width: 660, height: 600),
          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.delegate = self
        p.title = "Ajout rapide Ari"
        p.contentView = NSHostingView(
          rootView: CaptureBar().environment(\.locale, Locale(identifier: "fr_FR")))
        panel = p
        return p
      }()
    let mouse = NSEvent.mouseLocation
    let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
    if let area = screen?.visibleFrame {
      p.setFrameOrigin(NSPoint(x: area.midX - 330, y: area.maxY - area.height * 0.16 - 600))
    }
    p.makeKeyAndOrderFront(nil)
  }
  func close() { panel?.orderOut(nil) }
  func escape() {
    if Dictation.shared.phase == .recording { Dictation.shared.cancel() } else { close() }
  }
  func windowDidResignKey(_ notification: Notification) {
    // Une dictée ou une note en cours de tri reste visible.
    if Dictation.shared.phase == .idle && note == nil { close() }
  }
}

struct CaptureBar: View {
  @ObservedObject var panel = CapturePanel.shared
  @ObservedObject var desk = Desk.shared
  @ObservedObject var dictation = Dictation.shared
  var body: some View {
    VStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 12) {
        QuickAdd(floating: true) { panel.note = $0 }.id(panel.session)
        if let id = panel.note, let take = desk.takes.first(where: { $0.id == id }) {
          if desk.jobs.contains(id) {
            HStack(spacing: 10) {
              ProgressView().controlSize(.small)
              Text(take.stage).foregroundStyle(.secondary)
              Spacer()
              Button("Continuer sans attendre") { panel.close() }.buttonStyle(.plain)
                .foregroundStyle(brand)
            }.padding(.horizontal, 14).padding(.bottom, 4)
          } else if take.analysis?.pending.isEmpty == false {
            ScrollView { ReviewCard(take: take) }.frame(maxHeight: 380).fixedSize(
              horizontal: false, vertical: true)
          } else {
            HStack {
              Text(
                take.transcript.isEmpty ? "La transcription n’a pas abouti." : "C’est rangé.")
              Spacer()
              Button("Ouvrir la note") {
                panel.close()
                desk.show()
                Journal.shared.go(.note, id)
              }
            }.padding(.horizontal, 14).padding(.bottom, 4)
          }
        } else {
          Text(
            dictation.phase == .recording
              ? "Parle librement. Le raccourci termine la dictée, Échap l’annule."
              : "Entrée pour ajouter  ·  \(HotKey.current.label) pour dicter  ·  Échap pour fermer"
          ).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.bottom, 2)
        }
      }.padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.28), radius: 22, y: 10)
      ToastView()
      Spacer(minLength: 0)
    }.padding(24).frame(width: 660, height: 600, alignment: .top).font(.system(size: 14)).tint(
      brand)
  }
}

extension Take {
  var workKey: String { "travail-" + id.uuidString }
  var reviewKey: String { "revue-" + id.uuidString }
  /// Ce qu'Ari est en train de faire de cette prise.
  var stage: String {
    transcript.isEmpty
      ? "J’écoute et je transcris…"
      : summary.isEmpty ? "Je résume…" : "Je cherche les tâches, idées et personnes…"
  }
}
