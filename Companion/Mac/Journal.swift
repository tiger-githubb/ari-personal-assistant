import EventKit
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
  case today = "Aujourd’hui"
  case tasks = "Mes tâches"
  case calendar = "Agenda"
  case dot = "Dot"
  case ideas = "Idées"
  case audio = "Enregistrements"
  case people = "Personnes"
  case settings = "Réglages"
  case note = "Conversation"
  case search = "Recherche"
  case space = "Espace"
  var id: String { rawValue }
  var icon: String {
    switch self {
    case .today: "sun.max"
    case .tasks: "checkmark.circle"
    case .calendar: "calendar"
    case .dot: "sparkles"
    case .ideas: "lightbulb"
    case .audio, .note: "waveform"
    case .people: "person.2"
    case .settings: "slider.horizontal.3"
    case .space: "folder"
    case .search: "magnifyingglass"
    }
  }
}
@MainActor var spaces: [String] { Projects.shared.list.map(\.name) }
/// Ce qu'une prise a appris sur une personne.
struct Mention: Codable, Hashable {
  var date: Date
  var text: String
  var take: UUID?
}
enum Highlight: String, Codable, CaseIterable {
  case idea = "Idée"
  case decision = "Décision"
  case action = "Engagement"
  case question = "Question"
  case fact = "Point clé"
  var icon: String {
    switch self {
    case .idea: "lightbulb"
    case .decision: "checkmark.seal"
    case .action: "checklist"
    case .question: "questionmark.bubble"
    case .fact: "bookmark"
    }
  }
  var color: Color {
    switch self {
    case .idea: brand
    case .decision: .green
    case .action: .blue
    case .question: .purple
    case .fact: .teal
    }
  }
  private static let patterns: [(Highlight, String)] = [
    (
      .decision,
      "on a décidé|nous avons décidé|on valide|c.est validé|on part sur|we decided|we agreed"
    ),
    (.idea, "idée de|bonne idée|une idée|on pourrait|great idea|video idea"),
    (.action, "je vais|je dois|je m.engage|il faut que je|on doit|i will|i need to"),
    (.question, "[?]|comment faire|est-ce que|à vérifier|how do we"),
    (.fact, "important|à retenir|à noter|ne pas oublier|il faut savoir|remember|key point"),
  ]
  static func detect(_ line: String) -> Highlight? {
    patterns.first {
      line.range(of: $0.1, options: [.regularExpression, .caseInsensitive]) != nil
    }?.0
  }
}
struct Entry: Identifiable, Codable, Equatable {
  enum Kind: String, Codable {
    case idea = "Idée"
    case person = "Personne"
    case mission = "Mission Dot"
  }
  var id = UUID()
  var kind: Kind
  var title = ""
  var body = ""
  var space = ""
  var source: UUID?
  var start: Int?
  var status = "À transmettre"
  var date = Date()
  var result = ""
  var excerpt = ""
  var schedule: Date?
  var links: [UUID]?
  var highlight: Highlight?
  /// Vidéo, article, post… pour une idée.
  var format: String?
  var mentions: [Mention]?
  /// Ce que Dot a noté au fil de sa mission.
  var log: [Step]?
  var me: Bool?
  var category: Highlight { highlight ?? .idea }
  var label: String {
    if kind == .idea, let format, !format.isEmpty, format != "Autre" { return "Idée · " + format }
    return kind == .idea ? category.rawValue : kind.rawValue
  }
  static let states = ["À transmettre", "En cours", "En attente", "Programmé", "À lire", "Terminé"]
}
enum Sheet: Identifiable {
  case task(Reminder)
  case entry(Entry)
  case share(Entry)
  case project(Project)
  case projects
  case brief(DayPoint)
  case meeting(Meeting)
  var id: String {
    switch self {
    case .task(let r): r.id.uuidString
    case .entry(let e), .share(let e): e.id.uuidString
    case .project(let p): p.id.uuidString
    case .projects: "projets"
    case .brief(let m): m.id
    case .meeting(let m): m.id
    }
  }
}
@MainActor final class Journal: ObservableObject {
  static let shared = Journal()
  @Published var entries = [Entry]()
  @Published var page = Page.today
  @Published var sheet: Sheet?
  @Published var selected: UUID?
  @Published var task: UUID?
  @Published var taskSelectionRevision = 0
  @Published var day = Date()
  @Published var space = ""
  @Published var history = [Page]()
  @Published var forward = [Page]()
  @Published var query = ""
  // Nom d’origine du fichier, gardé pour lire les données existantes.
  private let file = root.appending(path: "Aris.json")
  private var writable = true
  init() {
    guard FileManager.default.fileExists(atPath: file.path) else { return }
    do { entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: file)) } catch {
      writable = false
      Desk.shared.notice = "Aris.json illisible. Écriture suspendue."
    }
  }
  func go(_ p: Page, _ id: UUID? = nil) {
    if page != p {
      history.append(page)
      forward = []
      page = p
    }
    if p == .note, let id {
      Desk.shared.selected = id
    } else if p == .tasks {
      task = id
      taskSelectionRevision &+= 1
    } else {
      selected = id
    }
    if p == .calendar { day = Date() }
  }
  func back() {
    if let previous = history.popLast() {
      forward.append(page)
      page = previous
    }
  }
  func next() {
    if let next = forward.popLast() {
      history.append(page)
      page = next
    }
  }
  /// Modifie une fiche sur place, sans changer l'ordre ni la sélection.
  func replace(_ e: Entry, at place: Int? = nil) {
    guard writable else { return }
    var copy = entries
    if let i = copy.firstIndex(where: { $0.id == e.id }) {
      copy[i] = e
    } else {
      copy.insert(e, at: min(place ?? copy.count, copy.count))
    }
    do {
      try JSONEncoder().encode(copy).write(to: file, options: .atomic)
      entries = copy
    } catch { Desk.shared.report(error.localizedDescription) }
  }
  @discardableResult func store(_ e: Entry, delete: Bool = false) -> Bool {
    guard writable else {
      Desk.shared.notice = "Fichier de données inaccessible"
      return false
    }
    var copy = entries.filter { $0.id != e.id }
    if !delete { copy.insert(e, at: 0) }
    do {
      try JSONEncoder().encode(copy).write(to: file, options: .atomic)
      entries = copy
      selected = e.id
      return true
    } catch {
      Desk.shared.report(error.localizedDescription)
      return false
    }
  }
  func newTask(
    _ title: String = "", source: UUID? = nil, category: String = "", notes: String = "",
    at: Date? = nil
  ) {
    var r = Reminder(name: title, due: Moment.endOfDay(at ?? Date()), source: source)
    r.allDay = true
    r.space = category.isEmpty ? nil : category
    r.notes = notes
    r.lead = -1
    sheet = .task(r)
  }
  func from(_ e: Entry) {
    newTask(
      e.title, source: e.source, category: e.space,
      notes: [e.body, e.excerpt].filter { !$0.isEmpty }.joined(separator: "\n\n"))
  }
  func items(_ k: Entry.Kind) -> [Entry] { entries.filter { $0.kind == k } }
}
extension Reminder {
  var alarmTime: Date { due.addingTimeInterval(-60 * Double(max(0, lead ?? 0))) }
  var pending: Bool { !done && waiting != true }
}
extension EKEvent {
  var callURL: URL? {
    if let url, ["https", "http"].contains(url.scheme ?? "") { return url }
    let text = [location, notes].compactMap { $0 }.joined(separator: " ")
    return (try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue))?.matches(
      in: text, range: NSRange(text.startIndex..., in: text)
    ).compactMap(\.url).first { ["https", "http"].contains($0.scheme ?? "") }
  }
}
extension Take {
  func context(_ i: Int) -> String {
    let rows = transcript.components(separatedBy: "\n")
    guard rows.indices.contains(i) else { return "" }
    return rows[max(0, i - 1)...min(rows.count - 1, i + 1)].joined(separator: "\n")
  }
}

/// Un titre, une date, un projet. Le reste est replié.
struct TaskForm: View {
  @State var r: Reminder
  @State private var step = ""
  @State private var opened = ""
  @State private var more = false
  @ObservedObject private var projects = Projects.shared
  @FocusState private var focused: Bool
  @Environment(\.dismiss) var dismiss
  var exists: Bool { Agenda.shared.tasks.contains { $0.id == r.id } }
  /// La date et le projet écrits dans le titre d'une nouvelle tâche.
  var draft: Draft? { exists ? nil : Draft(r.name) }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      TextField("Que faut-il faire ? « appeler Camille demain 15h »", text: $r.name, axis: .vertical)
        .font(.title2.weight(.semibold)).textFieldStyle(.plain).focused($focused)
        .onSubmit(save)
      TextField("Notes", text: Binding($r.notes) ?? .constant(""), axis: .vertical)
        .textFieldStyle(.plain).lineLimit(1...5).foregroundStyle(.secondary)
      if let draft, draft.due != nil || !draft.project.isEmpty || draft.priority {
        DraftChips(d: draft)
      }
      HStack(spacing: 8) {
        DateChip(value: r.noDate == true ? nil : r.due, timed: r.allDay != true) { r.plan($0, $1) }
        Menu {
          Button("Aucun projet") { r.space = nil }
          ForEach(projects.list) { p in Button(p.name) { r.space = p.name } }
        } label: {
          Label(r.space ?? "Projet", systemImage: "folder")
        }
        if r.noDate != true && r.allDay != true {
          Menu {
            ForEach([-1, 0, 5, 15, 30, 60], id: \.self) { n in
              Button(n < 0 ? "Aucune" : n == 0 ? "À l’heure" : "\(n) min avant") { r.lead = n }
            }
          } label: {
            Label(
              (r.lead ?? 0) < 0 ? "Alarme" : r.lead == 0 ? "À l’heure" : "\(r.lead ?? 0) min avant",
              systemImage: "bell")
          }
        }
        Toggle(isOn: Binding($r.priority) ?? .constant(false)) {
          Label("Priorité", systemImage: "flag")
        }.toggleStyle(.button)
      }.fixedSize()
      if let steps = r.steps, !steps.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
            HStack {
              Button {
                var done = Set(r.checked ?? [])
                if !done.insert(i).inserted { done.remove(i) }
                r.checked = Array(done)
              } label: {
                Image(
                  systemName: r.checked?.contains(i) == true ? "checkmark.circle.fill" : "circle")
              }.buttonStyle(.plain).accessibilityLabel("Cocher " + s)
              Text(s)
              Spacer()
              Button("Retirer " + s, systemImage: "xmark") {
                r.steps?.remove(at: i)
                r.checked = r.checked?.filter { $0 != i }.map { $0 > i ? $0 - 1 : $0 }
              }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
          }
        }
      }
      HStack {
        TextField("Ajouter une étape", text: $step).textFieldStyle(.plain).onSubmit { add() }
        if !step.isEmpty { Button("Ajouter", action: add).controlSize(.small) }
      }.foregroundStyle(.secondary)
      if let take = Desk.shared.takes.first(where: { $0.id == r.source }) {
        Button(take.title, systemImage: "waveform") {
          dismiss()
          Journal.shared.go(.note, take.id)
        }.buttonStyle(.plain).foregroundStyle(brand).lineLimit(1).help("Ouvrir l’enregistrement")
      }
      DisclosureGroup("Plus d’options", isExpanded: $more) {
        VStack(alignment: .leading, spacing: 10) {
          Panel {
            Setting("Répéter", "repeat") {
              Picker("Répéter", selection: $r.repeatDays) {
                Text("Jamais").tag(0 as Int?)
                Text("Chaque jour").tag(1 as Int?)
                Text("Chaque semaine").tag(7 as Int?)
              }.fixedSize()
            }
            Divider().padding(.leading, 43)
            SwitchRow("En attente", "hourglass", Binding($r.waiting) ?? .constant(false))
          }
        }.padding(.top, 8)
      }.foregroundStyle(.secondary)
      HStack {
        if exists {
          Button("Supprimer", role: .destructive) {
            dismiss()
            Agenda.shared.discard(r)
          }
        }
        Spacer()
        Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
        Button(exists ? "Enregistrer" : "Ajouter", action: save).primaryAction()
          .keyboardShortcut(.defaultAction).disabled(
            r.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }.padding(24).frame(width: 560).onAppear {
      r.waiting = r.waiting ?? false
      r.notes = r.notes ?? ""
      r.priority = r.priority ?? false
      r.lead = r.lead ?? 0
      r.repeatDays = r.repeatDays ?? 0
      if r.space == "" { r.space = nil }
      more = r.waiting == true || (r.repeatDays ?? 0) > 0
      opened = r.name
      focused = true
    }
  }
  func save() {
    let exists = exists
    if !step.isEmpty { add() }
    r.snooze = nil
    if let draft, !draft.name.isEmpty {
      let typed = draft.reminder(space: r.space ?? "")
      r.name = typed.name
      r.space = typed.space
      if draft.due != nil {
        r.due = typed.due
        r.noDate = nil
        r.allDay = typed.allDay
        r.lead = typed.lead
      }
      if draft.priority { r.priority = true }
      if draft.repeatDays > 0 { r.repeatDays = draft.repeatDays }
    }
    r.name = r.name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !r.name.isEmpty, Agenda.shared.put(r) else { return }
    if exists, r.source != nil { Desk.shared.notice(from: opened, to: r.name) }
    dismiss()
  }
  func add() {
    step = step.trimmingCharacters(in: .whitespacesAndNewlines)
    if !step.isEmpty {
      r.steps = (r.steps ?? []) + [step]
      step = ""
    }
  }
}
struct EntryForm: View {
  @State var e: Entry
  @State var remove = false
  @Environment(\.dismiss) var dismiss
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      Label(
        e.kind == .idea ? e.category.rawValue : e.label,
        systemImage: e.kind == .idea ? e.category.icon : e.kind == .person ? "person" : "paperplane"
      ).font(.title2.bold())
      Divider()
      Panel {
        TextField(e.kind == .person ? "Nom complet" : "Titre", text: $e.title).font(
          .title3.weight(.semibold)
        ).padding(14)
        Divider().padding(.leading, 14)
        TextField(
          e.kind == .person ? "Relation et contexte…" : "Ajouter des notes…", text: $e.body,
          axis: .vertical
        ).lineLimit(3...5).padding(14)
      }.textFieldStyle(.plain)
      Panel {
        if e.kind == .idea {
          Setting("Type", "bookmark") {
            Picker("Type", selection: Binding(get: { e.category }, set: { e.highlight = $0 })) {
              ForEach(Highlight.allCases, id: \.self) { h in
                Label(h.rawValue, systemImage: h.icon).tag(h)
              }
            }.fixedSize()
          }
          Divider().padding(.leading, 43)
          if e.category == .idea {
            Setting("Format", "sparkles") {
              Picker("Format", selection: Binding($e.format) ?? .constant("Autre")) {
                ForEach(ideaFormats, id: \.self) { Text($0).tag($0) }
              }.fixedSize()
            }
            Divider().padding(.leading, 43)
          }
        }
        if e.kind == .person {
          SwitchRow("C’est moi", "person.crop.circle.badge.checkmark", Binding($e.me) ?? .constant(false))
          Divider().padding(.leading, 43)
        }
        Setting("Projet", "folder") {
          Picker("Projet", selection: $e.space) {
            Text("Aucun").tag("")
            ForEach(spaces, id: \.self) { Text($0).tag($0) }
            if !e.space.isEmpty && !spaces.contains(e.space) { Text(e.space).tag(e.space) }
          }
          .fixedSize()
        }
        if e.kind == .mission {
          Divider().padding(.leading, 43)
          Setting("Statut", "clock") {
            Picker("Statut", selection: $e.status) {
              ForEach(Entry.states, id: \.self) { Text($0).tag($0) }
            }
            .fixedSize()
          }
          if e.status == "Programmé" {
            Divider().padding(.leading, 43)
            Setting("Prévu le", "calendar") {
              DatePicker(
                "Prévu le",
                selection: Binding(get: { e.schedule ?? Date() }, set: { e.schedule = $0 }))
            }
          }
          Divider().padding(.leading, 43)
          TextField("Résultat ou lien", text: $e.result, axis: .vertical).lineLimit(1...3)
            .textFieldStyle(.plain).padding(14)
        }
      }
      if !e.excerpt.isEmpty {
        ScrollView {
          Text(e.excerpt).lineSpacing(4).textSelection(.enabled).card(brand.opacity(0.06))
        }.frame(maxHeight: 100)
      }
      Divider()
      HStack {
        if Journal.shared.entries.contains(where: { $0.id == e.id }) {
          Button("Supprimer", role: .destructive) { remove = true }
        }
        Spacer()
        Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Enregistrer") {
          if e.status != "Programmé" {
            e.schedule = nil
          } else if e.schedule == nil {
            e.schedule = Date()
          }
          e.title = e.title.trimmingCharacters(in: .whitespacesAndNewlines)
          if e.me == true {
            for var other in Journal.shared.items(.person) where other.me == true && other.id != e.id {
              other.me = false
              Journal.shared.store(other)
            }
          }
          let old = Journal.shared.entries.first { $0.id == e.id }?.title
          if Journal.shared.store(e) {
            if let old, old != e.title { Desk.shared.notice(from: old, to: e.title) }
            dismiss()
          }
        }.primaryAction().keyboardShortcut(.defaultAction).disabled(
          e.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }.padding(24).frame(width: 524).onAppear {
      e.format = e.format ?? "Autre"
      e.me = e.me ?? false
    }
      .alert("Supprimer cette fiche ?", isPresented: $remove) {
        Button("Annuler", role: .cancel) {}
        Button("Supprimer", role: .destructive) {
          if Journal.shared.store(e, delete: true) { dismiss() }
        }
      }
  }
}
struct MissionForm: View {
  let e: Entry
  @State var text = ""
  @State var include = false
  @State var track = true
  @Environment(\.dismiss) var dismiss
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text("Préparer pour Dot").font(.title2.bold())
      Panel {
        TextEditor(text: $text).scrollContentBackground(.hidden).padding(12).frame(height: 160)
      }
      if !e.excerpt.isEmpty {
        Panel { SwitchRow("Inclure cet extrait", "quote.opening", $include) }
        ScrollView { Text(e.excerpt) }.frame(maxHeight: 124)
      }
      Panel { SwitchRow("Suivre cette mission dans Ari", "paperplane", $track) }
      Text("Dot la trouvera dans Ari à son prochain passage. Colle-la dans Dot pour la lancer tout de suite.")
        .foregroundStyle(.secondary)
      HStack {
        Spacer()
        Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Copier la mission") {
          let payload = text + (include ? "\n\n" + e.excerpt : "")
          if track && e.kind != .mission
            || track && !Journal.shared.entries.contains(where: { $0.id == e.id })
          {
            guard
              Journal.shared.store(
                Entry(
                  kind: .mission, title: e.title, body: payload, space: e.space, source: e.source)
              )
            else { return }
          }
          NSPasteboard.general.clearContents()
          guard NSPasteboard.general.setString(payload, forType: .string) else {
            Desk.shared.notice = "Copie impossible"
            return
          }
          Desk.shared.notice = "Mission copiée. Colle-la dans Dot pour la lancer."
          dismiss()
        }.primaryAction().disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }.padding(24).frame(width: 540).onAppear { text = e.title + "\n\n" + e.body }
  }
}
