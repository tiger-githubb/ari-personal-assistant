import SwiftUI

/// Ce que Dot peut demander à Ari. La commande locale `ari` dépose un ordre, l'app l'exécute :
/// elle reste seule à écrire dans ses fichiers. Ni suppression, ni enregistrement à distance.
struct Order: Codable {
  let id: UUID
  let action: String
  var target: UUID?
  var title: String?
  var note: String?
  var project: String?
  /// Secondes depuis 2001, comme les autres dates d'Ari.
  var due: Date?
  var timed: Bool?
  var undated: Bool?
  var priority: Bool?
  var format: String?
  var status: String?
  var result: String?
  var by: String?
  /// Pour un projet : autres écritures et mots qui y font penser.
  var aliases: String?
  var hints: String?
}
struct Outcome: Codable {
  let ok: Bool
  let message: String
  var id: UUID?
}
struct Step: Codable, Hashable {
  var date = Date()
  let text: String
}

@MainActor enum Pilot {
  static let folder = root.appending(path: "Ordres")
  private static let access = root.appending(path: "Access.json")

  static func run() {
    guard
      let urls = try? FileManager.default.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
    else { return }
    for url in urls {
      if url.pathExtension == "done" {
        let date = try? url.resourceValues(forKeys: [.contentModificationDateKey])
          .contentModificationDate
        if let date, date.timeIntervalSinceNow < -3600 {
          try? FileManager.default.removeItem(at: url)
        }
        continue
      }
      guard url.pathExtension == "json", let data = try? Data(contentsOf: url) else { continue }
      let name = url.deletingPathExtension().lastPathComponent
      let outcome: Outcome
      if let order = try? JSONDecoder().decode(Order.self, from: data), order.id.uuidString == name {
        outcome = perform(order)
      } else {
        outcome = Outcome(ok: false, message: "Ordre illisible")
      }
      // Retiré avant la réponse : un ordre n'est jamais exécuté deux fois.
      guard (try? FileManager.default.removeItem(at: url)) != nil else { continue }
      try? JSONEncoder().encode(outcome).write(
        to: folder.appending(path: name + ".done"), options: .atomic)
    }
  }

  static func perform(_ o: Order) -> Outcome {
    let agenda = Agenda.shared, journal = Journal.shared, undo = Undo()
    let by = o.by ?? "Dot"
    let title = o.title?.trimmingCharacters(in: .whitespacesAndNewlines)
    func no(_ s: String) -> Outcome { Outcome(ok: false, message: s) }
    func yes(_ s: String, _ id: UUID) -> Outcome {
      Toast.shared.show(by + " · " + s) { undo.run() }
      return Outcome(ok: true, message: s, id: id)
    }
    var project: String?
    if o.action == "project.add" {
      guard let title, !title.isEmpty else { return no("Nom manquant") }
      let old = Projects.shared.match(title)
      var p = old ?? Projects.shared.new(title)
      if let note = o.note { p.about = note }
      if let aliases = o.aliases { p.aliases = aliases }
      if let hints = o.hints { p.hints = hints }
      guard Projects.shared.put(p) else { return no("Écriture impossible") }
      return yes((old == nil ? "Projet créé : " : "Projet complété : ") + p.name, p.id)
    }
    if let asked = o.project, !asked.isEmpty {
      guard
        let found = Projects.shared.known.first(where: { k in
          ([k.name] + k.aliases).contains { plain($0) == plain(asked) }
        })
      else {
        return no(
          "Projet inconnu : \(asked). Projets : "
            + Projects.shared.list.map(\.name).joined(separator: ", "))
      }
      project = found.name
    }
    switch o.action {
    case "task.add":
      guard let title, !title.isEmpty else { return no("Titre manquant") }
      var r = Reminder(name: title, due: Date())
      r.plan(o.due, o.timed == true)
      r.notes = o.note
      r.space = project
      r.priority = o.priority
      // Un agent qui réessaie ne crée pas de doublon.
      if let same = agenda.tasks.first(where: {
        !$0.done && plain($0.name) == plain(r.name) && $0.noDate == r.noDate
          && ($0.noDate == true || abs($0.due.timeIntervalSince(r.due)) < 60)
      }) {
        return Outcome(ok: true, message: "Déjà dans Ari : \(same.name)", id: same.id)
      }
      guard agenda.put(r) else { return no("Écriture impossible") }
      let done = yes("Tâche ajoutée : \(r.name) · \(r.dueLabel)", r.id)
      guard project == nil, let likely = Guess.rank(r.name).first?.name else { return done }
      // L'agent pose la question, la personne décide.
      return Outcome(
        ok: true, message: done.message + ". Sans projet. Projet probable, à confirmer : " + likely,
        id: r.id)
    case "task.update":
      guard var r = agenda.tasks.first(where: { $0.id == o.target }) else {
        return no("Tâche introuvable")
      }
      if let title, !title.isEmpty { r.name = title }
      if o.undated == true { r.plan(nil, false) } else if let due = o.due { r.plan(due, o.timed == true) }
      if let note = o.note { r.notes = note }
      if let project { r.space = project }
      if let p = o.priority { r.priority = p }
      guard agenda.put(r) else { return no("Écriture impossible") }
      return yes("Tâche modifiée : \(r.name) · \(r.dueLabel)", r.id)
    case "task.done", "task.reopen":
      guard let r = agenda.tasks.first(where: { $0.id == o.target }) else {
        return no("Tâche introuvable")
      }
      let finish = o.action == "task.done"
      if r.done != finish { agenda.complete(r) }
      return yes((finish ? "Tâche terminée : " : "Tâche rouverte : ") + r.name, r.id)
    case "idea.add":
      guard let title, !title.isEmpty else { return no("Titre manquant") }
      let e = Entry(
        kind: .idea, title: title, body: o.note ?? "", space: project ?? "",
        format: o.format ?? "Autre")
      journal.replace(e)
      return yes("Idée ajoutée : \(title)", e.id)
    case "mission.start":
      guard let title, !title.isEmpty else { return no("Titre manquant") }
      var e = Entry(kind: .mission, title: title, body: o.note ?? "", space: project ?? "")
      e.status = "En cours"
      e.log = [Step(text: "Commencé")]
      journal.replace(e)
      return yes("Travaille sur : \(title)", e.id)
    case "mission.update":
      guard var e = journal.items(.mission).first(where: { $0.id == o.target }) else {
        return no("Mission introuvable")
      }
      if let status = o.status {
        guard Entry.states.contains(status) else {
          return no("Statut inconnu. Statuts : " + Entry.states.joined(separator: ", "))
        }
        e.status = status
      }
      if let result = o.result { e.result = result }
      let text = o.note ?? o.status ?? "Résultat ajouté"
      e.log = Array(((e.log ?? []) + [Step(text: text)]).suffix(200))
      e.date = Date()
      journal.replace(e)
      return yes(e.title + " · " + text, e.id)
    default: return no("Action inconnue : " + o.action)
    }
  }

  /// La commande lit ce fichier avant de montrer une note ou un profil.
  static var reads: Bool {
    get {
      (try? JSONDecoder().decode([String: Bool].self, from: Data(contentsOf: access)))?["notes"]
        ?? false
    }
    set {
      do { try JSONEncoder().encode(["notes": newValue]).write(to: access, options: .atomic) } catch {
        Desk.shared.notice = error.localizedDescription
      }
    }
  }
}

struct PilotSettings: View {
  @State private var reads = Pilot.reads
  var body: some View {
    Text("Dot").sectionTitle()
    Panel {
      SwitchRow("Dot peut lire mes notes et les profils", "sparkles", $reads).onChange(of: reads) {
        Pilot.reads = reads
      }
    }
    Text(
      "Connecté à ton Mac, Dot ajoute, modifie et termine tes tâches, et note ici ce qu’il fait. Il ne peut rien supprimer ni enregistrer. Ce qu’il lit part chez OpenAI."
    ).foregroundStyle(.secondary)
  }
}

struct MissionLog: View {
  let e: Entry
  var body: some View {
    if e.status == "À lire" {
      Button("C’est lu", systemImage: "checkmark") {
        var done = e
        done.status = "Terminé"
        Journal.shared.replace(done)
      }
    }
    if let log = e.log, !log.isEmpty {
      Text("Activité").sectionTitle()
      ForEach(log.reversed(), id: \.self) { s in
        VStack(alignment: .leading, spacing: 3) {
          Text(s.text).textSelection(.enabled)
          Text(s.date, format: .dateTime.day().month(.abbreviated).hour().minute()).font(.caption)
            .foregroundStyle(.secondary)
        }
      }
    }
  }
}
