import CoreLocation
import MapKit
import SwiftUI

// MARK: - Projets

struct Project: Identifiable, Codable, Equatable {
  var id = UUID()
  var name: String
  var color = "orange"
  /// Noms sous lesquels la transcription l'entend, séparés par des virgules.
  var aliases = ""
  var about = ""
  /// Mots qui font penser à ce projet, tirés de The Brain.
  var hints: String?
  static let palette: [(String, Color)] = [
    ("orange", brand), ("vert", .green), ("violet", .purple), ("bleu", .blue), ("rose", .pink),
    ("jaune", .yellow), ("turquoise", .teal), ("gris", .gray),
  ]
  var tint: Color { Self.palette.first { $0.0 == color }?.1 ?? brand }
}

@MainActor final class Projects: ObservableObject {
  static let shared = Projects()
  @Published private(set) var list = [Project]()
  private let file = root.appending(path: "Projects.json")
  private var writable = true
  init() {
    if FileManager.default.fileExists(atPath: file.path) {
      do { list = try JSONDecoder().decode([Project].self, from: Data(contentsOf: file)) } catch {
        writable = false
        Desk.shared.notice = "Projects.json illisible. Écriture suspendue."
      }
    } else {
      list = [Project(name: "Travail", color: "bleu"), Project(name: "Personnel")]
    }
  }
  var known: [KnownProject] {
    list.map { p in
      KnownProject(
        name: p.name,
        aliases: p.aliases.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
          .filter { !$0.isEmpty })
    }
  }
  private func write(_ copy: [Project]) -> Bool {
    guard writable else {
      Desk.shared.notice = "Fichier de projets inaccessible"
      return false
    }
    do {
      try JSONEncoder().encode(copy).write(to: file, options: .atomic)
      list = copy
      return true
    } catch {
      Desk.shared.notice = error.localizedDescription
      return false
    }
  }
  /// Un nouveau projet prend une couleur encore libre.
  func new(_ name: String = "") -> Project {
    let used = Dictionary(grouping: list, by: \.color).mapValues(\.count)
    return Project(
      name: name,
      color: Project.palette.map(\.0).min { used[$0, default: 0] < used[$1, default: 0] } ?? "orange")
  }
  func find(_ name: String) -> Project? { list.first { plain($0.name) == plain(name) } }
  @discardableResult func put(_ p: Project) -> Bool {
    var copy = list
    if let i = copy.firstIndex(where: { $0.id == p.id }) {
      let old = copy[i].name
      copy[i] = p
      guard write(copy) else { return false }
      if old != p.name { relabel(old, p.name) }
      return true
    }
    copy.append(p)
    return write(copy)
  }
  /// Le contenu rattaché reste en place, sans projet.
  func remove(_ p: Project) {
    if write(list.filter { $0.id != p.id }) { relabel(p.name, "") }
  }
  private func relabel(_ old: String, _ new: String) {
    for var t in Agenda.shared.tasks where t.space == old {
      t.space = new.isEmpty ? nil : new
      Agenda.shared.put(t)
    }
    for var e in Journal.shared.entries where e.space == old {
      e.space = new
      Journal.shared.store(e)
    }
    for t in Desk.shared.takes where t.project == old {
      Desk.shared.update(t.id) { $0.project = new }
    }
    if Journal.shared.space == old { Journal.shared.space = new }
  }
}

struct ProjectForm: View {
  @State var p: Project
  @State private var remove = false
  @Environment(\.dismiss) var dismiss
  var name: String { p.name.trimmingCharacters(in: .whitespacesAndNewlines) }
  var exists: Bool { Projects.shared.list.contains { $0.id == p.id } }
  var taken: Bool { Projects.shared.list.contains { $0.id != p.id && plain($0.name) == plain(name) } }
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text(exists ? "Modifier le projet" : "Nouveau projet").font(.title2.bold())
      Panel {
        TextField("Nom du projet", text: $p.name).font(.title3.weight(.semibold)).padding(14)
        Divider().padding(.leading, 14)
        TextField("Description", text: $p.about).padding(14)
        Divider().padding(.leading, 14)
        TextField("Entendu aussi comme… (noms séparés par des virgules)", text: $p.aliases).padding(14)
      }.textFieldStyle(.plain)
      HStack(spacing: 12) {
        ForEach(Project.palette, id: \.0) { name, color in
          Button {
            p.color = name
          } label: {
            Circle().fill(color).frame(width: 24, height: 24).overlay {
              if p.color == name { Image(systemName: "checkmark").font(.caption.bold()) }
            }
          }.buttonStyle(.plain).accessibilityLabel(name)
        }
      }
      if taken { Text("Ce projet existe déjà.").foregroundStyle(.red) }
      HStack {
        if exists { Button("Supprimer", role: .destructive) { remove = true } }
        if !exists && Memory.installed {
          Button("Importer depuis The Brain…") { Journal.shared.sheet = .projects }
        }
        Spacer()
        Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Enregistrer") {
          p.name = name
          if Projects.shared.put(p) { dismiss() }
        }.primaryAction().keyboardShortcut(.defaultAction).disabled(name.isEmpty || taken)
      }
    }.padding(24).frame(width: 480)
      .alert("Supprimer ce projet ?", isPresented: $remove) {
        Button("Annuler", role: .cancel) {}
        Button("Supprimer", role: .destructive) {
          Projects.shared.remove(p)
          if Journal.shared.page == .space { Journal.shared.go(.today) }
          dismiss()
        }
      } message: {
        Text("Ses tâches, idées et enregistrements sont conservés, sans projet.")
      }
  }
}

// MARK: - Deviner le projet

/// Rapproche une phrase des projets, par leur description, leurs mots et ce qui y est déjà rangé.
@MainActor enum Guess {
  private static let common = terms(
    "faire finaliser terminer envoyer appeler mettre ligne première premier version prendre moment pouvoir devoir aujourd'hui demain avant après cette votre notre avec dans pour application projet tâche chose travail corriger vérifier regarder préparer continuer lancer ajouter créer nouveau nouvelle semaine journée heures page site"
  )
  private static func stems(_ s: String) -> Set<String> {
    Set(terms(s).subtracting(common).map {
      String(($0.hasSuffix("s") || $0.hasSuffix("x") ? $0.dropLast() : $0[...]).prefix(6))
    })
  }
  static func rank(_ text: String) -> [(name: String, score: Double, words: Int)] {
    let said = stems(text)
    guard !said.isEmpty else { return [] }
    var known = [String: Set<String>]()
    for p in Projects.shared.list {
      known[p.name] = stems([p.name, p.aliases, p.about, p.hints ?? ""].joined(separator: " "))
    }
    for t in Agenda.shared.tasks { if let s = t.space { known[s]?.formUnion(stems(t.name)) } }
    for e in Journal.shared.entries where !e.space.isEmpty { known[e.space]?.formUnion(stems(e.title)) }
    // Un mot partagé par plusieurs projets compte moins.
    return known.compactMap { name, words in
      let common = said.intersection(words)
      let score = common.reduce(0.0) { sum, w in
        sum + 1 / Double(known.values.filter { $0.contains(w) }.count)
      }
      return common.isEmpty ? nil : (name, score, common.count)
    }.sorted { ($0.score, $1.name) > ($1.score, $0.name) }
  }
  /// Assez net pour classer sans demander : deux mots au moins, loin devant les autres.
  static func sure(_ text: String) -> String? {
    let found = rank(text)
    guard let best = found.first, best.words > 1, best.score >= 1.5,
      best.score >= 2 * (found.dropFirst().first?.score ?? 0)
    else { return nil }
    return best.name
  }
  /// Les plus probables, complétés par les derniers projets utilisés.
  static func options(_ text: String, count: Int = 3) -> [String] {
    let recent = Agenda.shared.tasks.reversed().compactMap(\.space)
    var seen = Set<String>()
    return Array(
      (rank(text).map(\.name) + recent + Projects.shared.list.map(\.name))
        .filter { Projects.shared.find($0) != nil && seen.insert($0).inserted }.prefix(count))
  }
}

/// « Quel projet ? », avec les réponses probables. Entrée sans répondre laisse la tâche sans projet.
struct ProjectQuestion: View {
  let text: String
  var keys = false
  let pick: (String) -> Void
  var body: some View {
    HStack(spacing: 7) {
      Text("Quel projet ?").font(.system(size: 12)).foregroundStyle(.secondary)
      ForEach(Array(Guess.options(text).enumerated()), id: \.element) { i, name in
        let button = Button {
          pick(name)
        } label: {
          Chip(text: name, icon: "folder", color: tone(name))
        }.buttonStyle(.plain).help(keys ? "⌘\(i + 1)" : "Classer dans \(name)")
        if keys {
          button.keyboardShortcut(KeyEquivalent(Character(String(i + 1))))
        } else {
          button
        }
      }
      ProjectChip(name: "", label: "Autre", pick: pick)
    }
  }
}

struct ProjectImport: View {
  @State private var found: [Memory.Known]?
  @State private var kept = Set<String>()
  @Environment(\.dismiss) var dismiss
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Importer tes projets").font(.title2.bold())
      Text("The Brain a vu ces projets dans tes échanges. Garde ceux qui comptent, corrige leur nom.")
        .foregroundStyle(.secondary)
      if let found {
        if found.isEmpty { Text("Rien de nouveau à importer.").padding(.vertical, 20) }
        ScrollView {
          VStack(alignment: .leading, spacing: 10) {
            ForEach(found) { p in
              HStack(spacing: 10) {
                Toggle(
                  "Importer " + p.nom,
                  isOn: Binding(
                    get: { kept.contains(p.id) },
                    set: { if $0 { kept.insert(p.id) } else { kept.remove(p.id) } })
                ).labelsHidden()
                TextField(
                  "Nom",
                  text: Binding(
                    get: { self.found?.first { $0.id == p.id }?.nom ?? "" },
                    set: { name in
                      if let i = self.found?.firstIndex(where: { $0.id == p.id }) {
                        self.found?[i].nom = name
                      }
                    })
                ).textFieldStyle(.plain).fontWeight(.medium)
                Text(p.activity).font(.caption).foregroundStyle(.secondary)
              }
            }
          }.padding(.trailing, 8)
        }.frame(maxHeight: 380)
      } else {
        ProgressView().frame(maxWidth: .infinity).padding(30)
      }
      HStack {
        Spacer()
        Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
        Button(kept.count > 1 ? "Importer \(kept.count) projets" : "Importer") {
          Projects.shared.adopt((found ?? []).filter { kept.contains($0.id) })
          dismiss()
        }.primaryAction().keyboardShortcut(.defaultAction).disabled(kept.isEmpty)
      }
    }.padding(24).frame(width: 520).task {
      let list = await Memory.projects().filter { Projects.shared.match($0.nom) == nil }
      kept = Set(list.filter(\.lively).map(\.id))
      found = list
    }
  }
}

extension Projects {
  /// Par nom ou par l'une de ses autres écritures. « pod cast » retrouve « Podcast ».
  func match(_ name: String) -> Project? {
    func key(_ s: String) -> String { plain(s).filter { $0.isLetter || $0.isNumber } }
    return list.first { p in
      ([p.name] + p.aliases.split(separator: ",").map(String.init)).contains { key($0) == key(name) }
    }
  }
  func adopt(_ found: [Memory.Known]) {
    for k in found where !k.nom.trimmingCharacters(in: .whitespaces).isEmpty && match(k.nom) == nil {
      var p = new(k.nom.trimmingCharacters(in: .whitespaces))
      p.aliases = k.entendu.joined(separator: ", ")
      p.hints = k.mots.joined(separator: " ")
      guard put(p) else { return }
    }
  }
}

// MARK: - Ajout rapide

struct Draft {
  var name = ""
  var due: Date?
  var timed = false
  var repeatDays = 0
  var project = ""
  var priority = false

  @MainActor init(_ text: String) {
    var line = text
    // « #Mon projet » : le nom connu le plus long l'emporte, sinon le mot crée un projet.
    if let hash = line.range(of: "#") {
      let tail = String(line[hash.upperBound...])
      let names = Projects.shared.list.map(\.name).sorted { $0.count > $1.count }
      if let name = names.first(where: { plain(tail).hasPrefix(plain($0)) }) {
        project = name
        line = String(line[..<hash.lowerBound]) + String(tail.dropFirst(name.count))
      } else if let word = tail.split(separator: " ", omittingEmptySubsequences: false).first,
        !word.isEmpty
      {
        project = String(word)
        line = String(line[..<hash.lowerBound]) + String(tail.dropFirst(word.count))
      }
    }
    if let flag = line.range(
      of: "(?<!\\S)(?:p1|!{1,3})(?!\\S)", options: [.regularExpression, .caseInsensitive])
    {
      priority = true
      line.removeSubrange(flag)
    }
    if let urgent = line.range(
      of: "(?:^|[\\s,]+)(?:(?:et\\s+)?c'est\\s+)?(?:très\\s+)?(?:urgent|prioritaire|en priorité)[\\s.]*$",
      options: [.regularExpression, .caseInsensitive])
    {
      priority = true
      line.removeSubrange(urgent)
    }
    let moment = Moment.parse(line)
    var rest = moment.rest
    if project.isEmpty { (project, rest) = Self.spoken(rest) }
    name = Dictation.tidy(rest)
    due = moment.date
    timed = moment.timed
    repeatDays = moment.repeatDays
  }
  /// Un projet nommé à voix haute : « pour le projet Studio », « côté Studio », « corriger Studio ».
  /// Ne crée jamais de projet et rend la phrase sans la mention qui ne sert qu'à classer.
  @MainActor static func spoken(_ text: String) -> (project: String, rest: String) {
    let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
    func cut(_ range: Range<String.Index>) -> String {
      text.replacingCharacters(in: range, with: " ").replacingOccurrences(
        of: "\\s+", with: " ", options: .regularExpression
      ).trimmingCharacters(in: CharacterSet(charactersIn: " ,;.:"))
    }
    let known = Projects.shared.known.flatMap { p in ([p.name] + p.aliases).map { ($0, p.name) } }
      .filter { !$0.0.isEmpty }.sorted { $0.0.count > $1.0.count }
    let link = "(?:^|[\\s,]+)(?:(?:et\\s+)?(?:pour|dans|sur|côté|du|de|avec|au|c'est pour)\\s+)?"
    for (word, name) in known {
      // Les accents varient d'une dictée à l'autre : « Luméo » vaut « Lumeo ».
      let letters = [
        "a": "[aàâä]", "c": "[cç]", "e": "[eéèêë]", "i": "[iîï]", "o": "[oôö]", "u": "[uùûü]",
      ]
      let exact =
        plain(word).map { letters[String($0)] ?? NSRegularExpression.escapedPattern(for: String($0)) }
        .joined() + "(?![\\p{L}\\d])"
      if let r = text.range(of: link + "(?:(?:le|mon|notre)\\s+)?projet\\s+" + exact, options: options) {
        return (name, cut(r))
      }
      // Sans le mot « projet », la mention doit clore la phrase, sans article.
      if let r = text.range(
        of: "[\\s,]+(?:pour|dans|sur|côté)\\s+" + exact + "[\\s.,]*$", options: options)
      {
        return (name, cut(r))
      }
    }
    // « projet » suivi d'un nom que la dictée a mal écrit.
    if let r = text.range(of: link + "(?:(?:le|mon|notre)\\s+)?projet\\s+[\\p{L}\\d-]+", options: options),
      let last = text[r].split(separator: " ").last.map(String.init)
    {
      let same = Set(known.filter { Ear.key($0.0) == Ear.key(last) }.map(\.1))
      if same.count == 1, let name = same.first { return (name, cut(r)) }
    }
    // Un nom propre au projet suffit à classer. Un mot courant comme « travail » ne suffit pas.
    for (word, name) in known where !Lexicon.shared.real(word) && Analyst.contains(text, word: word) {
      return (name, text)
    }
    // Un mot courant écrit avec sa majuscule en pleine phrase est bien le nom du projet.
    for (word, name) in known where word.first?.isUppercase == true {
      if text.range(of: "(?<=[\\p{L}\\d,] |['’])" + Ear.pattern(word), options: .regularExpression) != nil {
        return (name, text)
      }
    }
    return ("", text)
  }
  @MainActor func reminder(space: String = "", source: UUID? = nil) -> Reminder {
    var r = Reminder(name: name, due: due ?? .distantFuture, source: source)
    r.noDate = due == nil ? true : nil
    r.allDay = due != nil && !timed ? true : nil
    r.lead = timed ? 0 : -1
    r.repeatDays = repeatDays
    r.priority = priority
    let label = project.isEmpty ? space : project
    r.space = label.isEmpty ? nil : label
    if !project.isEmpty && Projects.shared.find(project) == nil {
      Projects.shared.put(Projects.shared.new(project))
    }
    return r
  }
}

extension Reminder {
  /// Libellé court : « Aujourd’hui », « Demain 15:00 », « ven. 2 janv. ».
  var dueLabel: String {
    if noDate == true { return "Sans date" }
    let c = Calendar.current
    let locale = Locale(identifier: "fr_FR")
    let day =
      c.isDateInToday(due)
      ? "Aujourd’hui"
      : c.isDateInTomorrow(due)
        ? "Demain"
        : c.isDateInYesterday(due)
          ? "Hier"
          : due.formatted(.dateTime.locale(locale).weekday(.abbreviated).day().month(.abbreviated))
    return allDay == true ? day : day + " " + shortTime(due)
  }
  mutating func move(to day: Date?) {
    snooze = nil
    guard let day else {
      noDate = true
      allDay = nil
      lead = -1
      due = .distantFuture
      return
    }
    let c = Calendar.current
    if noDate == true || allDay == true {
      due = Moment.endOfDay(day)
      allDay = true
    } else {
      let t = c.dateComponents([.hour, .minute], from: due)
      due = c.date(bySettingHour: t.hour ?? 9, minute: t.minute ?? 0, second: 0, of: day) ?? day
    }
    noDate = nil
  }
}

struct Chip: View {
  let text: String
  let icon: String
  var color = Color.secondary
  var body: some View {
    Label(text, systemImage: icon).font(.system(size: 12, weight: .medium)).foregroundStyle(color)
      .lineLimit(1).fixedSize()
      .padding(.horizontal, 9).padding(.vertical, 5).background(color.opacity(0.12), in: Capsule())
  }
}
struct DraftChips: View {
  let d: Draft
  var body: some View {
    HStack(spacing: 7) {
      if d.due != nil {
        Chip(
          text: d.reminderLabel, icon: d.timed ? "bell" : "calendar", color: brand)
      }
      if d.repeatDays > 0 {
        Chip(text: d.repeatDays == 1 ? "Chaque jour" : "Chaque semaine", icon: "repeat")
      }
      if !d.project.isEmpty {
        let known = Projects.shared.find(d.project)
        Chip(
          text: known == nil ? "Nouveau projet · " + d.project : d.project, icon: "folder",
          color: known?.tint ?? .secondary)
      }
      if d.priority { Chip(text: "Priorité", icon: "flag.fill", color: .red) }
    }
  }
}
extension Draft {
  var reminderLabel: String {
    guard let due else { return "" }
    var r = Reminder(name: "", due: due)
    r.allDay = !timed
    return r.dueLabel
  }
}

struct QuickAdd: View {
  var space = ""
  var day: Date?
  /// Dans la fenêtre du raccourci global.
  var floating = false
  /// Reçoit la note quand la dictée contient plusieurs choses.
  var heard: ((UUID) -> Void)?
  @State private var text = ""
  /// Réponse à « Quel projet ? ». Vide : aucun projet, choisi exprès.
  @State private var chosen: String?
  @State private var id = UUID()
  @FocusState private var focused: Bool
  @ObservedObject private var projects = Projects.shared
  @ObservedObject private var panel = CapturePanel.shared
  @ObservedObject private var dictation = Dictation.shared
  var body: some View {
    let draft = Draft(text)
    let speaking = dictation.owner == id
    let project = project(for: draft)
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Image(systemName: "plus").foregroundStyle(brand)
        TextField(
          speaking
            ? dictation.phase == .transcribing ? "Je transcris…" : "Je t’écoute…"
            : "Écris ou dicte : « appeler Camille demain 15h »", text: $text
        ).textFieldStyle(.plain).font(.system(size: floating ? 18 : 14)).focused($focused)
          .onSubmit { add() }.disabled(speaking).accessibilityLabel("Ajouter une tâche")
        if !text.isEmpty {
          Button("Ajouter", action: add).controlSize(.small).disabled(draft.name.isEmpty)
        }
        DictationButton(owner: id, toggle: dictate)
      }
      HStack(spacing: 7) {
        if draft.due != nil || !draft.project.isEmpty || draft.priority { DraftChips(d: draft) }
        // Le projet deviné ou choisi reste modifiable d'un clic.
        if draft.project.isEmpty, let project, !project.isEmpty, !draft.name.isEmpty {
          ProjectChip(name: project) { chosen = $0 }
        }
      }
      if project == nil, draft.name.contains(" "), !projects.list.isEmpty {
        ProjectQuestion(text: draft.name, keys: floating) { chosen = $0 }
      }
    }.padding(14).background(floating ? .clear : subtle, in: corner)
      .overlay(corner.strokeBorder(focused && !floating ? brand.opacity(0.5) : .clear))
      .onAppear { if floating { focused = true } }
      .onChange(of: panel.pulse) { if floating { dictate() } }
      .onChange(of: text.isEmpty) { if text.isEmpty { chosen = nil } }
  }
  /// Dit dans la phrase, choisi, page ouverte, puis deviné. Rien : Ari demande.
  private func project(for draft: Draft) -> String? {
    if !draft.project.isEmpty { return draft.project }
    return chosen ?? (space.isEmpty ? Guess.sure(draft.name) : space)
  }
  private func dictate() {
    if dictation.owner == id {
      dictation.stop()
      return
    }
    dictation.start(id, project: space) { result in
      switch result {
      case .text(let said): text = text.isEmpty ? said : text + " " + said
      case .note(let take):
        if let heard {
          heard(take)
        } else if Journal.shared.page != .today || Journal.shared.sheet != nil {
          Toast.shared.show("Je trie ta note", "Voir") {
            Journal.shared.sheet = nil
            Journal.shared.go(.today)
          }
        }
      case .nothing: break
      }
      focused = true
    }
  }
  private func add() {
    var draft = Draft(text)
    guard !draft.name.isEmpty else { return }
    if draft.due == nil, let day { draft.due = Moment.endOfDay(day) }
    let undo = Undo()
    let task = draft.reminder(space: project(for: draft) ?? "")
    if Agenda.shared.put(task) {
      text = ""
      if floating { Toast.shared.show(
        "Ajouté : \(task.name) · \(task.dueLabel)" + (task.space.map { " · " + $0 } ?? "")) { undo.run() } }
    }
    focused = true
  }
}

// MARK: - De la prise aux actions

extension Journal {
  /// Le profil de la personne qui utilise Ari.
  var me: Entry? {
    items(.person).first { $0.me == true } ?? items(.person).first { plain($0.title) == "moi" }
  }
  var myName: String? {
    guard let me else { return nil }
    guard plain(me.title) == "moi" else { return me.title }
    let line = me.body.split(separator: "\n").first.map {
      $0.trimmingCharacters(in: .whitespaces)
    }
    return line.flatMap { $0.isEmpty || $0.count > 48 ? nil : $0 } ?? me.title
  }
  func profile(_ name: String) -> Entry? {
    let people = items(.person)
    return People.find(name, in: people.map(\.title)).map { people[$0] }
  }
}

extension Desk {
  static let generic = ["", "Note vocale", "Réunion", "Note iPhone", "Sans titre"]
  static func untitled(_ title: String) -> Bool { generic.contains(title) || title.hasPrefix("Appel ") && title.hasSuffix(" en cours") }

  /// L'utilisateur corrige la nature : le compte rendu est refait.
  func reclassify(_ id: UUID, as nature: Nature) {
    guard jobs.insert(id).inserted else { return }
    update(id) {
      $0.nature = nature
      $0.natureChosen = true
    }
    let previous = work
    work = Task(priority: .utility) {
      await previous?.value
      await analyze(id, summarize: true)
      jobs.remove(id)
    }
  }
  /// Projet, personnes et rendez-vous connus, pour mieux comprendre les paroles.
  func backdrop(_ take: Take) -> Backdrop {
    let project = take.project.isEmpty ? Guess.sure(take.transcript) ?? "" : take.project
    let p = Projects.shared.find(project)
    let present = Journal.shared.items(.person).filter { take.people?.contains($0.id) == true }.map(\.title)
    let event = Agenda.shared.event(at: take.created).map(Meeting.init)
    return Backdrop(
      projects: Projects.shared.known, project: project,
      about: [p?.about ?? "", (p?.hints ?? "").isEmpty ? "" : "mots courants : " + (p?.hints ?? "")]
        .filter { !$0.isEmpty }.joined(separator: " ; "),
      people: Array(Set(present + (event?.names ?? []))).sorted(), event: event?.title ?? "", date: take.created)
  }

  /// Titre, projet et propositions. Une nouvelle analyse conserve les choix déjà faits.
  func analyze(_ id: UUID, summarize: Bool = false) async {
    guard let take = takes.first(where: { $0.id == id }), !take.transcript.isEmpty else { return }
    let study = await Analyst.study(
      take.transcript, backdrop(take), chosen: take.natureChosen == true ? take.nature : nil)
    let fresh = study.analysis
    update(id) { t in
      // Un échec complet ne remplace ni la nature ni un résumé déjà bon.
      let lost = fresh.failed && fresh.items.isEmpty
      if !lost || t.nature == nil { t.nature = study.nature }
      if summarize && !lost || t.summary.isEmpty || t.nature != .notes && !lost { t.summary = study.summary }
      let settled = t.analysis?.items.filter { $0.state != .pending } ?? []
      var next = fresh
      next.items =
        settled
        + fresh.items.filter { item in
          !settled.contains { Analyst.duplicate($0, item) }
        }
      if fresh.failed && fresh.items.isEmpty, let old = t.analysis { next.items = old.items }
      t.analysis = next
      if t.nature != .notes, let event = Agenda.shared.event(at: t.created).map(Meeting.init) {
        t.join(event, sure: event.fits(t.transcript))
      }
      if Self.untitled(t.title), !fresh.title.isEmpty { t.title = fresh.title }
      // Un projet cité au passage ne classe pas toute la prise.
      let work = fresh.items.filter { $0.kind != .person }
      let labels = Dictionary(grouping: work.filter { !$0.project.isEmpty }, by: \.project)
      if t.project.isEmpty, let top = labels.max(by: { $0.value.count < $1.value.count }),
        top.value.count * 2 > work.count
      {
        t.project = top.key
      }
      if !t.project.isEmpty {
        for i in t.analysis?.items.indices ?? 0..<0 {
          guard let item = t.analysis?.items[i], item.state == .pending, !item.content,
            item.kind != .person, item.project.isEmpty
          else { continue }
          t.analysis?.items[i].project = t.project
        }
      }
      if !t.exchange, let me = Journal.shared.me, !(t.people ?? []).contains(me.id) {
        t.people = (t.people ?? []) + [me.id]
      }
    }
  }

  private func settle(_ take: UUID, _ item: UUID, _ state: Proposal.State) {
    edit(item, of: take) { $0.state = state }
  }
  func edit(_ item: UUID, of take: UUID, _ change: (inout Proposal) -> Void) {
    update(take) { t in
      if let i = t.analysis?.items.firstIndex(where: { $0.id == item }) {
        change(&t.analysis!.items[i])
      }
    }
  }
  /// Classe la prise, et ce qui attend dedans sans projet propre.
  func file(_ take: UUID, under project: String) {
    update(take) { t in
      let old = t.project
      t.project = project
      for i in t.analysis?.items.indices ?? 0..<0 {
        guard let item = t.analysis?.items[i], item.state == .pending, !item.content,
          item.kind != .person, item.project.isEmpty || item.project == old
        else { continue }
        t.analysis?.items[i].project = project
      }
    }
  }
  /// Exécute un choix, puis laisse quelques secondes pour l'annuler.
  private func decide(_ take: UUID, _ text: String, _ action: () -> Void) {
    let undo = Undo()
    let before = takes.first { $0.id == take }?.analysis
    withAnimation(.snappy(duration: 0.25)) { action() }
    Toast.shared.show(text) {
      undo.run()
      self.update(take) { $0.analysis = before }
    }
  }
  func dismiss(_ item: Proposal, of take: Take) {
    decide(take.id, "Proposition ignorée") { settle(take.id, item.id, .dismissed) }
  }
  func keep(_ item: Proposal, of take: Take) {
    let place = item.kind == .task ? "tes tâches" : item.kind == .idea ? "tes idées" : "tes contacts"
    decide(take.id, "Ajouté à " + place) { accept(item, of: take) }
  }
  func dismissAll(_ take: Take) {
    let items = takes.first { $0.id == take.id }?.analysis?.pending ?? []
    decide(take.id, "Propositions ignorées") {
      for item in items { settle(take.id, item.id, .dismissed) }
    }
  }
  func keepAll(_ take: Take) {
    let items = takes.first { $0.id == take.id }?.analysis?.pending ?? []
    decide(take.id, items.count > 1 ? "\(items.count) éléments ajoutés" : "Élément ajouté") {
      for item in items { accept(item, of: take) }
    }
  }
  private func accept(_ item: Proposal, of take: Take) {
    let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else { return }
    let saved: Bool
    switch item.kind {
    case .task:
      var r = Reminder(name: title, due: .distantFuture, source: take.id)
      r.plan(item.due, item.timed)
      r.space = item.project.isEmpty ? nil : item.project
      if item.waiting == true { r.waiting = true }
      r.notes = item.start.map { take.passage($0) } ?? ""
      saved = Agenda.shared.put(r)
    case .idea:
      var e = Entry(
        kind: .idea, title: title, space: item.project, source: take.id, start: item.start,
        excerpt: item.start.map { take.passage($0) } ?? "", highlight: .idea)
      e.format = item.format
      saved = Journal.shared.store(e)
    case .person:
      var e = Journal.shared.profile(title) ?? Entry(kind: .person, title: title)
      e.mentions =
        [Mention(date: take.created, text: item.detail, take: take.id)] + (e.mentions ?? [])
      saved = Journal.shared.store(e)
    }
    if saved { settle(take.id, item.id, .kept) }
  }
}

extension Proposal {
  /// Une vidéo ou un article relève de la création, pas du projet dont parle la prise.
  var content: Bool { kind == .idea && !["", "Autre", "Fonctionnalité"].contains(format) }
}
extension Reminder {
  mutating func plan(_ date: Date?, _ timed: Bool) {
    let alarmed = noDate != true && allDay != true
    snooze = nil
    noDate = date == nil ? true : nil
    allDay = date != nil && !timed ? true : nil
    due = date.map { timed ? $0 : Moment.endOfDay($0) } ?? .distantFuture
    lead = date != nil && timed ? (alarmed ? lead ?? 0 : 0) : -1
  }
}
extension Agenda {
  func discard(_ r: Reminder) {
    let undo = Undo()
    if withAnimation(.snappy, { remove(r) }) { Toast.shared.show("Tâche supprimée") { undo.run() } }
  }
  func finish(_ r: Reminder) {
    let undo = Undo()
    withAnimation(.snappy(duration: 0.3)) { complete(r) }
    if !r.done { Toast.shared.show("Terminé : " + r.name) { undo.run() } }
  }
}

// MARK: - Choisir une date en un geste

struct WhenPicker: View {
  let value: Date?
  let timed: Bool
  let pick: (Date?, Bool) -> Void
  @State private var text = ""
  @FocusState private var focused: Bool
  @Environment(\.dismiss) private var dismiss
  private func choose(_ date: Date?, _ timed: Bool = false) {
    pick(date, timed)
    dismiss()
  }
  var body: some View {
    let found = Moment.parse(text)
    VStack(alignment: .leading, spacing: 10) {
      TextField("vendredi 15h, dans 3 jours…", text: $text).textFieldStyle(.roundedBorder)
        .focused($focused).onSubmit { if found.date != nil { choose(found.date, found.timed) } }
      if let date = found.date {
        Button { choose(date, found.timed) } label: {
          Chip(text: Reminder.label(date, found.timed), icon: "return", color: brand)
        }.buttonStyle(.plain)
      }
      ForEach(["Aujourd’hui", "Demain", "Ce week-end", "Semaine prochaine"], id: \.self) { name in
        let date = Moment.parse(name).date
        Button {
          choose(date)
        } label: {
          HStack {
            Text(name)
            Spacer()
            if let date {
              Text(
                date,
                format: .dateTime.locale(Locale(identifier: "fr_FR")).weekday(.abbreviated).day()
              ).foregroundStyle(.secondary)
            }
          }.contentShape(Rectangle())
        }.buttonStyle(.plain)
      }
      if value != nil { Button("Sans date") { choose(nil) }.buttonStyle(.plain) }
      Divider()
      DatePicker(
        "Jour",
        selection: Binding(
          get: { value ?? Date() },
          set: { day in
            let c = Calendar.current
            let t = c.dateComponents([.hour, .minute], from: value ?? day)
            let date =
              timed && value != nil
              ? c.date(bySettingHour: t.hour ?? 9, minute: t.minute ?? 0, second: 0, of: day) : day
            pick(date, timed && value != nil)
          }), displayedComponents: .date
      ).datePickerStyle(.graphical).labelsHidden()
      if let value {
        if timed {
          DatePicker(
            "Heure", selection: Binding(get: { value }, set: { pick($0, true) }),
            displayedComponents: .hourAndMinute)
        } else {
          Button("Ajouter une heure", systemImage: "bell") {
            pick(
              Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: value) ?? value,
              true)
          }.buttonStyle(.plain).foregroundStyle(brand)
        }
      }
    }.padding(16).frame(width: 270).environment(\.locale, Locale(identifier: "fr_FR")).tint(brand)
      .onAppear { focused = true }
  }
}
struct DateChip: View {
  let value: Date?
  let timed: Bool
  let pick: (Date?, Bool) -> Void
  @State private var open = false
  var body: some View {
    Button {
      open = true
    } label: {
      Chip(
        text: value.map { Reminder.label($0, timed) } ?? "Sans date",
        icon: value != nil && timed ? "bell" : "calendar",
        color: value == nil ? .secondary : value! < Date() ? .red : brand)
    }.buttonStyle(.plain).help("Changer la date").popover(isPresented: $open) {
      WhenPicker(value: value, timed: timed, pick: pick)
    }
  }
}
extension Reminder {
  static func label(_ date: Date, _ timed: Bool) -> String {
    var r = Reminder(name: "", due: date)
    r.allDay = !timed
    return r.dueLabel
  }
}
struct ProjectChip: View {
  let name: String
  var label = "Projet"
  let pick: (String) -> Void
  @ObservedObject private var projects = Projects.shared
  var body: some View {
    Menu {
      Button("Aucun projet") { pick("") }
      ForEach(projects.list) { p in Button(p.name) { pick(p.name) } }
    } label: {
      Chip(
        text: name.isEmpty ? label : name, icon: "folder",
        color: name.isEmpty ? .secondary : tone(name))
    }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
      .help("Changer le projet")
  }
}

extension Take {
  func passage(_ start: Int) -> String {
    let rows = transcript.components(separatedBy: "\n")
    guard
      let i = rows.lastIndex(where: { row in
        seconds(String(row.prefix(while: { $0 != "]" }))).map { $0 <= start } ?? false
      })
    else { return "" }
    return context(i)
  }
}

/// Une proposition se corrige directement : texte, type, date, format et projet.
struct ProposalRow: View {
  let item: Proposal
  let take: Take
  @ObservedObject var desk = Desk.shared
  @State private var opened = ""
  @FocusState private var focused: Bool
  private func text(_ key: WritableKeyPath<Proposal, String>) -> Binding<String> {
    Binding(
      get: { item[keyPath: key] },
      set: { value in
        // Entrée valide la ligne au lieu d'ajouter un retour.
        if value.contains("\n") {
          focused = false
        } else {
          desk.edit(item.id, of: take.id) { $0[keyPath: key] = value }
        }
      })
  }
  private func learn() {
    let old = opened
    opened = ""
    if !old.isEmpty && old != item.title { desk.notice(from: old, to: item.title) }
  }
  var body: some View {
    HStack(alignment: .top, spacing: 9) {
      Menu {
        ForEach([(Proposal.Kind.task, "Tâche"), (.idea, "Idée"), (.person, "Personne")], id: \.0) {
          kind, name in
          Button(name) {
            desk.edit(item.id, of: take.id) {
              $0.kind = kind
              if kind == .idea && $0.format.isEmpty { $0.format = "Autre" }
            }
          }
        }
      } label: {
        Image(
          systemName: item.kind == .task
            ? "checkmark.circle" : item.kind == .idea ? "lightbulb" : "person"
        ).foregroundStyle(.secondary).frame(width: 20, height: 20)
      }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("Changer en tâche, idée ou personne").accessibilityLabel("Type")
      VStack(alignment: .leading, spacing: 7) {
        TextField("Titre", text: text(\.title), axis: .vertical).textFieldStyle(.plain).font(
          .system(size: 14, weight: .medium)
        ).focused($focused).help("Clique pour corriger")
        if item.kind == .person {
          TextField("Ce qu’il faut savoir", text: text(\.detail), axis: .vertical).textFieldStyle(
            .plain
          ).font(.callout).foregroundStyle(.secondary)
        }
        HStack(spacing: 6) {
          if item.kind == .task {
            DateChip(value: item.due, timed: item.timed) { date, timed in
              desk.edit(item.id, of: take.id) {
                $0.due = date.map { timed ? $0 : Moment.endOfDay($0) }
                $0.timed = timed
              }
            }
          }
          if item.kind == .idea {
            Menu {
              ForEach(ideaFormats, id: \.self) { f in
                Button(f) { desk.edit(item.id, of: take.id) { $0.format = f } }
              }
            } label: {
              Chip(
                text: item.format == "Autre" ? "Format" : item.format, icon: "sparkles",
                color: item.format == "Autre" ? .secondary : .purple)
            }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
          }
          if item.kind == .person {
            let known = Journal.shared.profile(item.title)
            Chip(
              text: known == nil ? "Nouveau profil" : "Complète " + (known?.title ?? ""),
              icon: "person.crop.circle")
          } else {
            ProjectChip(name: item.project) { name in
              desk.edit(item.id, of: take.id) { $0.project = name }
            }
            if item.project.isEmpty, let likely = Guess.rank(item.title).first?.name {
              Button {
                desk.edit(item.id, of: take.id) { $0.project = likely }
              } label: {
                Chip(text: likely + " ?", icon: "sparkles", color: tone(likely))
              }.buttonStyle(.plain).help("Classer dans \(likely)")
            }
          }
        }
      }
      Spacer(minLength: 2)
      Button("Ignorer " + item.title, systemImage: "xmark") { desk.dismiss(item, of: take) }
        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help("Ignorer")
        .padding(5)
      Button("Garder " + item.title, systemImage: "checkmark") {
        if let fresh = desk.takes.first(where: { $0.id == take.id })?.analysis?.items.first(where: {
          $0.id == item.id
        }) { desk.keep(fresh, of: take) }
        // En dernier : son message explique ce qui a été retenu.
        learn()
      }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(brand).fontWeight(.bold)
        .help("Garder").padding(5)
    }.padding(.vertical, 6)
      .onChange(of: focused) { if focused { opened = item.title } else { learn() } }
      .onDisappear { learn() }
  }
}

/// Une prise et ce qu'Ari propose d'en garder.
struct ReviewCard: View {
  let take: Take
  var linked = false
  /// Dans Aujourd'hui, seules les premières lignes s'affichent pour garder la journée visible.
  var limit = Int.max
  @State private var open = false
  @ObservedObject var desk = Desk.shared
  private func count(_ kind: Proposal.Kind, _ one: String, _ many: String) -> String? {
    let n = take.analysis?.pending.filter { $0.kind == kind }.count ?? 0
    return n == 0 ? nil : "\(n) " + (n > 1 ? many : one)
  }
  var body: some View {
    let order: [Proposal.Kind] = [.task, .idea, .person]
    let all = take.analysis?.pending ?? []
    let pending = order.flatMap { kind in all.filter { $0.kind == kind } }
    let shown = open ? pending : Array(pending.prefix(limit))
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline) {
        VStack(alignment: .leading, spacing: 4) {
          if linked {
            Button(take.title, systemImage: "waveform") { Journal.shared.go(.note, take.id) }
              .buttonStyle(.plain).font(.headline).lineLimit(1)
          }
          Text(
            [
              count(.task, "tâche", "tâches"), count(.idea, "idée", "idées"),
              count(.person, "personne", "personnes"),
            ].compactMap { $0 }.joined(separator: " · ") + " à valider"
          ).font(linked ? .callout : .headline).foregroundStyle(linked ? .secondary : .primary)
        }
        Spacer()
        Button("Tout garder") { desk.keepAll(take) }.buttonStyle(.borderedProminent)
          .controlSize(.small)
      }.rowMenu { TakeMenu(desk: desk, take: take) }
      ForEach(shown) { ProposalRow(item: $0, take: take) }
      if pending.count > limit && (open || shown.count < pending.count) {
        Button(
          open ? "Réduire" : shown.isEmpty ? "Voir le détail" : "Voir les \(pending.count - shown.count) autres",
          systemImage: open ? "chevron.up" : "chevron.down"
        ) { withAnimation(.snappy(duration: 0.25)) { open.toggle() } }.buttonStyle(.plain).font(
          .callout
        ).foregroundStyle(brand)
      }
    }.card(brand.opacity(0.07))
  }
}

// MARK: - Lieu de la prise, si l'utilisateur l'a activé

@MainActor final class Whereabouts: NSObject, @MainActor CLLocationManagerDelegate {
  static let shared = Whereabouts()
  private let manager = CLLocationManager()
  private var take: UUID?
  func note(_ id: UUID) {
    guard UserDefaults.standard.bool(forKey: "place") else { return }
    take = id
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    if manager.authorizationStatus == .notDetermined {
      manager.requestWhenInUseAuthorization()
    } else {
      manager.requestLocation()
    }
  }
  func ask() {
    if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
  }
  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    if take != nil && manager.authorizationStatus == .authorizedAlways { manager.requestLocation() }
  }
  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { take = nil }
  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let id = take, let location = locations.last else { return }
    take = nil
    Task {
      guard let request = MKReverseGeocodingRequest(location: location),
        let item = try? await request.mapItems.first
      else { return }
      let place = item.address?.shortAddress ?? item.name ?? ""
      if !place.isEmpty { Desk.shared.update(id) { $0.place = place } }
    }
  }
}
