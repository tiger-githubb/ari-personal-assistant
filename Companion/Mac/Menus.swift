import EventKit
import SwiftUI

// Les mêmes actions au clic droit et derrière « … », sans ouvrir l'élément.

private struct RowMenu<Items: View>: ViewModifier {
  @ViewBuilder let items: () -> Items
  @State private var over = false
  func body(content: Content) -> some View {
    HStack(spacing: 0) {
      content
      Menu {
        items()
      } label: {
        Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold)).frame(
          width: 28, height: 30
        ).contentShape(Rectangle())
      }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .foregroundStyle(.secondary).opacity(over ? 1 : 0.35).help("Actions")
        .accessibilityLabel("Actions")
    }.contentShape(Rectangle()).onHover { over = $0 }.contextMenu { items() }
  }
}
extension View {
  func rowMenu<Items: View>(@ViewBuilder _ items: @escaping () -> Items) -> some View {
    modifier(RowMenu(items: items))
  }
}

@MainActor private func copy(_ text: String) {
  NSPasteboard.general.clearContents()
  NSPasteboard.general.setString(text, forType: .string)
}

/// Demande un nom sans quitter la liste.
@MainActor private func rename(_ old: String, _ save: (String) -> Void) {
  let alert = NSAlert()
  alert.messageText = "Renommer"
  let field = NSTextField(string: old)
  field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
  alert.accessoryView = field
  alert.addButton(withTitle: "Renommer")
  alert.addButton(withTitle: "Annuler")
  alert.window.initialFirstResponder = field
  guard alert.runModal() == .alertFirstButtonReturn else { return }
  let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
  if !name.isEmpty && name != old { save(name) }
}

struct ProjectMenu: View {
  let current: String
  let pick: (String) -> Void
  var body: some View {
    Menu("Projet", systemImage: "folder") {
      choice("Aucun projet", "")
      ForEach(spaces, id: \.self) { choice($0, $0) }
    }
  }
  private func choice(_ label: String, _ value: String) -> some View {
    Toggle(label, isOn: Binding(get: { current == value }, set: { _ in pick(value) }))
  }
}

// MARK: - Enregistrements

struct TakeMenu: View {
  @ObservedObject var desk: Desk
  let take: Take
  var body: some View {
    if desk.recording == take.id {
      Button("Arrêter", systemImage: "stop.fill") { desk.toggle() }.disabled(desk.pending)
      Button("Arrêter et supprimer", systemImage: "trash", role: .destructive) { desk.abandon() }
        .disabled(desk.pending)
    } else {
      let busy = desk.jobs.contains(take.id)
      let pending = take.analysis?.pending.count ?? 0
      Button(
        desk.playing == take.id ? "Pause" : "Écouter",
        systemImage: desk.playing == take.id ? "pause" : "play"
      ) { desk.play(take) }.disabled(desk.recording != nil)
      if pending > 0 {
        Button("Garder les propositions (\(pending))", systemImage: "checkmark") {
          desk.keepAll(take)
        }
        Button("Ignorer les propositions", systemImage: "xmark") { desk.dismissAll(take) }
      }
      Button("Créer une tâche", systemImage: "checkmark.circle") {
        Journal.shared.newTask(source: take.id, category: take.project)
      }
      Divider()
      Button("Renommer…", systemImage: "pencil") {
        rename(take.title) { name in desk.update(take.id) { $0.title = name } }
      }
      ProjectMenu(current: take.project) { desk.file(take.id, under: $0) }
      Divider()
      Button("Copier la synthèse", systemImage: "doc.on.doc") { copy(take.summary) }.disabled(
        take.summary.isEmpty)
      Button("Copier la transcription", systemImage: "text.quote") { copy(take.transcript) }
        .disabled(take.transcript.isEmpty)
      Button(
        take.transcript.isEmpty ? "Transcrire" : "Transcrire à nouveau", systemImage: "waveform"
      ) { desk.process(take.id) }.disabled(busy)
      if Memory.installed {
        Button("Déposer dans The Brain", systemImage: "brain") { desk.send(take) }.disabled(
          take.transcript.isEmpty || busy)
      }
      Button("Afficher dans le Finder", systemImage: "folder.badge.gearshape") {
        NSWorkspace.shared.open(take.folder)
      }
      Divider()
      Button("Mettre à la corbeille", systemImage: "trash", role: .destructive) {
        desk.discard(take)
      }
    }
  }
}
extension Desk {
  /// Possible à tout moment, même pendant une transcription. « Annuler » remet la prise en place.
  func discard(_ take: Take) {
    guard recording != take.id, let i = takes.firstIndex(where: { $0.id == take.id }) else { return }
    let kept = takes[i]
    if playing == take.id || paused == take.id { silence() }
    // Libère la file si elle attendait des ressources pour cette prise.
    if jobs.contains(take.id) { forced.insert(take.id) }
    var bin: NSURL?
    do { try FileManager.default.trashItem(at: kept.folder, resultingItemURL: &bin) } catch {
      report(error.localizedDescription)
      return
    }
    withAnimation(.snappy) { _ = takes.remove(at: i) }
    let journal = Journal.shared
    let open = selected == take.id && journal.page == .note
    if selected == take.id { selected = takes.first?.id }
    if open { journal.go(.audio) }
    Toast.shared.show("« \(kept.title) » mise à la corbeille") { [self] in
      guard let bin = bin as URL? else { return }
      do {
        try FileManager.default.moveItem(at: bin, to: kept.folder)
        var back = kept
        back.processing = nil
        withAnimation(.snappy) { takes.insert(back, at: min(i, takes.count)) }
        save(back)
        if back.transcript.isEmpty {
          Task {
            while jobs.contains(back.id) { try? await Task.sleep(for: .milliseconds(300)) }
            if takes.first(where: { $0.id == back.id })?.transcript.isEmpty == true {
              process(back.id)
            }
          }
        }
      } catch { report("La prise reste dans la corbeille. " + error.localizedDescription) }
    }
  }
}

// MARK: - Tâches

struct TaskMenu: View {
  let r: Reminder
  private var a: Agenda { .shared }
  private func change(_ edit: (inout Reminder) -> Void) {
    var t = r
    edit(&t)
    a.put(t)
  }
  private func day(_ n: Int) -> Date {
    Calendar.current.date(byAdding: .day, value: n, to: Date()) ?? Date()
  }
  /// Lundi prochain, même le lundi.
  private var monday: Date {
    Calendar.current.nextDate(
      after: Date(), matching: DateComponents(hour: 12, weekday: 2), matchingPolicy: .nextTime)
      .map { Calendar.current.isDateInToday($0) ? day(7) : $0 } ?? day(7)
  }
  var body: some View {
    Button(r.done ? "Rouvrir" : "Terminer", systemImage: r.done ? "arrow.uturn.left" : "checkmark") {
      a.finish(r)
    }
    Button("Modifier…", systemImage: "pencil") { Journal.shared.sheet = .task(r) }
    if !r.done {
      Divider()
      Button("Aujourd’hui", systemImage: "sun.max") { change { $0.move(to: Date()) } }
      Button("Demain", systemImage: "sunrise") { change { $0.move(to: day(1)) } }
      Button("Lundi prochain", systemImage: "calendar") { change { $0.move(to: monday) } }
      Button("Retirer la date", systemImage: "calendar.badge.minus") {
        change { $0.move(to: nil) }
      }.disabled(r.noDate == true)
      Divider()
      Button(
        r.priority == true ? "Retirer la priorité" : "Prioritaire", systemImage: "flag"
      ) { change { $0.priority = r.priority == true ? nil : true } }
      Button(
        r.waiting == true ? "Reprendre" : "Mettre en attente", systemImage: "hourglass"
      ) { change { $0.waiting = r.waiting == true ? nil : true } }
    }
    ProjectMenu(current: r.space ?? "") { name in change { $0.space = name.isEmpty ? nil : name } }
    Divider()
    if let source = r.source, Desk.shared.takes.contains(where: { $0.id == source }) {
      Button("Ouvrir l’enregistrement", systemImage: "waveform") {
        Journal.shared.go(.note, source)
      }
    }
    Button("Copier", systemImage: "doc.on.doc") {
      copy([r.name, r.notes ?? ""].filter { !$0.isEmpty }.joined(separator: "\n"))
    }
    Button("Préparer pour Dot", systemImage: "paperplane") {
      Journal.shared.sheet = .share(
        Entry(kind: .mission, title: r.name, body: r.notes ?? "", source: r.source))
    }
    Divider()
    Button("Supprimer", systemImage: "trash", role: .destructive) { a.discard(r) }
  }
}

// MARK: - Idées, personnes et missions

struct EntryMenu: View {
  let e: Entry
  private var j: Journal { .shared }
  private func change(_ edit: (inout Entry) -> Void) {
    var copy = e
    edit(&copy)
    j.replace(copy)
  }
  var body: some View {
    switch e.kind {
    case .person:
      Button("Enregistrer un échange", systemImage: "waveform") {
        Desk.shared.record("Échange avec " + e.title, people: [e.id])
      }.disabled(Desk.shared.recording != nil)
      Button("Créer une tâche", systemImage: "checkmark.circle") {
        j.newTask(e.title + " : ", category: e.space)
      }
    case .mission:
      Menu("Statut", systemImage: "circle.dashed") {
        ForEach(Entry.states, id: \.self) { state in
          Toggle(
            state,
            isOn: Binding(get: { e.status == state }, set: { _ in change { $0.status = state } }))
        }
      }
      Button("Préparer pour Dot", systemImage: "paperplane") { j.sheet = .share(e) }
    default:
      Button("Créer une tâche", systemImage: "checkmark.circle") { j.from(e) }
      if e.category == .idea {
        Menu("Format", systemImage: "sparkles") {
          ForEach(ideaFormats, id: \.self) { f in
            Toggle(
              f, isOn: Binding(get: { (e.format ?? "Autre") == f }, set: { _ in change { $0.format = f } })
            )
          }
        }
      }
      Button("Préparer pour Dot", systemImage: "paperplane") { j.sheet = .share(e) }
    }
    Divider()
    Button("Modifier…", systemImage: "pencil") { j.sheet = .entry(e) }
    ProjectMenu(current: e.space) { name in change { $0.space = name } }
    Button("Copier", systemImage: "doc.on.doc") {
      copy([e.title, e.body, e.excerpt, e.result].filter { !$0.isEmpty }.joined(separator: "\n\n"))
    }
    if let source = e.source, Desk.shared.takes.contains(where: { $0.id == source }) {
      Button("Ouvrir l’enregistrement", systemImage: "waveform") { j.go(.note, source) }
    }
    Divider()
    Button("Supprimer", systemImage: "trash", role: .destructive) { j.discard(e) }
  }
}
extension Journal {
  func discard(_ e: Entry) {
    guard let i = entries.firstIndex(where: { $0.id == e.id }) else { return }
    let kept = entries[i]
    if withAnimation(.snappy, { store(kept, delete: true) }) {
      Toast.shared.show("« \(kept.title) » supprimée") { [self] in replace(kept, at: i) }
    }
  }
}

// MARK: - Projets et agenda

struct SpaceMenu: View {
  let name: String
  private var j: Journal { .shared }
  var body: some View {
    Button("Nouvelle tâche", systemImage: "checkmark.circle") { j.newTask(category: name) }
    Button("Nouvelle idée", systemImage: "lightbulb") {
      j.sheet = .entry(Entry(kind: .idea, space: name))
    }
    Divider()
    if let p = Projects.shared.find(name) {
      Menu("Couleur", systemImage: "paintpalette") {
        ForEach(Project.palette, id: \.0) { color, _ in
          Toggle(
            color.capitalized,
            isOn: Binding(
              get: { p.color == color },
              set: { _ in
                var next = p
                next.color = color
                Projects.shared.put(next)
              }))
        }
      }
      Button("Modifier ou supprimer…", systemImage: "pencil") { j.sheet = .project(p) }
    }
  }
}

struct EventMenu: View {
  let e: EKEvent
  var body: some View {
    let meeting = Meeting(e)
    if let url = e.callURL {
      Button("Rejoindre", systemImage: "video") { NSWorkspace.shared.open(url) }
      Button("Copier le lien", systemImage: "link") { copy(url.absoluteString) }
      Divider()
    }
    Button("Préparer", systemImage: "person.text.rectangle") { Journal.shared.prepare(meeting) }
    Button("Enregistrer la réunion", systemImage: "waveform") {
      Desk.shared.record(
        meeting.title, people: MeetingFacts(meeting).guests.compactMap { $0.entry?.id })
    }.disabled(Desk.shared.recording != nil)
    Button("Créer une tâche", systemImage: "checkmark.circle") {
      Journal.shared.newTask(meeting.title + " : ", at: e.startDate)
    }
  }
}

struct AppleMenu: View {
  let r: EKReminder
  var body: some View {
    Button("Créer la tâche dans Aris", systemImage: "checkmark.circle") {
      Journal.shared.newTask(r.title ?? "", notes: r.notes ?? "", at: r.dueDateComponents?.date)
    }
    Button("Copier", systemImage: "doc.on.doc") { copy(r.title ?? "") }
  }
}
