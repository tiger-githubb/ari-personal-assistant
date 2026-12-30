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

    // Une phrase dictée devient une tâche classée.
    let c = Calendar.current
    let noon = c.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 12, minute: 45))!  // mercredi
    func heard(_ text: String, _ rest: String, _ day: Int?, _ clock: String?) {
      let m = Moment.parse(text, now: noon)
      let d = m.date.map { c.dateComponents([.day, .hour, .minute], from: $0) }
      let hour = m.timed ? d.map { String(format: "%02d:%02d", $0.hour!, $0.minute!) } : nil
      let ok = m.rest == rest && d?.day == day && hour == clock
      check(text, ok)
      if !ok { print("        →", m.rest, "|", d?.day ?? 0, hour ?? "-") }
    }
    heard("Finaliser l'application Ari avant 16 heures", "Finaliser l'application Ari", 30, "16:00")
    heard("Finaliser l'application aujourd’hui avant seize heures", "Finaliser l'application", 30, "16:00")
    heard("Appeler Camille demain 9 heures", "Appeler Camille", 31, "09:00")
    heard("Appeler Camille demain à 9 h 30", "Appeler Camille", 31, "09:30")
    heard("Appeler Camille demain soir à 8 heures", "Appeler Camille", 31, "20:00")
    heard("Appeler Camille aujourd'hui à 4 heures", "Appeler Camille", 30, "16:00")
    heard("Appeler Camille à dix-sept heures et demie", "Appeler Camille", 30, "17:30")
    heard("Appeler Camille à 15 heures moins le quart", "Appeler Camille", 30, "14:45")
    heard("Voir Camille vendredi entre 14 et 16 heures", "Voir Camille", 1, "14:00")
    heard("Voir Camille demain de 10h à 11h", "Voir Camille", 31, "10:00")
    heard("Envoyer le devis avant midi demain", "Envoyer le devis", 31, "12:00")
    heard("Envoyer le devis d'ici deux heures", "Envoyer le devis", 30, "14:45")
    heard("Envoyer le devis en fin de journée", "Envoyer le devis", 30, "18:00")
    heard("Appeler Camille demain 15h", "Appeler Camille", 31, "15:00")
    heard("Appeler Camille le 5 janvier", "Appeler Camille", 5, nil)
    heard("Réserver la salle pour 2 heures", "Réserver la salle pour 2 heures", nil, nil)
    heard("Préparer une réunion de 2 heures", "Préparer une réunion de 2 heures", nil, nil)
    heard("Faire demain 2 heures de sport", "Faire 2 heures de sport", 31, nil)
    heard("Relire 3 pages pour Camille", "Relire 3 pages pour Camille", nil, nil)

    let studio = Project(name: "Lumeo", aliases: "tableau")
    Projects.shared.put(studio)
    func filed(_ text: String, _ name: String, _ project: String, urgent: Bool = false) {
      let d = Draft(text)
      let ok = d.name == name && d.project == project && d.priority == urgent
      check(text, ok)
      if !ok { print("        →", d.name, "|", d.project, "|", d.priority) }
    }
    filed("Aujourd'hui, je dois finaliser le site avant 16 heures pour le projet Lumeo.", "Finaliser le site", "Lumeo")
    filed("Rappelle-moi demain à 10h d'appeler Camille", "Appeler Camille", "")
    filed("Ajoute une tâche pour demain : envoyer le devis dans le projet personnel", "Envoyer le devis", "Personnel")
    filed("Corriger la page d'accueil de Lumeo demain", "Corriger la page d'accueil de Lumeo", "Lumeo")
    filed("Corriger la page pour Luméo, c'est urgent", "Corriger la page", "Lumeo", urgent: true)
    filed("Relire Luméo demain", "Relire Luméo", "Lumeo")
    filed("Corriger la page pour le projet Lumméo", "Corriger la page", "Lumeo")
    filed("Acheter un tableau", "Acheter un tableau", "")
    filed("Chercher du travail demain", "Chercher du travail", "")
    filed("Lancer le projet Inconnu", "Lancer le projet Inconnu", "")
    filed("Appeler Camille #Studio p1", "Appeler Camille", "Studio", urgent: true)
    check("une seule action malgré « et demie »", Dictation.single("Appeler Camille demain à 16 heures et demie"))
    check("deux actions restent une note", !Dictation.single("Appeler Camille demain et envoyer le devis"))
    let task = Draft("Finaliser le site demain à 16 heures pour le projet Lumeo").reminder()
    check("tâche datée, classée, avec alarme", task.space == "Lumeo" && task.allDay != true && task.lead == 0)
    Projects.shared.remove(studio)

    // Le projet se devine, sinon Ari demande.
    var atelier = Projects.shared.new("Atelier"), carte = Projects.shared.new("Carte")
    atelier.hints = "affiches imprimeur tarif couleurs"
    carte.hints = "coupures quartier signalement tarif"
    Projects.shared.put(atelier)
    Projects.shared.put(carte)
    check("projet deviné", Guess.sure("Relancer l'imprimeur pour les affiches") == "Atelier")
    check("un seul mot ne suffit pas", Guess.sure("Relancer l'imprimeur") == nil && Guess.options("Relancer l'imprimeur").first == "Atelier")
    check("mot partagé : on demande", Guess.sure("Revoir le tarif") == nil && Guess.rank("Revoir le tarif").count == 2)
    Projects.shared.put(Projects.shared.new("Ari"))
    filed("Finaliser l'application Ari demain", "Finaliser l'application Ari", "Ari")
    filed("Imprimer la carte du quartier", "Imprimer la carte du quartier", "")
    filed("Carte à imprimer", "Carte à imprimer", "")
    Projects.shared.find("Ari").map(Projects.shared.remove)
    check("singulier et pluriel", Guess.rank("Coller une affiche").first?.name == "Atelier")
    check("phrase sans indice", Guess.rank("Prendre un moment pour me détendre").isEmpty)
    check("nom écrit autrement", Projects.shared.match("atel-ier")?.name == "Atelier")
    let answer = Pilot.perform(Order(id: UUID(), action: "task.add", title: "Relancer l'imprimeur"))
    check("l'agent reçoit la question", answer.ok && answer.message.contains("Atelier"))
    _ = Pilot.perform(Order(id: UUID(), action: "project.add", title: "Atelier", note: "Affiches"))
    check("projet complété sans doublon", Projects.shared.list.filter { $0.name == "Atelier" }.count == 1 && Projects.shared.find("Atelier")?.hints == atelier.hints)
    let brainList = #"[{"id":"open-carte","nom":"Open carte","entendu":[],"jours":4,"dernier":"2030-01-02","mots":["reseau"]},{"id":"x","nom":"ATELIER","entendu":[],"jours":1,"dernier":"","mots":[]}]"#
    Projects.shared.adopt(try! JSONDecoder().decode([Memory.Known].self, from: Data(brainList.utf8)))
    // Ce qu'un enregistrement est, d'après les paroles.
    func file(_ name: String) -> String {
      (try? String(contentsOfFile: "Tests/Conversations/\(name).txt", encoding: .utf8)) ?? ""
    }
    check("un appel se reconnaît aux réponses", Analyst.replies(file("appel-travail")) >= 3 && Analyst.replies(file("appel-perso")) >= 3)
    check("penser à voix haute n'est pas un appel", !file("voix-haute").isEmpty && Analyst.replies(file("voix-haute")) == 0)
    check("deux pistes qui parlent", Analyst.twoSided(file("appel-deux-pistes")) && !Analyst.twoSided(file("appel-travail")))
    // Les chiffres d'un compte rendu ont été prononcés.
    let heardNumbers = "Après douze jours il reste un seul inscrit. On a envoyé trois mille cartons."
    check("nombres en lettres", Analyst.supported("On a envoyé 3 000 cartons.", by: heardNumbers))
    check("nombre inventé", !Analyst.supported("On a envoyé 5000 cartons.", by: heardNumbers))
    check("proportion inventée", !Analyst.supported("Il reste un inscrit sur douze après douze jours.", by: heardNumbers))
    check("pourcentage inventé", !Analyst.supported("Après 12 jours, il reste 12 % des inscrits.", by: heardNumbers))
    // Un mot mal reconnu en début de phrase ne devient pas quelqu'un.
    check("faux prénom écarté", !Analyst.addressed("Boran", in: "C'est utile. Boran arrose le jardin.", known: []))
    check("prénom interpellé", Analyst.addressed("Inès", in: "Attends, Inès, je te rappelle.", known: []) && Analyst.addressed("Camille", in: "Camille arrive.", known: ["Camille Durand"]))
    check("doute reconnu", Analyst.doubtful("Je sais pas pour les autres villes") && !Analyst.doubtful("Je sais pas comment t'expliquer"))
    check("avis opposé reconnu", Analyst.opposing("Oui mais je ne suis pas sûre que ce soit la page") && !Analyst.opposing("D'accord pour le 20 janvier"))
    check("avis reformulé", Analyst.opinion("Je pense qu'on doit repeindre la façade") == "on doit repeindre la façade" && Analyst.spoken("Ce qui me surprend, c'est ça") && !Analyst.spoken("La page est trop longue"))
    check("promesse de l'autre", Analyst.promised("Mac : je vous envoie les photos") && !Analyst.promised("Mac : tu peux m'envoyer le devis, j'attends") && !Analyst.promised("Micro : je t'envoie le devis"))
    let rows = [Sentence(text: "Je vais refaire la maquette demain.", start: 1), Sentence(text: "D'accord.", start: 2), Sentence(text: "Oui.", start: 3), Sentence(text: "Et toi tu testes le formulaire de contact.", start: 4)]
    let jobs = RawActions(tasks: [RawTask(title: "Tester le formulaire de contact", when: "demain", line: 4)], people: [])
    check("la date reste à sa tâche", Analyst.actions(jobs, rows, projects: [], date: noon).first?.due == nil)
    check("rubriques vides masquées", Analyst.report([("Décisions", []), ("Constats", ["Un fait."])]) == "**Constats**\n- Un fait.")
    // L'agenda aide seulement si l'échange lui correspond.
    let lunch = Meeting(id: "a", title: "Point budget avec Mathilde", date: noon, names: ["Mathilde Roy"])
    check("rendez-vous reconnu", lunch.fits("Bonjour Mathilde, on regarde les chiffres ?"))
    check("appel improvisé pendant un rendez-vous", !lunch.fits("Salut Nora, je t'appelle pour la livraison."))
    var call = Take(title: "Réunion")
    call.join(lunch, sure: false)
    check("rendez-vous proposé, pas imposé", call.title == "Réunion" && call.maybe == lunch.title)
    call.join(lunch, sure: true)
    check("titre de l'agenda", call.title == lunch.title && call.maybe == nil)
    // Un appel sur le Mac est proposé une fois, jamais pendant une prise.
    let calls = Calls.shared
    calls.observe("WhatsApp", recording: nil)
    check("un essai de micro ne suffit pas", !calls.visible)
    calls.observe("WhatsApp", recording: nil)
    check("appel proposé", calls.visible && calls.app == "WhatsApp" && desk.recording == nil)
    calls.hide()
    calls.observe("WhatsApp", recording: nil)
    check("une seule proposition par appel", !calls.visible)
    for _ in 0..<3 { calls.observe(nil, recording: nil) }
    for _ in 0..<3 { calls.observe("Zoom", recording: UUID()) }
    check("rien pendant une prise", !calls.visible)
    for _ in 0..<3 { calls.observe(nil, recording: nil) }
    check("apps reconnues", Calls.name("net.whatsapp.WhatsApp") == "WhatsApp" && Calls.name("com.google.Chrome.helper") == "Chrome" && Calls.name("com.apple.Music") == nil)
    // Une ancienne prise, sans nature, se relit toujours.
    let old = #"{"id":"5705DEB4-BBA0-4A9C-918C-F131092BF535","created":0,"title":"Ancienne","project":"","audio":"Micro.m4a","transcript":"","summary":"","meeting":true,"markers":[]}"#
    check("ancienne prise lisible", (try? JSONDecoder().decode(Take.self, from: Data(old.utf8)))?.exchange == true)

    check("import sans doublon", Projects.shared.find("Open carte")?.hints == "reseau" && Projects.shared.list.filter { plain($0.name) == "atelier" }.count == 1)
    for name in ["Atelier", "Carte", "Open carte"] { Projects.shared.find(name).map(Projects.shared.remove) }
    if let id = answer.id, let t = Agenda.shared.tasks.first(where: { $0.id == id }) { Agenda.shared.remove(t) }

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
