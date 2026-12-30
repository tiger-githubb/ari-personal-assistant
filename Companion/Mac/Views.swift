import AVFoundation
import EventKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

extension Library {
  func entryRow(_ e: Entry) -> some View {
    let p: Page = e.kind == .person ? .people : e.kind == .mission ? .dot : .ideas
    return Line(
      title: e.title,
      info: e.kind == .mission
        ? e.status + (e.schedule.map { " · " + $0.formatted() } ?? "")
          + (e.log?.last.map { " · " + $0.text } ?? "")
        : [
          e.kind == .idea && e.format != "Autre" ? e.format ?? "" : "", e.space,
          e.body.isEmpty ? e.mentions?.first?.text ?? "" : e.body,
        ].filter { !$0.isEmpty }.joined(separator: "  ·  "),
      symbol: e.kind == .idea ? e.category.icon : p.icon,
      color: e.kind == .mission ? .indigo : e.kind == .idea ? e.category.color : tone(e.space),
      selected: j.page == p && current?.id == e.id
    ) { j.go(p, e.id) }.rowMenu { EntryMenu(e: e) }
  }
  @ViewBuilder var entriesPage: some View {
    if kind == .mission {
      Text("Ce que Dot fait pour toi, tel qu’il le note ici. Son activité complète reste dans ChatGPT.").font(
        .callout
      ).foregroundStyle(.secondary)
      tabs(["Tout", "À lire", "En cours", "Programmé"])
    } else if kind == .idea {
      ScrollView(.horizontal, showsIndicators: false) {
        tabs(["Tout"] + ideaFormats.dropLast().filter { f in j.items(.idea).contains { $0.format == f } })
      }
    }
    Button(kind == .idea ? "Ajouter une idée" : "Ajouter · " + kind.rawValue, systemImage: "plus")
    {
      j.sheet = .entry(Entry(kind: kind))
    }.controlSize(.large)
    let items = visibleEntries
    if items.isEmpty { empty("Rien pour le moment", j.page.icon) }
    ForEach(items) { entryRow($0) }
  }
  func recordRow(_ t: Take) -> some View {
    Line(
      title: t.title,
      info: t.created.formatted(date: .abbreviated, time: .shortened)
        + (t.place.map { "  ·  " + $0 } ?? "") + "  ·  "
        + (desk.recording == t.id
          ? "En cours"
          : desk.jobs.contains(t.id)
            ? "Traitement…"
            : t.transcript.isEmpty
              ? "À transcrire"
              : (t.analysis?.pending.count).map { $0 > 0 ? "\($0) à valider" : "Traité" }
                ?? "Transcription prête"),
      symbol: "waveform", color: tone(t.project)
    ) { j.go(.note, t.id) }.rowMenu { TakeMenu(desk: desk, take: t) }
  }
  @ViewBuilder var audioPage: some View {
    tabs(["Tous", "Réunions", "Notes", "À traiter"])
    HStack {
      Button("Importer", systemImage: "plus") {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio]
        p.allowsMultipleSelection = true
        p.begin { result in if result == .OK { for url in p.urls { desk.importAudio(url) } } }
      }
      Button(nearby.busy ? "Annuler" : "Recevoir de l’iPhone", systemImage: "iphone") {
        if nearby.busy {
          nearby.stop()
        } else {
          nearby.receive { url in
            let n = desk.takes.count
            desk.importAudio(url)
            return desk.takes.count > n
          }
        }
      }
    }.controlSize(.large)
    if !nearby.status.isEmpty { Text(nearby.status).textSelection(.enabled) }
    let filtered = desk.takes.filter { t in
      switch filter {
      case "Réunions": return t.exchange || t.title == "Réunion"
      case "Notes": return !t.exchange && t.title != "Réunion"
      case "À traiter": return t.transcript.isEmpty || desk.jobs.contains(t.id)
      default: return true
      }
    }
    if filtered.isEmpty {
      empty(
        desk.takes.isEmpty
          ? "Enregistre ou importe ta première note" : "Aucune prise dans cette catégorie", "mic")
    }
    ForEach(filtered) { recordRow($0) }
  }
  var events: [EKEvent] {
    a.upcoming.filter {
      $0.startDate < (Calendar.current.dateInterval(of: .day, for: j.day)?.end ?? j.day)
        && $0.endDate > Calendar.current.startOfDay(for: j.day)
    }
  }
  @ViewBuilder var calendarPage: some View {
    Panel {
      HStack {
        Text(j.day, format: .dateTime.weekday(.wide).day().month(.wide)).font(.headline)
        Spacer()
        Button("Aujourd’hui") { j.day = now }.controlSize(.small)
        ControlGroup {
          Button("Semaine précédente", systemImage: "chevron.left") { moveDay(-7) }.disabled(
            !canMove(-7))
          Button("Semaine suivante", systemImage: "chevron.right") { moveDay(7) }.disabled(
            !canMove(7))
        }.labelStyle(.iconOnly).fixedSize()
      }.padding(12)
      Divider()
      HStack(spacing: 4) {
        ForEach(0..<7, id: \.self) { i in
          let c = Calendar.current
          let d =
            c.date(
              byAdding: .day, value: i - (c.component(.weekday, from: j.day) + 5) % 7, to: j.day)
            ?? j.day
          let selected = same(d, j.day)
          Button {
            j.day = d
          } label: {
            VStack(spacing: 6) {
              Text(d, format: .dateTime.weekday(.abbreviated)).font(.caption)
              Text(d, format: .dateTime.day()).font(
                .system(size: 17, weight: .semibold, design: .rounded))
              Circle().fill(same(d, now) ? (selected ? Color.white : brand) : .clear).frame(
                width: 4, height: 4)
            }.foregroundStyle(selected ? Color.white : Color.primary).frame(maxWidth: .infinity)
              .padding(.top, 9).padding(.bottom, 5).background(
                selected ? brand : .clear, in: corner
              ).contentShape(Rectangle())
          }.buttonStyle(.plain).disabled(!allowed(d)).accessibilityAddTraits(
            selected ? .isSelected : [])
        }
      }.padding(7)
    }
    if !a.enabled {
      Button("Connecter Calendrier", systemImage: "calendar") { Task { await a.connect() } }
    }
    ForEach(events.filter { $0.isAllDay }, id: \.self) { eventRow($0) }
    let t = sorted.filter { $0.pending && same($0.due, j.day) }
    let timed = events.filter { !$0.isAllDay }
    let apple = a.apple.filter { same($0.dueDateComponents?.date ?? .distantFuture, j.day) }
    let anytime = t.filter { $0.allDay == true }
    list(anytime)
    let times = Set(
      t.filter { $0.allDay != true }.map(\.due) + timed.compactMap { $0.startDate }
        + apple.compactMap { $0.dueDateComponents?.date })
    ForEach(times.sorted(), id: \.self) { d in
      HStack(alignment: .top) {
        Text(shortTime(d)).monospacedDigit().foregroundStyle(.secondary).padding(.top, 13)
        VStack {
          ForEach(timed.filter { $0.startDate == d }, id: \.self) { eventRow($0) }
          ForEach(t.filter { $0.due == d && $0.allDay != true }) { taskRow($0) }
          ForEach(apple.filter { $0.dueDateComponents?.date == d }, id: \.calendarItemIdentifier) {
            appleRow($0)
          }
        }
      }
    }
    if times.isEmpty && events.isEmpty && anytime.isEmpty { empty("Aucun engagement prévu", "calendar") }
    Button("Ajouter à cette journée", systemImage: "plus") { j.newTask(at: j.day) }
  }
  func allowed(_ d: Date) -> Bool {
    let c = Calendar.current
    return (-30...89).contains(
      c.dateComponents([.day], from: c.startOfDay(for: now), to: c.startOfDay(for: d)).day ?? 0)
  }
  func weekTarget(_ n: Int) -> Date {
    let c = Calendar.current
    let target = c.date(byAdding: .day, value: n, to: j.day) ?? j.day
    return allowed(target)
      ? target : c.date(byAdding: .day, value: n < 0 ? -30 : 89, to: now) ?? now
  }
  func canMove(_ n: Int) -> Bool { !same(weekTarget(n), j.day) }
  func moveDay(_ n: Int) { j.day = weekTarget(n) }
  @ViewBuilder func appointment(_ e: EKEvent) -> some View {
    VStack(alignment: .leading, spacing: 13) {
      Text(e.startDate, format: .dateTime.day().month(.wide).hour().minute()).foregroundStyle(
        .secondary)
      Text(e.title ?? "Réunion").font(.title3.bold())
      if let url = e.callURL {
        Button("Rejoindre", systemImage: "video") { NSWorkspace.shared.open(url) }.primaryAction()
          .help(url.absoluteString)
      }
      if let people = e.attendees?.compactMap({ $0.name }), !people.isEmpty {
        Text(people.joined(separator: ", ")).font(.callout)
      }
      Button("Préparer", systemImage: "person.text.rectangle") { j.prepare(Meeting(e)) }
    }.card(.blue.opacity(0.095))
  }
  @ViewBuilder var inspector: some View {
    switch j.page {
    case .today:
      HStack {
        Text("Agenda").font(.system(size: 20, weight: .semibold))
        Spacer()
        ForEach([-7, 7], id: \.self) { n in
          Button(
            n < 0 ? "Semaine précédente" : "Semaine suivante",
            systemImage: n < 0 ? "chevron.left" : "chevron.right"
          ) { week = Calendar.current.date(byAdding: .day, value: n, to: week) ?? now }
          .labelStyle(.iconOnly).buttonStyle(.plain).disabled(
            n < 0
              ? week.timeIntervalSince(now) < (-20 * 86400)
              : week.timeIntervalSince(now) > 80 * 86400)
        }
      }
      HStack(spacing: 0) {
        ForEach(0..<7, id: \.self) { i in
          let c = Calendar.current
          let d =
            c.date(byAdding: .day, value: i - (c.component(.weekday, from: week) + 5) % 7, to: week)
            ?? week
          Button {
            j.go(.calendar)
            j.day = d
          } label: {
            VStack(spacing: 9) {
              Text(d, format: .dateTime.weekday(.narrow)).font(.callout).foregroundStyle(.secondary)
              Text(d, format: .dateTime.day()).fontWeight(.semibold).frame(width: 31, height: 31)
                .foregroundStyle(same(d, now) ? Color.white : .primary).background(
                  same(d, now) ? brand : .clear, in: Circle())
              Circle().fill(a.upcoming.contains { same($0.startDate, d) } ? brand : .clear).frame(
                width: 4, height: 4)
            }.frame(maxWidth: .infinity)
          }.buttonStyle(.plain).help(d.formatted(date: .complete, time: .omitted))
        }
      }.padding(.vertical, 8)
      if let e = a.upcoming.first(where: { $0.endDate > now && !$0.isAllDay }) {
        Text("Prochain rendez-vous").foregroundStyle(.secondary)
        appointment(e)
      } else {
        Button(a.enabled ? "Consulter l’agenda" : "Connecter Calendrier") {
          if a.enabled { j.go(.calendar) } else { Task { await a.connect() } }
        }
      }
      Divider()
      Text("À retrouver").sectionTitle()
      if let i = j.items(.idea).first {
        entryRow(i).card(brand.opacity(0.08))
      } else {
        Button("Capturer une idée", systemImage: "lightbulb") {
          j.sheet = .entry(Entry(kind: .idea))
        }
      }
    case .calendar:
      Text("Détails").sectionTitle()
      if let e = events.first(where: { $0.startDate == chosen }) ?? events.first {
        appointment(e)
      } else {
        Panel {
          Setting("Rendez-vous", "calendar") { Text("0").foregroundStyle(.secondary) }
          Divider().padding(.leading, 43)
          Setting("Tâches", "checklist") {
            Text(String(sorted.filter { $0.pending && same($0.due, j.day) }.count)).foregroundStyle(
              .secondary)
          }
        }
        if !a.enabled {
          Text("Connecte Calendrier pour afficher tes rendez-vous.").font(.callout).foregroundStyle(
            .secondary)
        }
      }
      if !a.calendars.isEmpty {
        Text("Calendriers").sectionTitle()
        calendarChoices
      }
    case .audio:
      Text("Aperçu").sectionTitle()
      if let t = item {
        recordRow(t)
        if t.id != desk.recording { Player(desk: desk, take: t).id(t.id) }
        Text(String(t.summary.prefix(350)).replacingOccurrences(of: "**", with: "")).lineSpacing(4)
          .foregroundStyle(.secondary)
      }
    case .note:
      if let t = item { TakePanel(t: t).id(t.id) }
    case .settings: preferencesSide
    case .search, .space:
      Text("Personnes").sectionTitle()
      ForEach(people) { entryRow($0) }
    default:
      if let e = current {
        Text(e.label).foregroundStyle(brand)
        Text(e.title).font(.title2.bold())
        if !e.space.isEmpty { Text(e.space).foregroundStyle(.secondary) }
        if e.kind == .mission {
          Text(e.status)
          if let d = e.schedule { Text(d, format: .dateTime.day().month().hour().minute()) }
        }
        if !e.body.isEmpty { Text(e.body).textSelection(.enabled) }
        if !e.excerpt.isEmpty { Text(e.excerpt).textSelection(.enabled).card(brand.opacity(0.08)) }
        if !e.result.isEmpty { Text(e.result).textSelection(.enabled).card() }
        if e.kind == .mission { MissionLog(e: e) }
        if let t = desk.takes.first(where: { $0.id == e.source }) {
          recordRow(t)
          if let s = e.start {
            Button("Réécouter à " + stamp(s)) {
              desk.play(t, from: Double(s))
              j.go(.note, t.id)
            }
          }
        }
        if e.kind == .person {
          if let facts = e.mentions, !facts.isEmpty {
            Text("Ce que je sais").sectionTitle()
            ForEach(facts, id: \.self) { m in
              VStack(alignment: .leading, spacing: 4) {
                Text(m.text.isEmpty ? "Mentionné" : m.text).textSelection(.enabled)
                if let t = desk.takes.first(where: { $0.id == m.take }) {
                  Button(
                    m.date.formatted(date: .abbreviated, time: .omitted) + " · " + t.title
                  ) { j.go(.note, t.id) }.buttonStyle(.plain).font(.caption).foregroundStyle(
                    .secondary)
                } else {
                  Text(m.date, format: .dateTime.day().month().year()).font(.caption)
                    .foregroundStyle(.secondary)
                }
              }.card()
            }
          }
          let heard = Set((e.mentions ?? []).compactMap(\.take))
          Text("Échanges").sectionTitle()
          ForEach(desk.takes.filter { $0.people?.contains(e.id) == true || heard.contains($0.id) }) {
            recordRow($0)
          }
          Text("Engagements").sectionTitle()
          list(j.commitments(e), narrow: true)
        } else {
          Button("Créer une tâche", systemImage: "plus") { j.from(e) }.primaryAction()
          Button("Préparer pour Dot", systemImage: "square.and.arrow.up") { j.sheet = .share(e) }
        }
        Button("Modifier") { j.sheet = .entry(e) }
      } else {
        empty("Aucune sélection", j.page.icon)
      }
    }
  }
}

extension Library {
  @ViewBuilder var calendarChoices: some View {
    if !a.calendars.isEmpty {
      Panel {
        ForEach(a.calendars, id: \.calendarIdentifier) { cal in
          SwitchRow(
            cal.title + " · " + cal.source.title, "calendar",
            Binding(
              get: { !a.excluded.contains(cal.calendarIdentifier) },
              set: { v in
                a.excluded.removeAll { $0 == cal.calendarIdentifier }
                if !v { a.excluded.append(cal.calendarIdentifier) }
                a.sync()
              }))
        }
      }
    } else {
      Text("Aucun calendrier disponible").foregroundStyle(.secondary)
    }
  }
  @ViewBuilder var settingsPage: some View {
    tabs(["Général", "Dictionnaire", "Audio", "Agendas", "Mémoire et accès"])
    if filter == "Dictionnaire" { LexiconPage() } else { Preferences(filter: filter) }
    if filter == "Agendas" { calendarChoices }
  }
  @ViewBuilder var preferencesSide: some View {
    Text("Connexions").sectionTitle()
    Panel {
      SwitchRow(
        "Calendrier", "calendar",
        Binding(
          get: { a.enabled },
          set: { v in
            if v {
              Task { await a.connect() }
            } else {
              a.enabled = false
              a.sync()
            }
          }))
      Divider().padding(.leading, 43)
      SwitchRow(
        "Rappels", "checklist",
        Binding(
          get: { a.reminders },
          set: { v in
            if v {
              Task { await a.enableReminders() }
            } else {
              a.reminders = false
              a.sync()
            }
          }))
    }
    VStack(alignment: .leading, spacing: 7) {
      if a.enabled {
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess {
          Label("Agendas actifs · \(a.activeCount)/\(a.calendars.count)", systemImage: "calendar")
          Label("Événements chargés · \(a.upcoming.count)", systemImage: "clock")
        } else {
          Text("Accès au calendrier à rétablir")
        }
      }
      if a.reminders {
        if EKEventStore.authorizationStatus(for: .reminder) != .fullAccess {
          Text("Accès aux rappels à rétablir")
        } else if a.remindersLoaded {
          Label("Rappels ouverts · \(a.apple.count)", systemImage: "checklist")
        } else {
          Text("Chargement des rappels…")
        }
      }
      Text("Lecture seule dans Ari").font(.caption)
      Button("Actualiser", systemImage: "arrow.clockwise") { a.sync() }.buttonStyle(.plain)
        .foregroundStyle(brand)
    }.font(.callout).foregroundStyle(.secondary)
    Text("Centre de contrôle").sectionTitle()
    Panel {
      VStack(alignment: .leading, spacing: 10) {
        Label("Enregistrer avec Ari", systemImage: "waveform.circle").font(.headline)
        Text("Dans Modifier les commandes, choisis Raccourcis, puis « Mémo — Enregistrer ».").font(
          .callout
        ).foregroundStyle(.secondary).lineSpacing(3)
        Button("Ouvrir Raccourcis", systemImage: "arrow.up.right.square") {
          NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Shortcuts.app"))
        }
      }.padding(14)
      Divider()
      Button("Vérifier la commande native", systemImage: "checkmark.circle") {
        Task { await desk.checkControl() }
      }.buttonStyle(.plain).padding(14)
    }
    Text("Clavier").sectionTitle()
    Panel {
      ForEach(["Enregistrer", "Nouvelle tâche", "Rechercher", "Afficher Ari"], id: \.self) {
        name in
        HStack {
          Text(name)
          Spacer()
          Text(
            "⌘ " + (["Enregistrer": "R", "Nouvelle tâche": "N", "Rechercher": "K"][name] ?? "0")
          ).font(.system(.caption, design: .monospaced)).padding(5).background(
            subtle, in: RoundedRectangle(cornerRadius: 5))
        }.padding(.horizontal, 13).padding(.vertical, 6)
      }
    }.padding(.vertical, 3)
    Button("Afficher les données") { NSWorkspace.shared.open(root) }
  }
}
struct Preferences: View {
  @ObservedObject var desk = Desk.shared
  let filter: String
  @AppStorage("meeting") var meeting = false
  @AppStorage("callOffer") var callOffer = true
  @AppStorage("appearance") var appearance = 0
  @AppStorage("language") var language = "fr-FR"
  @AppStorage("advance") var advance = 5
  @AppStorage("motion") var motion = false
  @AppStorage("singleBell") var single = false
  @AppStorage("deferWork") var deferWork = true
  @AppStorage("showIcon") var showIcon = true
  @AppStorage("brainAuto") var brainAuto = true
  @AppStorage("place") var place = false
  @AppStorage("hotkey") var hotkey = 1
  @AppStorage("morningHour") var morningHour = -1
  @AppStorage("eveningHour") var eveningHour = -1
  @State private var preparingAudio = false
  @State var login = SMAppService.mainApp.status == .enabled
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      switch filter {
      case "Audio":
        Text("Enregistrement").sectionTitle()
        Panel {
          Setting("Microphone", "mic") { MicrophonePicker().frame(maxWidth: 210) }
          Divider().padding(.leading, 43)
          SwitchRow("Inclure le son du Mac", "desktopcomputer", $meeting)
          Divider().padding(.leading, 43)
          SwitchRow("Proposer d’enregistrer les appels", "phone", $callOffer)
          Divider().padding(.leading, 43)
          Setting("Audio système", "speaker.wave.2") {
            Button(preparingAudio ? "En cours…" : "Vérifier l’accès") {
              preparingAudio = true
              Task {
                defer { preparingAudio = false }
                do {
                  try await SystemTrack.prepareAccess()
                  desk.notice = "Entrée audio du Mac ouverte puis refermée. Aucun fichier créé."
                } catch { desk.notice = error.localizedDescription }
              }
            }
          }
        }.disabled(desk.pending || desk.recording != nil || preparingAudio)
        Text("Transcription locale").sectionTitle()
        Panel {
          Setting("Langue", "globe") {
            Picker("Langue", selection: $language) {
              Text("Français").tag("fr-FR")
              Text("Anglais").tag("en-US")
            }.fixedSize()
          }
          Divider().padding(.leading, 43)
          SwitchRow("Attendre si le Mac est occupé", "cpu", $deferWork)
        }
        Text(
          "Les pistes originales sont conservées. Les ressources vocales peuvent nécessiter une première connexion."
        ).foregroundStyle(.secondary)
      case "Agendas":
        Text("Alarmes de réunion").sectionTitle()
        Panel {
          Setting("Prévenir", "bell") {
            Picker("Prévenir", selection: $advance) {
              ForEach([-1, 0, 5, 10, 15, 30], id: \.self) { v in
                Text(v < 0 ? "Jamais" : v == 0 ? "Au début" : "\(v) min avant").tag(v)
              }
            }
            .fixedSize()
          }
          Divider().padding(.leading, 43)
          SwitchRow(
            "Sonnerie en boucle", "repeat", Binding(get: { !single }, set: { single = !$0 }))
        }
        Text("Le Mac doit être éveillé, Ari ouvert et le son activé.").foregroundStyle(.secondary)
        Text("Calendriers affichés").sectionTitle()
      case "Mémoire et accès":
        Text("Mémoire").sectionTitle()
        Panel {
          SwitchRow("Transmettre les prises à The Brain", "brain", $brainAuto).disabled(!Memory.installed)
          Divider().padding(.leading, 43)
          SwitchRow("Noter le lieu des prises", "location", $place).onChange(of: place) {
            if place { Whereabouts.shared.ask() }
          }
        }
        Text(
          (Memory.installed
            ? "The Brain analyse les transcriptions la nuit, sur ce Mac."
            : "Le moteur The Brain n’est pas installé. Ari fonctionne sans lui.")
            + " Pour nommer un lieu, la position est envoyée au service Plans d’Apple."
        ).foregroundStyle(.secondary)
        PilotSettings()
        Text("Confidentialité").sectionTitle()
        Panel {
          Text(
            "Les enregistrements, transcriptions et analyses restent sur ce Mac. Aucune empreinte vocale n’est créée."
          ).lineSpacing(4).padding(16)
          Divider()
          Button("Confidentialité et sécurité") {
            if let u = URL(
              string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
            {
              NSWorkspace.shared.open(u)
            }
          }.padding(16)
        }
      default:
        Text("Au démarrage").sectionTitle()
        Panel {
          SwitchRow(
            "Ouvrir Ari à la connexion", "power",
            Binding(
              get: { login },
              set: { v in
                do {
                  if v {
                    try SMAppService.mainApp.register()
                  } else {
                    try SMAppService.mainApp.unregister()
                  }
                } catch { Desk.shared.notice = error.localizedDescription }
                login = SMAppService.mainApp.status == .enabled
              }))
          Divider().padding(.leading, 43)
          SwitchRow("Icône dans la barre des menus", "menubar.rectangle", $showIcon).onChange(
            of: showIcon
          ) {
            Desk.shared.setIcon(showIcon)
          }
        }
        Text("Au quotidien").sectionTitle()
        Panel {
          Setting("Ajout rapide partout", "keyboard") {
            Picker("Ajout rapide partout", selection: $hotkey) {
              ForEach(HotKey.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
            }.fixedSize()
          }.onChange(of: hotkey) { Shortcut.shared.apply() }
          Divider().padding(.leading, 43)
          Setting("Rappel du point du matin", "sun.horizon") {
            Picker("Rappel du point du matin", selection: $morningHour) {
              Text("Jamais").tag(-1)
              ForEach(6..<12, id: \.self) { Text("\($0) h").tag($0) }
            }.fixedSize()
          }.onChange(of: morningHour) { Task { await BriefReminder.apply() } }
          Divider().padding(.leading, 43)
          Setting("Rappel du point du soir", "moon.stars") {
            Picker("Rappel du point du soir", selection: $eveningHour) {
              Text("Jamais").tag(-1)
              ForEach(17..<23, id: \.self) { Text("\($0) h").tag($0) }
            }.fixedSize()
          }.onChange(of: eveningHour) { Task { await BriefReminder.apply() } }
        }
        Text("Apparence").sectionTitle()
        Panel {
          Setting("Thème", "circle.lefthalf.filled") {
            Picker("Thème", selection: $appearance) {
              Text("Système").tag(0)
              Text("Clair").tag(1)
              Text("Sombre").tag(2)
            }.pickerStyle(.segmented).fixedSize()
          }
          Divider().padding(.leading, 43)
          SwitchRow("Réduire les animations", "figure.walk", $motion)
        }
      }
    }.toggleStyle(.switch)
  }
}
struct TakePanel: View {
  var t: Take
  @ObservedObject var j = Journal.shared
  @ObservedObject var desk = Desk.shared
  @State private var analyzing = false
  var body: some View {
    Text("À retenir").sectionTitle()
    if desk.recording == t.id {
      Label("Capture locale", systemImage: "lock")
      ForEach(t.markers.indices, id: \.self) { i in
        Label(stamp(t.markers[i]), systemImage: "bookmark")
      }
    } else {
      let saved = j.entries.filter { $0.source == t.id && $0.kind == .idea }
      ForEach(saved) { e in
        Button {
          j.sheet = .entry(e)
        } label: {
          Label(e.title, systemImage: e.category.icon).lineLimit(2).frame(
            maxWidth: .infinity, alignment: .leading
          ).card()
        }.buttonStyle(.plain)
      }
      if let analysis = t.analysis, !analysis.pending.isEmpty {
        ReviewCard(take: t)
      } else if t.analysis?.failed == true {
        Text("L’analyse n’a pas abouti. Vérifie qu’Apple Intelligence est activé.").font(.callout)
          .foregroundStyle(.secondary)
      } else if t.analysis != nil && saved.isEmpty {
        Text("Rien à valider.").foregroundStyle(.secondary)
      }
      if !t.transcript.isEmpty && !desk.jobs.contains(t.id) {
        Button(
          analyzing ? "Analyse…" : t.analysis == nil ? "Trouver les tâches et idées" : "Analyser à nouveau",
          systemImage: "sparkles"
        ) {
          analyzing = true
          Task {
            await desk.analyze(t.id)
            analyzing = false
          }
        }.disabled(analyzing)
      }
      Button("Ajouter un passage", systemImage: "bookmark") {
        j.sheet = .entry(Entry(kind: .idea, space: t.project, source: t.id, highlight: .fact))
      }
    }
    Divider()
    Text("Participants").sectionTitle()
    let present = j.items(.person).filter { t.people?.contains($0.id) == true }
    ForEach(present) { p in
      HStack {
        Button(p.title, systemImage: "person.crop.circle") { j.go(.people, p.id) }.buttonStyle(.plain)
        Spacer()
        Button("Retirer " + p.title, systemImage: "xmark") {
          desk.update(t.id) { $0.people?.removeAll { $0 == p.id } }
        }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
      }
    }
    Menu("Ajouter un participant") {
      ForEach(j.items(.person).filter { p in !present.contains { $0.id == p.id } }) { p in
        Button(p.title) { desk.update(t.id) { $0.people = ($0.people ?? []) + [p.id] } }
      }
      Divider()
      Button("Nouvelle personne…") { j.sheet = .entry(Entry(kind: .person, space: t.project)) }
    }.fixedSize()
  }
}
struct LiveCapture: View {
  @ObservedObject var d: Desk
  var body: some View {
    VStack(spacing: 32) {
      Label(d.capturePaused ? "En pause" : "Enregistrement en cours", systemImage: "record.circle")
        .foregroundStyle(.red)
      TimelineView(.periodic(from: .now, by: 0.15)) { _ in
        Text(stamp(d.elapsed)).font(.system(size: 54, weight: .semibold)).monospacedDigit()
        ProgressView(value: d.level).tint(brand).frame(maxWidth: 420)
      }
      HStack {
        Button(d.capturePaused ? "Reprendre" : "Pause") { d.pauseCapture() }
        Button("Arrêter") { d.toggle() }.buttonStyle(.borderedProminent).tint(.red)
        Button("Marquer") { d.mark() }
        Button("Supprimer", role: .destructive) { d.abandon() }.help("Arrêter et mettre à la corbeille")
      }.controlSize(.large).disabled(d.pending)
      Text("Sauvegarde sur ce Mac").foregroundStyle(.secondary)
    }.frame(maxWidth: .infinity).padding(.top, 75)
  }
}
struct Quick: View {
  @ObservedObject var desk: Desk
  @ObservedObject var a = Agenda.shared
  var close: () -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      HStack {
        Text("Aujourd’hui").font(.title2.bold())
        Spacer()
        Button("Ouvrir Ari", systemImage: "arrow.up.right.square") {
          close()
          desk.show()
        }.labelStyle(.iconOnly).buttonStyle(.plain).help("Ouvrir Ari")
      }
      Button(desk.recording == nil ? "Enregistrer" : "Arrêter", systemImage: "waveform") {
        close()
        desk.toggle()
      }.primaryAction()
      QuickAdd()
      Panel {
        Button("Capturer une idée", systemImage: "lightbulb") {
          close()
          desk.show()
          Journal.shared.sheet = .entry(Entry(kind: .idea))
        }.padding(12)
      }.buttonStyle(.plain)
      if a.tasks.contains(where: { $0.pending }) || !a.upcoming.isEmpty {
        Text("À venir").font(.headline).foregroundStyle(.secondary)
      }
      ForEach(a.tasks.filter(\.pending).sorted { $0.due < $1.due }.prefix(3)) { r in
        Button(r.name, systemImage: "circle") {
          close()
          desk.show()
          Journal.shared.sheet = .task(r)
        }.buttonStyle(.plain)
      }
      ForEach(a.upcoming.filter { $0.endDate > Date() }.prefix(2), id: \.self) { e in
        Button(shortTime(e.startDate) + "  " + (e.title ?? "Réunion")) {
          close()
          Journal.shared.go(.calendar)
          Journal.shared.day = e.startDate
          desk.show()
        }.buttonStyle(.plain)
      }

    }.lineLimit(2).frame(width: 290, alignment: .leading).padding(22).tint(brand)
  }
}
struct Panel<Content: View>: View {
  @ViewBuilder var content: Content
  var body: some View {
    VStack(alignment: .leading, spacing: 0) { content }
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.primary.opacity(0.026), in: corner)
      .overlay(corner.strokeBorder(Color.primary.opacity(0.09)))
  }
}
struct Setting<Control: View>: View {
  let title: String
  let icon: String
  let control: Control
  init(_ title: String, _ icon: String, @ViewBuilder control: () -> Control) {
    self.title = title
    self.icon = icon
    self.control = control()
  }
  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: icon).foregroundStyle(.secondary).frame(width: 19).accessibilityHidden(true)
      Text(title).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
      Spacer(minLength: 0)
      control.labelsHidden().toggleStyle(.switch).accessibilityLabel(title)
    }.padding(.horizontal, 14).padding(.vertical, 10).frame(minHeight: 46)
  }
}
struct SwitchRow: View {
  let title: String
  let icon: String
  @Binding var value: Bool
  init(_ title: String, _ icon: String, _ value: Binding<Bool>) {
    self.title = title
    self.icon = icon
    _value = value
  }
  var body: some View { Setting(title, icon) { Toggle(title, isOn: $value).fixedSize() } }
}
struct MicrophonePicker: View {
  @AppStorage("inputUID") var uid = ""
  @State private var devices = [AVCaptureDevice]()
  func refresh() {
    devices = AVCaptureDevice.DiscoverySession(
      deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified
    ).devices.filter { $0.hasMediaType(.audio) }
  }
  var body: some View {
    Picker("Microphone", selection: $uid) {
      Text("Par défaut du Mac").tag("")
      ForEach(devices, id: \.uniqueID) { d in Text(d.localizedName).tag(d.uniqueID) }
      if !uid.isEmpty && !devices.contains(where: { $0.uniqueID == uid }) {
        Text("Micro déconnecté").tag(uid)
      }
    }.onAppear { refresh() }
      .onReceive(
        NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)
      ) { _ in refresh() }
      .onReceive(
        NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)
      ) { _ in refresh() }
  }
}
