import CoreAudio
import SwiftUI

// MARK: - Remarquer un appel sur le Mac

/// Une app d'appel qui utilise à la fois le micro et la sortie son. Ari propose, et n'enregistre jamais seul.
@MainActor final class Calls: ObservableObject {
  static let shared = Calls()
  enum Moment: Equatable { case offer, over }
  @Published private(set) var app = ""
  @Published private(set) var moment = Moment.offer
  private var panel: NSPanel?
  private var streak = 0
  private var silence = 0
  private var current: String?
  private var answered = false
  private var followed: UUID?
  private var next = Date.distantPast

  static let apps: [(prefix: String, name: String)] = [
    ("net.whatsapp.WhatsApp", "WhatsApp"), ("com.apple.FaceTime", "FaceTime"), ("com.apple.avconferenced", "FaceTime"),
    ("us.zoom.xos", "Zoom"), ("com.microsoft.teams", "Teams"), ("com.hnc.Discord", "Discord"),
    ("com.tinyspeck.slackmacgap", "Slack"), ("ru.keepcoder.Telegram", "Telegram"), ("com.tdesktop.Telegram", "Telegram"),
    ("org.whispersystems.signal-desktop", "Signal"), ("com.skype.skype", "Skype"), ("com.google.Chrome", "Chrome"),
    ("com.apple.WebKit.GPU", "Safari"), ("org.mozilla", "Firefox"), ("com.microsoft.edgemac", "Edge"),
    ("company.thebrowser", "Arc"), ("com.brave.Browser", "Brave"),
  ]
  static func name(_ bundle: String) -> String? { apps.first { bundle.hasPrefix($0.prefix) }?.name }
  static var enabled: Bool { UserDefaults.standard.object(forKey: "callOffer") as? Bool ?? true }

  /// Appelé chaque seconde par l'horloge de l'app. Aucun son n'est écouté ici.
  func tick() {
    guard Self.enabled, Date() >= next else { return }
    next = Date().addingTimeInterval(3)
    observe(Self.active(), recording: Desk.shared.recording)
  }
  /// Deux constats de suite évitent de réagir à un essai de micro. L'appel est fini après trois absences.
  func observe(_ found: String?, recording: UUID?) {
    if let found {
      silence = 0
      if found != current {
        current = found
        streak = 0
        answered = false
      }
      streak += 1
      if recording != nil { answered = true }
      if streak >= 2, !answered, recording == nil {
        answered = true
        show(found, .offer)
      }
      return
    }
    guard current != nil else { return }
    silence += 1
    guard silence >= 3 else { return }
    let ended = current ?? ""
    current = nil
    streak = 0
    if moment == .offer { hide() }
    if let followed, followed == recording { show(ended, .over) }
    followed = nil
  }
  func accept() {
    let over = moment == .over
    hide()
    if over {
      if Desk.shared.recording != nil { Desk.shared.toggle() }
      return
    }
    let name = app
    Task {
      await Desk.shared.recordCall(name)
      followed = Desk.shared.recording
    }
  }
  func hide() { panel?.orderOut(nil) }
  func never() {
    UserDefaults.standard.set(false, forKey: "callOffer")
    hide()
  }
  var visible: Bool { panel?.isVisible == true }

  private func show(_ name: String, _ moment: Moment) {
    app = name
    self.moment = moment
    let p =
      panel
      ?? {
        let p = NSPanel(
          contentRect: NSRect(x: 0, y: 0, width: 380, height: 150), styleMask: [.borderless, .nonactivatingPanel],
          backing: .buffered, defer: false)
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.title = "Appel détecté par Ari"
        p.contentView = NSHostingView(rootView: CallOffer().environment(\.locale, Locale(identifier: "fr_FR")))
        panel = p
        return p
      }()
    if let area = NSScreen.main?.visibleFrame {
      p.setFrameOrigin(NSPoint(x: area.maxX - 392, y: area.maxY - 160))
    }
    // Sans prendre le clavier : l'appel reste au premier plan.
    p.orderFrontRegardless()
  }

  static func active() -> String? {
    var property = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    let system = AudioObjectID(kAudioObjectSystemObject)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr, size > 0 else { return nil }
    var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(system, &property, 0, nil, &size, &list) == noErr else { return nil }
    func on(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool {
      var p = AudioObjectPropertyAddress(
        mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
      var value: UInt32 = 0
      var size = UInt32(MemoryLayout<UInt32>.size)
      return AudioObjectGetPropertyData(id, &p, 0, nil, &size, &value) == noErr && value != 0
    }
    var inputs = Set<String>(), outputs = Set<String>()
    for id in list {
      let input = on(id, kAudioProcessPropertyIsRunningInput), output = on(id, kAudioProcessPropertyIsRunningOutput)
      guard input || output else { continue }
      var p = AudioObjectPropertyAddress(
        mSelector: kAudioProcessPropertyBundleID, mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
      var bundle: Unmanaged<CFString>?
      var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
      guard AudioObjectGetPropertyData(id, &p, 0, nil, &size, &bundle) == noErr,
        let name = (bundle?.takeRetainedValue() as String?).flatMap(name)
      else { continue }
      if input { inputs.insert(name) }
      if output { outputs.insert(name) }
    }
    // Les navigateurs séparent parfois le micro et le son en deux processus.
    return inputs.intersection(outputs).sorted().first
  }
}

struct CallOffer: View {
  @ObservedObject var calls = Calls.shared
  var body: some View {
    let over = calls.moment == .over
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        Image(systemName: over ? "phone.down.fill" : "phone.fill").foregroundStyle(brand)
        Text(over ? "L’appel est terminé. J’arrête ?" : "Tu es en appel sur \(calls.app). J’enregistre ?")
          .font(.headline)
        Spacer(minLength: 0)
        if !over {
          Menu {
            Button("Ne plus proposer") { calls.never() }
          } label: {
            Image(systemName: "ellipsis")
          }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
      }
      if !over {
        Text("Préviens la personne avant d’accepter.").font(.callout).foregroundStyle(.secondary)
      }
      HStack {
        Spacer()
        Button(over ? "Continuer" : "Pas maintenant") { calls.hide() }
        Button(over ? "Arrêter" : "Enregistrer") { calls.accept() }.buttonStyle(.borderedProminent)
      }
    }.padding(16).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
      .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.12)))
      .shadow(color: .black.opacity(0.22), radius: 12, y: 5).padding(12)
      .frame(width: 380, height: 150, alignment: .top).tint(brand)
  }
}

extension Desk {
  func recordCall(_ app: String) async {
    guard recording == nil, !pending else { return }
    planned = ("Appel \(app) en cours", [])
    await toggleAndWait()
  }
}
