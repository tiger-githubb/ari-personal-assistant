import Foundation

// Lancé par Tests/run.sh dans un dossier de données vide.
@main struct Logique {
  @MainActor static func main() async {
    var failures = 0
    func check(_ name: String, _ ok: Bool) {
      if !ok { failures += 1 }
      print(ok ? "ok    " : "ÉCHEC ", name)
    }
    let desk = Desk.shared, journal = Journal.shared, agenda = Agenda.shared
    guard ProcessInfo.processInfo.environment["ARI_HOME"] != nil, desk.takes.isEmpty else {
      print("Lance Tests/run.sh : ces tests exigent un dossier vide.")
      exit(2)
    }

    check("noms proches", Ear.key("Mathild") == Ear.key("Mathilde") && Ear.key("Marine") != Ear.key("Martine"))
    check("projets neutres", Projects.shared.list.map(\.name) == ["Travail", "Personnel"])

    // Le nom de l'app, sans toucher aux personnes qui portent un nom voisin.
    let lexicon = Lexicon.shared
    check("nom connu de la dictée", lexicon.vocabulary.first == "Ari")
    check("ancien nom corrigé", lexicon.correct("Finaliser l'application Aris, puis ouvrir Arri.") == "Finaliser l'application Ari, puis ouvrir Ari.")
    check("nom voisin dans le contexte", lexicon.correct("Dans l'application Harris et l'assistant Harry") == "Dans l'application Ari et l'assistant Ari")
    check("prénoms conservés", lexicon.correct("Appeler Harry et Alice, puis Aristide") == "Appeler Harry et Alice, puis Aristide")
    journal.store(Entry(kind: .person, title: "Aris Martin"))
    check("une personne garde son nom", lexicon.correct("Appeler Aris") == "Appeler Aris")
    journal.store(journal.entries[0], delete: true)
    check("rien à enregistrer", lexicon.terms.isEmpty)

    // Suppression d'une prise, avec ou sans transcription, puis retour.
    let empty = Take(title: "Erreur"), full = {
      var t = Take(title: "Réunion")
      t.transcript = "[00:00:00] Bonjour."
      t.analysis = Analysis(items: [Proposal(kind: .task, title: "Appeler"), Proposal(kind: .idea, title: "Vidéo")])
      return t
    }()
    for t in [empty, full] { try? t.save() }
    desk.takes = [empty, full]
    desk.jobs.insert(full.id)
    desk.discard(full)
    check("corbeille pendant un traitement", desk.takes.map(\.id) == [empty.id])
    check("dossier déplacé", !FileManager.default.fileExists(atPath: full.folder.path))
    desk.update(full.id) { $0.summary = "tardif" }
    check("rien n'est réécrit après coup", !FileManager.default.fileExists(atPath: full.folder.path))
    desk.jobs.remove(full.id)
    Toast.shared.act()
    check("prise restaurée à sa place", desk.takes.map(\.id) == [empty.id, full.id])
    check("contenu restauré", FileManager.default.fileExists(atPath: full.folder.appending(path: "Note.json").path))

    desk.dismissAll(desk.takes[1])
    check("propositions ignorées", desk.takes[1].analysis?.pending.isEmpty == true && agenda.tasks.isEmpty)
    Toast.shared.act()
    check("propositions rétablies", desk.takes[1].analysis?.pending.count == 2)

    desk.discard(empty)
    check("corbeille sans transcription", desk.takes.map(\.id) == [full.id])
    // Ne laisse rien dans la corbeille de la personne qui lance les tests.
    Toast.shared.act()
    for t in [empty, full] { try? FileManager.default.removeItem(at: t.folder) }

    // Fiches et tâches.
    for name in ["C", "B", "A"] { journal.store(Entry(kind: .idea, title: name)) }
    journal.discard(journal.entries[1])
    check("idée supprimée", journal.entries.map(\.title) == ["A", "C"])
    Toast.shared.act()
    check("idée rétablie à sa place", journal.entries.map(\.title) == ["A", "B", "C"])
    agenda.put(Reminder(name: "Tâche", due: Date()))
    agenda.discard(agenda.tasks[0])
    check("tâche supprimée", agenda.tasks.isEmpty)
    Toast.shared.act()
    check("tâche rétablie", agenda.tasks.count == 1)
    var moved = agenda.tasks[0]
    moved.move(to: nil)
    check("date retirée", moved.noDate == true)

    print(failures == 0 ? "Tout passe." : "\(failures) échec(s)")
    exit(failures == 0 ? 0 : 1)
  }
}
