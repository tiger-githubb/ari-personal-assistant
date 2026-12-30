import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications
import WidgetKit

// ARI_HOME isole les données d'une copie de test.
let home =
  ProcessInfo.processInfo.environment["ARI_HOME"].map { URL(fileURLWithPath: $0) }
  ?? URL.applicationSupportDirectory.appending(path: "The Brain")
let root = home.appending(path: "Memo")

struct Take: Identifiable, Codable {
  var id = UUID()
  var created = Date()
  var title: String
  var project = ""
  var audio = "Micro.m4a"
  var transcript = ""
  var summary = ""
  var processing: Bool?
  var issue: String?
  var meeting: Bool?
  /// Reconnue d'après les paroles, ou choisie par l'utilisateur.
  var nature: Nature?
  var natureChosen: Bool?
  /// Rendez-vous à la même heure, sans preuve que l'échange lui correspond.
  var maybe: String?
  var people: [UUID]?
  var speakers: [String: UUID]?
  var markers = [Int]()
  var analysis: Analysis?
  var place: String?
  /// Déjà transmise à The Brain : une correction la transmet à nouveau.
  var deposited: Bool?
  /// Plusieurs personnes parlent. Tant que rien n'est analysé, la source audio sert d'indice.
  var exchange: Bool { nature.map { $0 != .notes } ?? (meeting == true) }
  var folder: URL { root.appending(path: id.uuidString) }
  var tracks: [URL] {
    [audio, "Mac.m4a"].map { folder.appending(path: $0) }.filter {
      guard FileManager.default.fileExists(atPath: $0.path),
        let file = try? AVAudioFile(forReading: $0)
      else { return false }
      return file.length > 0
    }
  }
  func save() throws {
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try JSONEncoder().encode(self).write(to: folder.appending(path: "Note.json"), options: .atomic)
  }
}

@MainActor final class Desk: NSObject, ObservableObject, AVAudioRecorderDelegate {
  static let shared = Desk()
  @Published var takes = [Take]()
  @Published var selected: UUID?
  @Published var recording: UUID?
  @Published var pending = false
  @Published var jobs = Set<UUID>()
  @Published var playing: UUID?
  @Published var notice = ""
  private var players = [AVAudioPlayer]()
  private var selectedInput: SelectedInput?
  private var mic: AVAudioRecorder?
  private var system: SystemTrack?
  private var item: NSStatusItem?
  private let popover = NSPopover()
  @Published var capturePaused = false
  func setIcon(_ visible: Bool) { item?.isVisible = visible }
  var level: Double {
    if let selectedInput { return capturePaused ? 0 : selectedInput.level }
    guard let mic, !capturePaused else { return 0 }
    mic.updateMeters()
    return max(0, min(1, (Double(mic.averagePower(forChannel: 0)) + 60) / 60))
  }
  func pauseCapture() {
    guard !pending else { return }
    if let input = selectedInput {
      if capturePaused {
        input.resume()
        system?.resume(input.seconds)
      } else {
        input.pause()
        system?.pause()
      }
      capturePaused.toggle()
      refresh()
      return
    }
    guard let mic else { return }
    if capturePaused {
      guard mic.record() else {
        report("Impossible de reprendre")
        return
      }
      system?.resume(mic.currentTime)
    } else {
      mic.pause()
      system?.pause()
    }
    capturePaused.toggle()
    refresh()
  }
  private let pressure = DispatchSource.makeMemoryPressureSource(
    eventMask: [.warning, .critical, .normal], queue: .main)
  private var lowMemory = false
  @Published var waiting = Set<UUID>()
  @Published var forced = Set<UUID>()
  private func available(_ id: UUID) async {
    while !forced.contains(id)
      && UserDefaults.standard.object(forKey: "deferWork") as? Bool != false
      && (lowMemory || recording != nil || ProcessInfo.processInfo.thermalState.rawValue >= 2)
    {
      waiting.insert(id)
      try? await Task.sleep(for: .seconds(3))
    }
    waiting.remove(id)
  }
  private var window: NSWindow?
  var work: Task<Void, Never>?
  var elapsed: Int { Int(selectedInput?.seconds ?? mic?.currentTime ?? 0) }

  override init() {
    super.init()
    do {
      try FileManager.default.createDirectory(
        at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      for dir in try FileManager.default.contentsOfDirectory(
        at: root, includingPropertiesForKeys: nil)
      where UUID(uuidString: dir.lastPathComponent) != nil {
        do {
          let take = try JSONDecoder().decode(
            Take.self, from: Data(contentsOf: dir.appending(path: "Note.json")))
          if take.folder.lastPathComponent == dir.lastPathComponent { takes.append(take) }
        } catch { notice = "Prise à récupérer dans " + dir.path }
      }
      takes.sort { $0.created > $1.created }
      selected = takes.first?.id
    } catch { notice = error.localizedDescription }
  }

  func install() {
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item?.autosaveName = "MemoCapture"
    item?.isVisible = UserDefaults.standard.object(forKey: "showIcon") as? Bool ?? true
    pressure.setEventHandler { [weak self] in
      guard let self else { return }
      self.lowMemory = !self.pressure.data.contains(.normal)
    }
    pressure.resume()
    item?.button?.target = self
    item?.button?.action = #selector(click)
    item?.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    refresh()
    Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
      Task { @MainActor in
        if self.recording != nil { self.refresh() }
        if self.playing != nil && !self.players.contains(where: { $0.isPlaying }) { self.silence() }
        Agenda.shared.tick()
        Calls.shared.tick()
      }
    }
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(sleep), name: NSWorkspace.willSleepNotification, object: nil)
    ControlCenter.shared.reloadControls(ofKind: "fr.aristide.Memo.record")
    WidgetCenter.shared.reloadTimelines(ofKind: "fr.aristide.Memo.quick")
    // Lancée par un agent, l'app ne vole pas le premier plan.
    if !CommandLine.arguments.contains("--discret") { show() }
    for take in takes where take.processing == true {
      process(take.id)
    }
  }

  @objc func sleep() { if recording != nil { toggle() } }
  @objc func click() {
    if NSEvent.modifierFlags.contains(.option) {
      toggle()
      return
    }
    if NSApp.currentEvent?.type == .rightMouseUp {
      show()
      return
    }
    guard let button = item?.button else { return }
    if popover.isShown {
      popover.performClose(nil)
      return
    }
    popover.behavior = .transient
    popover.contentViewController = NSHostingController(
      rootView: Quick(desk: self) { [weak self] in self?.popover.performClose(nil) })
    popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
  }

  func refresh() {
    guard let button = item?.button else { return }
    let active = recording != nil
    button.image = NSImage(
      systemSymbolName: pending ? "hourglass" : active ? "stop.circle.fill" : "waveform.circle",
      accessibilityDescription: "Ari")
    button.contentTintColor = active ? .systemRed : nil
    button.imagePosition = active ? .imageLeading : .imageOnly
    item?.length = active ? NSStatusItem.variableLength : NSStatusItem.squareLength
    button.title = active ? String(format: " %02d:%02d", elapsed / 60, elapsed % 60) : ""
    button.setAccessibilityLabel(active ? "Ari, capture en cours" : "Ari, actions rapides")
    button.toolTip = "Ari · Actions rapides · ⌥ clic pour enregistrer ou arrêter"
  }

  func show() {
    if window == nil {
      let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1280, height: 830),
        styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
        backing: .buffered, defer: false)
      w.titlebarAppearsTransparent = true
      w.titleVisibility = .hidden
      w.title = "Ari"
      w.setFrameAutosaveName("ArisMain")
      w.isMovableByWindowBackground = true
      w.minSize = NSSize(width: 940, height: 640)
      w.isReleasedWhenClosed = false
      w.contentView = NSHostingView(
        rootView: Library(desk: self).environment(\.locale, Locale(identifier: "fr_FR")))
      if !w.setFrameUsingName("ArisMain") { w.center() }
      window = w
    }
    NSApp.activate(ignoringOtherApps: true)
    window?.deminiaturize(nil)
    window?.makeKeyAndOrderFront(nil)
  }

  func report(_ message: String) {
    notice = message
    show()
  }

  func checkControl() async {
    do {
      let controls = try await ControlCenter.shared.currentControls()
      notice =
        controls.contains { $0.kind == "fr.aristide.Memo.record" }
        ? "Ari est ajouté au Centre de contrôle."
        : "Commande native non ajoutée. Les commandes créées via Raccourcis ne sont pas détectées ici."
    } catch { notice = "Centre de contrôle · " + error.localizedDescription }
  }

  func toggle() {
    Task { await toggleAndWait() }
  }
  /// Titre et participants d'une réunion préparée, pour sa prochaine prise.
  var planned: (title: String, people: [UUID])?
  func record(_ title: String, people: [UUID]) {
    guard recording == nil, !pending else { return }
    planned = (title, people)
    toggle()
  }

  private var abandoned = false
  /// Arrête la prise en cours et la met à la corbeille sans la transcrire.
  func abandon() {
    guard recording != nil, !pending else { return }
    abandoned = true
    toggle()
  }

  func toggleAndWait() async {
    guard !pending else { return }
    pending = true
    refresh()
    do {
      defer {
        pending = false
        refresh()
      }
      if let id = recording {
        mic?.stop()
        await selectedInput?.stop()
        selectedInput = nil
        await system?.stop()
        system = nil
        mic = nil
        recording = nil
        capturePaused = false
        if abandoned {
          abandoned = false
          if let take = takes.first(where: { $0.id == id }) { discard(take) }
        } else {
          process(id)
        }
        return
      }
      silence()
      let plan = planned
      planned = nil
      Calls.shared.hide()
      let meeting = plan != nil || UserDefaults.standard.bool(forKey: "meeting")
      guard Dictation.shared.phase == .idle else {
        report("Termine la dictée avant de lancer un enregistrement.")
        return
      }
      guard await AVCaptureDevice.requestAccess(for: .audio) else {
        report(
          "Autorise le microphone pour Ari dans Réglages Système → Confidentialité et sécurité.")
        return
      }
      var take = Take(title: plan?.title ?? (meeting ? "Réunion" : "Note vocale"))
      take.people = plan?.people
      do {
        try take.save()
        take.meeting = meeting
        if meeting {
          let track = SystemTrack(take.folder.appending(path: "Mac.m4a"))
          system = track
          let id = take.id
          track.interruption = { message in
            Task { @MainActor in
              if self.recording == id {
                self.toggle()
                self.report("Son du Mac interrompu · " + message)
              }
            }
          }
          try await track.start()
        }
        let uid = UserDefaults.standard.string(forKey: "inputUID") ?? ""
        if !uid.isEmpty {
          let source = SelectedInput()
          source.interrupted = { [weak self, weak source] message in
            Task { @MainActor in
              guard let self, let source, self.selectedInput === source else { return }
              if !self.pending { self.toggle() }
              self.report(message)
            }
          }
          try await source.start(uid: uid, url: take.folder.appending(path: take.audio))
          selectedInput = source
        } else {
          let input = try AVAudioRecorder(
            url: take.folder.appending(path: take.audio),
            settings: [
              AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
              AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96000,
            ])
          input.delegate = self
          input.isMeteringEnabled = true
          guard input.record() else { throw Problem("Microphone indisponible.") }
          mic = input
        }
        system?.beginTimeline()
        take.created = Date()
        take.processing = true
        takes.insert(take, at: 0)
        recording = take.id
        selected = take.id
        save(take)
        Whereabouts.shared.note(take.id)
      } catch {
        await system?.stop()
        system = nil
        // The folder was created for this failed attempt and has never been published.
        try? FileManager.default.removeItem(at: take.folder)
        report("Prise impossible. " + error.localizedDescription)
      }
    }
  }

  nonisolated func audioRecorderDidFinishRecording(
    _ recorder: AVAudioRecorder, successfully flag: Bool
  ) {
    Task { @MainActor in
      if recorder === mic && !pending {
        toggle()
        report("Le microphone s’est arrêté. Vérifie la prise.")
      }
    }
  }

  nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
    Task { @MainActor in
      guard recorder === mic else { return }
      toggle()
      report("Enregistrement interrompu · " + (error?.localizedDescription ?? "Erreur audio"))
    }
  }

  func mark() {
    guard let i = takes.firstIndex(where: { $0.id == recording }) else { return }
    takes[i].markers.append(elapsed)
    save(takes[i])
  }

  func save(_ take: Take) {
    do { try take.save() } catch { report(error.localizedDescription) }
  }

  func update(_ id: UUID, _ change: (inout Take) -> Void) {
    guard let i = takes.firstIndex(where: { $0.id == id }) else { return }
    change(&takes[i])
    save(takes[i])
  }

  /// Analyse les prises transcrites par une version antérieure.
  func catchUp() {
    for take in takes where take.analysis == nil && !take.transcript.isEmpty && take.id != recording {
      guard jobs.insert(take.id).inserted else { continue }
      let previous = work
      work = Task(priority: .utility) {
        await previous?.value
        await available(take.id)
        await analyze(take.id)
        jobs.remove(take.id)
      }
    }
  }

  func process(_ id: UUID) {
    guard let take = takes.first(where: { $0.id == id }), id != recording,
      jobs.insert(id).inserted
    else { return }
    update(id) {
      $0.processing = true
      $0.issue = nil
    }
    let previous = work
    let language = UserDefaults.standard.string(forKey: "language") ?? "fr-FR"
    work = Task(priority: .utility) {
      await previous?.value
      defer {
        update(id) { $0.processing = false }
        jobs.remove(id)
        forced.remove(id)
        waiting.remove(id)
      }
      var lines = [Passage]()
      var issues = [String]()
      let tracks = take.tracks
      let names = Array(Lexicon.shared.vocabulary.prefix(100))
      for url in tracks {
        await available(id)
        guard takes.contains(where: { $0.id == id }) else { return }
        do {
          let label =
            tracks.count > 1 ? (url.lastPathComponent == "Mac.m4a" ? "Mac : " : "Micro : ") : ""
          let batch = try await Local.transcribe(
            url, label: label, language: language, names: names)
          if !batch.isEmpty {
            try JSONEncoder().encode(batch).write(
              to: url.appendingPathExtension("passages.json"), options: .atomic)
            // Le fichier passages.json garde la sortie brute.
            lines += batch.map {
              Passage(seconds: $0.seconds, text: Lexicon.shared.correct($0.text))
            }
            // Save each successful track before moving on to the next one.
            update(id) {
              $0.transcript = Local.merge(lines)
              $0.summary = ""
            }
          }
        } catch { issues.append(url.lastPathComponent + " · " + error.localizedDescription) }
      }
      // Mise à la corbeille pendant le traitement.
      guard takes.contains(where: { $0.id == id }) else { return }
      if tracks.isEmpty { issues.append("Aucune piste audio lisible.") }
      if lines.isEmpty && issues.isEmpty {
        issues.append("Aucune parole reconnue. Vérifie la langue de la prise.")
      }
      if !issues.isEmpty { update(id) { $0.issue = issues.joined(separator: "\n") } }
      guard !lines.isEmpty else {
        Toast.shared.show("La transcription n’a pas abouti", "Voir") { Journal.shared.go(.note, id) }
        return
      }
      if !lines.contains(where: { $0.text.hasPrefix("Mac : ") }) {
        // Appel au haut-parleur : la piste du Mac est muette et le micro porte toutes les voix.
        let bare = lines.map { p in
          p.text.hasPrefix("Micro : ") ? Passage(seconds: p.seconds, text: String(p.text.dropFirst(8))) : p
        }
        update(id) { $0.transcript = Local.merge(bare) }
      }
      await available(id)
      await analyze(id, summarize: true)
      if Memory.installed, UserDefaults.standard.object(forKey: "brainAuto") as? Bool ?? true,
        let done = takes.first(where: { $0.id == id })
      {
        send(done, quiet: true)
      }
      if let done = takes.first(where: { $0.id == id }), done.analysis?.pending.isEmpty ?? true {
        Toast.shared.show("« \(done.title) » est prête", "Ouvrir") { Journal.shared.go(.note, id) }
      }
    }
  }

  @Published var paused: UUID?
  var playhead: Double { players.map(\.currentTime).max() ?? 0 }
  func silence() {
    for player in players { player.stop() }
    players = []
    playing = nil
    paused = nil
  }

  func play(_ take: Take, from position: Double? = nil) {
    guard recording == nil else { return }
    if playing == take.id && position == nil {
      for player in players { player.pause() }
      paused = take.id
      playing = nil
      return
    }
    do {
      let offset = position ?? (paused == take.id ? playhead : 0)
      silence()
      players = try take.tracks.map { try AVAudioPlayer(contentsOf: $0) }.filter {
        $0.duration > offset
      }
      guard let first = players.first else { throw Problem("Aucune piste lisible à cet instant.") }
      for player in players {
        player.currentTime = offset
        player.prepareToPlay()
      }
      let start = first.deviceCurrentTime + 0.06
      for player in players where !player.play(atTime: start) {
        throw Problem("Lecture impossible.")
      }
      playing = take.id
    } catch {
      silence()
      report(error.localizedDescription)
    }
  }

  func importAudio(_ url: URL) {
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    do {
      _ = try AVAudioFile(forReading: url)
      var take = Take(title: url.deletingPathExtension().lastPathComponent)
      if url.deletingPathExtension().lastPathComponent.count == 36 { take.title = "Note iPhone" }
      take.audio = "Import." + url.pathExtension
      take.created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
      try take.save()
      try FileManager.default.copyItem(at: url, to: take.folder.appending(path: take.audio))
      takes.insert(take, at: 0)
      selected = take.id
      Journal.shared.go(.note, take.id)
      show()
      process(take.id)
    } catch { report(error.localizedDescription) }
  }

  /// Texte lisible par The Brain : les vraies personnes à la place de « Micro » et « Mac ».
  func export(_ take: Take) -> String {
    let people = Journal.shared.items(.person)
    let me = Journal.shared.me
    let present = people.filter { take.people?.contains($0.id) == true }
    let others = present.filter { $0.id != me?.id }
    func name(_ e: Entry) -> String { e.id == me?.id ? Journal.shared.myName ?? e.title : e.title }
    let day = DateFormatter()
    day.locale = Locale(identifier: "en_US_POSIX")
    day.dateFormat = "yyyy-MM-dd"
    var fields = [
      "Titre: " + take.title, "Date: " + day.string(from: take.created),
      "Type: " + (take.exchange ? "Réunion" : "Note vocale"),
    ]
    if !take.project.isEmpty { fields.append("Projet: " + take.project) }
    if !present.isEmpty {
      fields.append("Participants: " + present.map(name).joined(separator: ", "))
    }
    let rows = take.transcript.components(separatedBy: "\n").map { row -> String in
      guard row.hasPrefix("["), let end = row.firstIndex(of: "]") else { return row }
      let stamp = String(row[row.index(after: row.startIndex)..<end])
      var text = String(row[row.index(after: end)...]).trimmingCharacters(in: .whitespaces)
      var speaker = take.speakers?[stamp].flatMap { id in people.first { $0.id == id } }.map(name)
      if text.hasPrefix("Micro : ") {
        text.removeFirst("Micro : ".count)
        speaker = speaker ?? me.map(name)
      } else if text.hasPrefix("Mac : ") {
        text.removeFirst("Mac : ".count)
        speaker = speaker ?? (others.count == 1 ? name(others[0]) : nil)
      } else if !take.exchange {
        speaker = speaker ?? me.map(name)
      }
      return "[" + stamp + "] " + (speaker.map { $0 + " : " } ?? "") + text
    }
    return fields.joined(separator: "\n") + "\n\n" + rows.joined(separator: "\n")
  }

  func send(_ take: Take, quiet: Bool = false) {
    let folder = home.appending(path: "Transcriptions à traiter")
    let day = DateFormatter()
    day.locale = Locale(identifier: "en_US_POSIX")
    day.dateFormat = "yyyy-MM-dd"
    do {
      try FileManager.default.createDirectory(
        at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      let file = folder.appending(
        path: day.string(from: take.created) + "-memo-" + take.id.uuidString + ".txt")
      try export(take).write(to: file, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
      if take.deposited != true { update(take.id) { $0.deposited = true } }
      if !quiet { notice = "Transcription déposée. The Brain l’analysera cette nuit." }
    } catch { report(error.localizedDescription) }
  }
}

@main struct MemoApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
  var body: some Scene {
    Settings { EmptyView() }.commands {
      CommandGroup(replacing: .newItem) {
        Button("Nouvelle tâche") {
          Desk.shared.show()
          Journal.shared.newTask()
        }.keyboardShortcut("n")
        Button("Ajout rapide") { CapturePanel.shared.open() }.keyboardShortcut("n", modifiers: [.command, .shift])
        Button("Réglages Ari") {
          Desk.shared.show()
          Journal.shared.go(.settings)
        }.keyboardShortcut(",")
        Button("Afficher Ari") { Desk.shared.show() }.keyboardShortcut("0")
        Button("Démarrer ou arrêter la prise") { Desk.shared.toggle() }.keyboardShortcut("r")
      }
    }
  }
}

@MainActor class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    UNUserNotificationCenter.current().delegate = self
    Desk.shared.install()
    Shortcut.shared.apply()
  }
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
  ) async {
    let id = response.notification.request.identifier
    await MainActor.run {
      Desk.shared.show()
      if let moment = DayPoint(rawValue: id.replacingOccurrences(of: "brief.", with: "")) {
        Journal.shared.sheet = .brief(moment)
      }
    }
  }
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions { [.banner, .sound] }
  func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
    let menu = NSMenu()
    let title =
      Desk.shared.recording == nil ? "Démarrer un enregistrement" : "Arrêter l’enregistrement"
    menu.addItem(withTitle: title, action: #selector(capture), keyEquivalent: "").target = self
    menu.addItem(
      withTitle: "Afficher la bibliothèque", action: #selector(library), keyEquivalent: ""
    ).target = self
    return menu
  }
  @objc func capture() { Desk.shared.toggle() }
  @objc func library() { Desk.shared.show() }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    Desk.shared.show()
    return true
  }
  func application(_ application: NSApplication, open urls: [URL]) {
    for url in urls { Desk.shared.importAudio(url) }
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if Desk.shared.pending || Desk.shared.recording != nil || Dictation.shared.phase != .idle {
      Desk.shared.report("Arrête la prise avant de quitter.")
      return .terminateCancel
    }
    return .terminateNow
  }
}
