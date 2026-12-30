import EventKit
import SwiftUI
import UserNotifications

// MARK: - Bilan du matin et du soir

enum DayPoint: String, Identifiable {
  case morning, evening
  var id: String { rawValue }
  /// Le point utile à cette heure-ci, sinon rien.
  static func now(_ date: Date = Date()) -> DayPoint? {
    let hour = Calendar.current.component(.hour, from: date)
    return hour < 5 ? .evening : hour < 14 ? .morning : hour >= 17 ? .evening : nil
  }
  var title: String { self == .morning ? "Le point du matin" : "Le point du soir" }
  var icon: String { self == .morning ? "sun.horizon" : "moon.stars" }
  private var key: String { "brief." + rawValue }
  static func stamp(_ date: Date = Date()) -> String {
    date.formatted(.iso8601.year().month().day())
  }
  var isDone: Bool { UserDefaults.standard.string(forKey: key) == Self.stamp() }
  func finish() { UserDefaults.standard.set(Self.stamp(), forKey: key) }
}

/// Ce que contient la journée, calculé sans IA : aucun chiffre ne peut être inventé.
@MainActor struct DayFacts {
  let late: [Reminder]
  let today: [Reminder]
  let done: [Reminder]
  let tomorrow: [Reminder]
  let undated: [Reminder]
  let meetings: [EKEvent]
  let tomorrowMeetings: [EKEvent]
  let review: Int
  init(now: Date = Date()) {
    let c = Calendar.current
    let a = Agenda.shared
    let next = c.date(byAdding: .day, value: 1, to: now) ?? now
    let open = a.tasks.filter(\.pending).sorted {
      ($0.priority == true ? 0 : 1, $0.due) < ($1.priority == true ? 0 : 1, $1.due)
    }
    let dated = open.filter { $0.noDate != true }
    late = dated.filter { $0.due < now && !same($0.due, now) }
    today = dated.filter { same($0.due, now) }
    tomorrow = dated.filter { same($0.due, next) }
    undated = open.filter { $0.noDate == true }
    done = a.tasks.filter { $0.done && same($0.finished ?? $0.due, now) }
    meetings = a.upcoming.filter { same($0.startDate, now) && !$0.isAllDay }
    tomorrowMeetings = a.upcoming.filter { same($0.startDate, next) && !$0.isAllDay }
    review = Desk.shared.takes.reduce(0) { $0 + ($1.analysis?.pending.count ?? 0) }
  }
  static func count(_ n: Int, _ one: String, _ many: String) -> String {
    n == 0 ? "" : "\(n) " + (n > 1 ? many : one)
  }
  func sentence(_ moment: DayPoint, now: Date = Date()) -> String {
    if moment == .morning {
      let parts = [
        Self.count(today.count, "tâche aujourd’hui", "tâches aujourd’hui"),
        Self.count(late.count, "en retard", "en retard"),
        Self.count(meetings.count, "rendez-vous", "rendez-vous"),
      ].filter { !$0.isEmpty }
      let next = meetings.first { $0.startDate > now }.map {
        " Prochain : \($0.title ?? "rendez-vous") à \(shortTime($0.startDate))."
      }
      return (parts.isEmpty ? "Rien de prévu pour l’instant." : parts.joined(separator: ", ") + ".")
        + (next ?? "")
    }
    let left = today.count + late.count
    let first =
      done.isEmpty
      ? "" : Self.count(done.count, "tâche terminée", "tâches terminées") + ". "
    return first
      + (left == 0
        ? "Rien ne reste en suspens."
        : Self.count(left, "tâche reste à décider.", "tâches restent à décider."))
  }
}

struct BriefCard: View {
  let moment: DayPoint
  @ObservedObject var a = Agenda.shared
  @ObservedObject var j = Journal.shared
  var body: some View {
    Button {
      j.sheet = .brief(moment)
    } label: {
      HStack(spacing: 14) {
        Image(systemName: moment.icon).font(.system(size: 20)).foregroundStyle(brand)
        VStack(alignment: .leading, spacing: 4) {
          Text(moment.title).font(.headline)
          Text(DayFacts().sentence(moment)).foregroundStyle(.secondary).fixedSize(
            horizontal: false, vertical: true)
        }
        Spacer()
        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
      }.contentShape(Rectangle()).card(brand.opacity(0.09))
    }.buttonStyle(.plain)
  }
}

struct BriefSheet: View {
  let moment: DayPoint
  @ObservedObject var a = Agenda.shared
  @ObservedObject var j = Journal.shared
  @ObservedObject var desk = Desk.shared
  @AppStorage("morningHour") private var morning = -1
  @AppStorage("eveningHour") private var evening = -1
  @Environment(\.dismiss) private var dismiss
  private var next: Date { Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date() }
  private var name: String {
    let first = j.myName?.split(separator: " ").first.map(String.init) ?? ""
    return plain(first) == "moi" || first.isEmpty ? "" : " " + first
  }
  var body: some View {
    let day = DayFacts()
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 6) {
        Text((moment == .morning ? "Bonjour" : "Bonsoir") + name).font(.title.bold())
        Text(day.sentence(moment)).foregroundStyle(.secondary)
      }.padding(24)
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if moment == .morning { sunrise(day) } else { sunset(day) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(
          .bottom, 20)
      }.frame(minHeight: 220, maxHeight: 470)
      Divider()
      HStack {
        let hour = moment == .morning ? $morning : $evening
        if hour.wrappedValue < 0 {
          Button(
            moment == .morning ? "Me le rappeler chaque matin" : "Me le rappeler chaque soir",
            systemImage: "bell"
          ) {
            hour.wrappedValue = moment == .morning ? 8 : 18
            Task { await BriefReminder.apply() }
          }.buttonStyle(.plain).foregroundStyle(brand)
        } else {
          Label("Rappel à \(hour.wrappedValue) h", systemImage: "bell.fill").foregroundStyle(
            .secondary)
        }
        Spacer()
        Button("Plus tard") { dismiss() }.keyboardShortcut(.cancelAction)
        Button(moment == .morning ? "C’est parti" : "Journée bouclée") {
          moment.finish()
          j.objectWillChange.send()
          dismiss()
        }.primaryAction().keyboardShortcut(.defaultAction)
      }.padding(20)
    }.frame(width: 600).overlay(alignment: .bottom) { ToastView().padding(.bottom, 56) }
  }
  @ViewBuilder private func sunrise(_ day: DayFacts) -> some View {
    if !day.late.isEmpty {
      heading("Resté en suspens", "On les fait aujourd’hui, ou on les déplace ?")
      ForEach(day.late) { decide($0, today: true) }
    }
    if !day.today.isEmpty {
      heading("À faire aujourd’hui", nil)
      ForEach(day.today) { decide($0, today: false) }
    }
    if !day.meetings.isEmpty {
      heading("Tes rendez-vous", nil)
      ForEach(day.meetings, id: \.self) { MeetingLine(event: $0) }
    }
    if day.today.isEmpty && !day.undated.isEmpty {
      heading("Tu pourrais avancer sur", nil)
      ForEach(day.undated.prefix(3)) { decide($0, today: true) }
    }
    waiting(day)
    QuickAdd(day: Date())
  }
  @ViewBuilder private func sunset(_ day: DayFacts) -> some View {
    let left = day.late + day.today
    if !left.isEmpty {
      heading("Pas encore fait", "Une décision par tâche, et l’esprit est libre.")
      ForEach(left) { decide($0, today: false) }
    }
    if !day.done.isEmpty {
      heading("Fait aujourd’hui", nil)
      ForEach(day.done) { r in
        Label(r.name, systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
          .symbolRenderingMode(.multicolor)
      }
    }
    waiting(day)
    if !day.tomorrow.isEmpty || !day.tomorrowMeetings.isEmpty {
      heading("Demain", nil)
      ForEach(day.tomorrowMeetings, id: \.self) { MeetingLine(event: $0) }
      ForEach(day.tomorrow) { r in
        HStack {
          Label(r.name, systemImage: "circle")
          Spacer()
          if r.allDay != true { Text(shortTime(r.due)).foregroundStyle(.secondary) }
        }
      }
    }
    QuickAdd(day: next)
  }
  @ViewBuilder private func waiting(_ day: DayFacts) -> some View {
    if day.review > 0 {
      Button {
        dismiss()
        j.go(.today)
      } label: {
        Label(
          DayFacts.count(day.review, "proposition à valider", "propositions à valider"),
          systemImage: "sparkles")
      }.buttonStyle(.plain).foregroundStyle(brand).padding(.top, 6)
    }
  }
  private func heading(_ s: String, _ info: String?) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(s).font(.headline)
      if let info { Text(info).font(.callout).foregroundStyle(.secondary) }
    }.padding(.top, 10)
  }
  private func decide(_ r: Reminder, today: Bool) -> some View {
    HStack(spacing: 8) {
      Button {
        a.finish(r)
      } label: {
        Image(systemName: "circle").font(.system(size: 18)).foregroundStyle(.secondary)
      }.buttonStyle(.plain).accessibilityLabel("Terminer " + r.name).help("C’est fait")
      Text(r.name).lineLimit(2)
      if r.priority == true { Image(systemName: "flag.fill").foregroundStyle(.red) }
      Spacer()
      if today { Button("Aujourd’hui") { move(r, Date()) } }
      Button("Demain") { move(r, next) }
      DateChip(value: r.noDate == true ? nil : r.due, timed: r.allDay != true) { date, timed in
        var t = r
        t.plan(date, timed)
        a.put(t)
      }
    }.controlSize(.small).padding(.vertical, 3)
  }
  private func move(_ r: Reminder, _ day: Date) {
    let undo = Undo()
    var t = r
    t.move(to: day)
    withAnimation(.snappy) { _ = a.put(t) }
    Toast.shared.show("Prévu " + (same(day, Date()) ? "aujourd’hui" : "demain")) { undo.run() }
  }
}

/// Rappels quotidiens, seulement si on les demande.
@MainActor enum BriefReminder {
  static func apply() async {
    let center = UNUserNotificationCenter.current()
    let ids = [DayPoint.morning, .evening].map { "brief." + $0.rawValue }
    center.removePendingNotificationRequests(withIdentifiers: ids)
    let hours: [(DayPoint, Int)] = [
      (.morning, UserDefaults.standard.object(forKey: "morningHour") as? Int ?? -1),
      (.evening, UserDefaults.standard.object(forKey: "eveningHour") as? Int ?? -1),
    ].filter { $0.1 >= 0 }
    guard !hours.isEmpty else { return }
    guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else {
      Desk.shared.notice = "Autorise les notifications d’Ari dans Réglages Système."
      return
    }
    for (moment, hour) in hours {
      let content = UNMutableNotificationContent()
      content.title = moment.title
      content.body =
        moment == .morning
        ? "Regarde ta journée en une minute." : "Range ce qui reste et prépare demain."
      content.sound = .default
      try? await center.add(
        UNNotificationRequest(
          identifier: "brief." + moment.rawValue, content: content,
          trigger: UNCalendarNotificationTrigger(
            dateMatching: DateComponents(hour: hour, minute: 0), repeats: true)))
    }
  }
}

// MARK: - Fiche avant réunion

struct Meeting: Identifiable, Equatable {
  let id: String
  let title: String
  let date: Date
  let names: [String]
  let link: URL?
  init(id: String, title: String, date: Date, names: [String], link: URL? = nil) {
    self.id = id
    self.title = title
    self.date = date
    self.names = names
    self.link = link
  }
  init(_ e: EKEvent) {
    self.init(
      id: (e.eventIdentifier ?? "") + String(e.startDate.timeIntervalSince1970),
      title: e.title ?? "Rendez-vous", date: e.startDate,
      names: (e.attendees ?? []).filter { !$0.isCurrentUser }.compactMap(\.name), link: e.callURL)
  }
}

extension Agenda {
  /// Le rendez-vous à plusieurs le plus proche du début d'une prise.
  func event(at date: Date) -> EKEvent? {
    upcoming.filter { e in
      !e.isAllDay && e.startDate.addingTimeInterval(-600) <= date && date <= e.endDate
        && (e.callURL != nil || !Meeting(e).names.isEmpty || !MeetingFacts(Meeting(e)).guests.isEmpty)
    }.min { abs($0.startDate.timeIntervalSince(date)) < abs($1.startDate.timeIntervalSince(date)) }
  }
}
extension Meeting {
  /// Un appel improvisé peut tomber pendant un autre rendez-vous : il faut un nom ou deux mots du titre.
  func fits(_ transcript: String) -> Bool {
    let first = names.compactMap { $0.split(separator: " ").first.map(String.init) }.filter { $0.count > 2 }
    if (names + first).contains(where: { Analyst.contains(transcript, word: $0) }) { return true }
    let words = Memory.subject(title)
    return !words.isEmpty && words.intersection(terms(transcript)).count >= min(2, words.count)
  }
}
extension Take {
  @MainActor mutating func join(_ m: Meeting, sure: Bool) {
    guard Desk.untitled(title) else { return }
    guard sure else {
      maybe = m.title
      return
    }
    title = m.title
    maybe = nil
    let guests = MeetingFacts(m).guests.compactMap { $0.entry?.id }
    people = (people ?? []) + guests.filter { !(people ?? []).contains($0) }
  }
}

/// Ce que l'on sait déjà avant d'entrer en réunion.
@MainActor struct MeetingFacts {
  struct Guest: Identifiable {
    let name: String
    let entry: Entry?
    var id: String { name }
  }
  let guests: [Guest]
  let takes: [Take]
  init(_ m: Meeting) {
    let j = Journal.shared
    var guests = m.names.map { Guest(name: $0, entry: j.profile($0)) }
    // « Point avec Mathilde » : le nom est souvent dans le titre, sans invitation.
    for p in j.items(.person) where p.id != j.me?.id {
      let first = p.title.split(separator: " ").first.map(String.init) ?? p.title
      let named = Analyst.contains(m.title, word: p.title) || first.count > 3 && Analyst.contains(m.title, word: first)
      if named && !guests.contains(where: { $0.entry?.id == p.id }) {
        guests.append(Guest(name: p.title, entry: p))
      }
    }
    self.guests = guests
    let ids = Set(guests.compactMap { $0.entry?.id })
    let heard = Set(guests.flatMap { $0.entry?.mentions ?? [] }.compactMap(\.take))
    takes = Array(
      Desk.shared.takes.filter { t in
        t.created < m.date && !t.transcript.isEmpty
          && (heard.contains(t.id) || !ids.isDisjoint(with: t.people ?? [])
            || Memory.subject(m.title).count > 0
              && Memory.subject(m.title).isSubset(of: terms(t.title)))
      }.prefix(3))
  }
}
extension Journal {
  /// Les tâches ouvertes qui concernent cette personne.
  func commitments(_ e: Entry) -> [Reminder] {
    Agenda.shared.tasks.filter { r in
      !r.done
        && ((e.title.count > 2 && Analyst.contains(r.name, word: e.title))
          || (e.id != me?.id
            && Desk.shared.takes.contains {
              $0.id == r.source && $0.people?.contains(e.id) == true
            }))
    }.sorted { $0.due < $1.due }
  }
}

/// Lecture de The Brain par sa commande locale. Rien ne sort du Mac.
enum Memory {
  struct Fact: Identifiable {
    let id = UUID()
    let text: String
    let status: String
    let date: String
    let title: String
  }
  private static let common = terms(
    "réunion rendez-vous point appel call visio meeting avec équipe hebdo hebdomadaire suivi entretien déjeuner dîner café rencontre projet"
  )
  static func subject(_ title: String) -> Set<String> { terms(title).subtracting(common) }

  private static let cli = FileManager.default.homeDirectoryForCurrentUser.appending(
    path: ".local/bin/brain")
  /// Le moteur de mémoire est facultatif : sans lui, Ari garde toutes ses autres fonctions.
  static var installed: Bool { FileManager.default.isExecutableFile(atPath: cli.path) }

  static func ask(_ query: String, about: Set<String>) async -> [Fact] {
    guard !about.isEmpty, installed else { return [] }
    return facts(
      await call(["context", query.trimmingCharacters(in: CharacterSet(charactersIn: " -"))]),
      about: about)
  }

  /// Un projet vu dans les échanges.
  struct Known: Identifiable, Decodable {
    let id: String
    var nom: String
    let entendu: [String]
    let jours: Int
    let dernier: String
    let mots: [String]
    private var last: Date? { try? Date(dernier, strategy: .iso8601.year().month().day()) }
    /// Proposé d'office : suivi plusieurs jours, et récemment.
    var lively: Bool { jours > 2 && (last?.timeIntervalSinceNow ?? -.infinity) > -100 * 86400 }
    var activity: String {
      let count = "\(jours) jour" + (jours > 1 ? "s" : "")
      guard let last else { return count }
      return count + " · "
        + last.formatted(
          .dateTime.day().month(.abbreviated).locale(Locale(identifier: "fr_FR")))
    }
  }
  static func projects() async -> [Known] {
    struct Answer: Decodable { let projets: [Known] }
    guard installed else { return [] }
    return (try? JSONDecoder().decode(Answer.self, from: await call(["projects"])))?.projets ?? []
  }

  private static func call(_ arguments: [String]) async -> Data {
    let cli = cli
    return await Task.detached(priority: .userInitiated) { () -> Data in
      let task = Process()
      task.executableURL = cli
      task.arguments = arguments
      let pipe = Pipe()
      task.standardOutput = pipe
      task.standardError = FileHandle.nullDevice
      guard (try? task.run()) != nil else { return Data() }
      DispatchQueue.global().asyncAfter(deadline: .now() + 10) {
        if task.isRunning { task.terminate() }
      }
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      task.waitUntilExit()
      return data
    }.value
  }
  /// Ne garde que les passages qui parlent vraiment du sujet ou des personnes.
  static func facts(_ data: Data, about: Set<String>) -> [Fact] {
    struct Answer: Decodable {
      struct Passage: Decodable {
        struct Proof: Decodable { let date: String? }
        let titre: String
        let texte: String
        let statut: String?
        let preuves: [Proof]?
      }
      let passages: [Passage]
    }
    guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return [] }
    return answer.passages.filter { !terms($0.titre + " " + $0.texte).isDisjoint(with: about) }
      .prefix(4).map {
        Fact(
          text: $0.texte, status: ($0.statut ?? "").capitalized,
          date: $0.preuves?.compactMap(\.date).max() ?? "", title: $0.titre)
      }
  }
}

struct MeetingLine: View {
  let event: EKEvent
  var body: some View {
    HStack {
      Text(shortTime(event.startDate)).monospacedDigit().foregroundStyle(.secondary)
      Text(event.title ?? "Rendez-vous").lineLimit(1)
      Spacer()
      Button("Préparer") { Journal.shared.prepare(Meeting(event)) }.controlSize(.small)
    }
  }
}
extension Journal {
  /// Une feuille ne peut pas en remplacer une autre dans le même geste.
  func prepare(_ m: Meeting) {
    guard sheet != nil else {
      sheet = .meeting(m)
      return
    }
    sheet = nil
    Task {
      try? await Task.sleep(for: .milliseconds(450))
      sheet = .meeting(m)
    }
  }
}

struct MeetingSheet: View {
  let meeting: Meeting
  @State private var facts = [Memory.Fact]()
  @State private var asking = true
  @ObservedObject private var a = Agenda.shared
  @ObservedObject private var j = Journal.shared
  @ObservedObject private var desk = Desk.shared
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    let known = MeetingFacts(meeting)
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 6) {
        Text(
          meeting.date,
          format: .dateTime.locale(Locale(identifier: "fr_FR")).weekday(.wide).day().month(.wide)
            .hour().minute()
        ).foregroundStyle(brand).fontWeight(.semibold)
        Text(meeting.title).font(.title.bold())
      }.padding(24)
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          ForEach(known.guests) { guest($0) }
          if known.guests.isEmpty {
            Text(
              "Je ne reconnais personne dans ce rendez-vous. Mets le nom dans le titre, ou ajoute son profil."
            ).foregroundStyle(.secondary)
          }
          if !known.takes.isEmpty {
            Text("Vos derniers échanges").font(.headline).padding(.top, 6)
            ForEach(known.takes) { t in
              Button {
                dismiss()
                j.go(.note, t.id)
              } label: {
                VStack(alignment: .leading, spacing: 5) {
                  HStack {
                    Text(t.title).fontWeight(.medium)
                    Spacer()
                    Text(t.created, format: .dateTime.day().month(.abbreviated)).foregroundStyle(
                      .secondary)
                  }
                  Text(t.summary.replacingOccurrences(of: "- ", with: "• ")).font(.callout)
                    .foregroundStyle(.secondary).lineLimit(4).multilineTextAlignment(.leading)
                }.contentShape(Rectangle()).card()
              }.buttonStyle(.plain)
            }
          }
          if asking {
            HStack {
              ProgressView().controlSize(.small)
              Text("Je cherche dans The Brain…").foregroundStyle(.secondary)
            }
          } else if !facts.isEmpty {
            Text("Dans ta mémoire").font(.headline).padding(.top, 6)
            ForEach(facts) { f in
              VStack(alignment: .leading, spacing: 4) {
                Text(f.text).textSelection(.enabled)
                Text([f.status, f.date, f.title].filter { !$0.isEmpty }.joined(separator: " · "))
                  .font(.caption).foregroundStyle(.secondary)
              }.card()
            }
          }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(
          .bottom, 20)
      }.frame(minHeight: 200, maxHeight: 480)
      Divider()
      HStack {
        Text("Préviens les participants avant d’enregistrer.").font(.caption).foregroundStyle(
          .secondary)
        Spacer()
        Button("Fermer") { dismiss() }.keyboardShortcut(.cancelAction)
        if let link = meeting.link {
          Button("Rejoindre", systemImage: "video") { NSWorkspace.shared.open(link) }
        }
        Button("Enregistrer la réunion", systemImage: "waveform") {
          let people = known.guests.compactMap { $0.entry?.id }
          dismiss()
          desk.record(meeting.title, people: people)
        }.primaryAction().disabled(desk.recording != nil || desk.pending)
      }.padding(20)
    }.frame(width: 620).task {
      let names = known.guests.map(\.name).joined(separator: " ")
      facts = await Memory.ask(
        meeting.title + " " + names, about: Memory.subject(meeting.title).union(terms(names)))
      asking = false
    }
  }
  private func guest(_ g: MeetingFacts.Guest) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Label(g.name, systemImage: "person.crop.circle").font(.headline)
        Spacer()
        if g.entry == nil {
          Button("Créer son profil") { j.store(Entry(kind: .person, title: g.name)) }.controlSize(
            .small)
        }
      }
      if let e = g.entry {
        if !e.body.isEmpty { Text(e.body) }
        ForEach((e.mentions ?? []).filter { !$0.text.isEmpty }.prefix(4), id: \.self) { m in
          HStack(alignment: .firstTextBaseline) {
            Text(m.text)
            Spacer()
            Text(m.date, format: .dateTime.day().month(.abbreviated)).font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        let open = j.commitments(e)
        if !open.isEmpty {
          Text("À régler avec cette personne").font(.callout.weight(.semibold)).foregroundStyle(
            brand)
          ForEach(open) { r in
            HStack {
              Button {
                a.finish(r)
              } label: {
                Image(systemName: "circle")
              }.buttonStyle(.plain).accessibilityLabel("Terminer " + r.name)
              Text(r.name)
              Spacer()
              Text(r.dueLabel).foregroundStyle(r.due < Date() ? .red : .secondary)
            }
          }
        }
        if e.body.isEmpty && (e.mentions ?? []).isEmpty && open.isEmpty {
          Text("Profil encore vide.").foregroundStyle(.secondary)
        }
      } else {
        Text("Première rencontre, ou pas encore de profil.").foregroundStyle(.secondary)
      }
    }.card()
  }
}
