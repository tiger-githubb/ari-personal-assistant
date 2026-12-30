import AVFoundation
import EventKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

let brand = Color(red: 0.92, green: 0.39, blue: 0.18)
let subtle = Color.primary.opacity(0.046)
let corner = RoundedRectangle(cornerRadius: 12)
@MainActor func tone(_ s: String) -> Color { Projects.shared.find(s)?.tint ?? brand }
func shortTime(_ date: Date) -> String {
  date.formatted(.dateTime.locale(Locale(identifier: "fr_FR")).hour().minute())
}
func same(_ a: Date, _ b: Date) -> Bool { Calendar.current.isDate(a, inSameDayAs: b) }
func stamp(_ s: Int) -> String { String(format: "%02d:%02d", s / 60, s % 60) }
extension View {
  func card(_ c: Color = subtle) -> some View {
    self.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(
      c, in: RoundedRectangle(cornerRadius: 15))
  }
  func sectionTitle() -> some View {
    self.font(.system(size: 19, weight: .semibold)).padding(.top, 9)
  }
  func primaryAction() -> some View { self.buttonStyle(.borderedProminent).controlSize(.large) }
}
struct Line: View {
  let title: String, info: String, symbol: String
  var color: Color = brand
  var selected = false
  let action: () -> Void
  var body: some View {
    Button(action: action) {
      HStack(spacing: 13) {
        Image(systemName: symbol).font(.system(size: 17)).frame(width: 37, height: 37)
          .foregroundStyle(color).background(color.opacity(0.11), in: corner)
        VStack(alignment: .leading, spacing: 5) {
          Text(title).font(.system(size: 15, weight: .medium)).lineLimit(2)
          if !info.isEmpty {
            Text(info).foregroundStyle(.secondary).lineLimit(2).font(.system(size: 13))
          }
        }
        Spacer(minLength: 4)
        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
      }.padding(10).contentShape(Rectangle()).background(
        selected ? color.opacity(0.10) : .clear, in: corner)
    }.buttonStyle(.plain)
  }
}
struct Library: View {
  @ObservedObject var desk: Desk
  @ObservedObject var j = Journal.shared
  @ObservedObject var a = Agenda.shared
  @ObservedObject var projects = Projects.shared
  @AppStorage("appearance") var appearance = 0
  @AppStorage("motion") var motion = false
  @Environment(\.accessibilityReduceMotion) var reduced
  @AppStorage("meeting") var meeting = false
  @State var folded = false
  @State var filter = ""
  @State var chosen: Date = Date()
  @State var week = Date()
  @FocusState var searching: Bool
  @StateObject var nearby = Nearby()
  var now: Date { Date() }
  var item: Take? { desk.takes.first { $0.id == desk.selected } }
  var sorted: [Reminder] { a.tasks.sorted { $0.due < $1.due } }
  var currentTask: Reminder? {
    let rows = sorted.filter {
      filter == "Terminées"
        ? $0.done : filter == "En attente" ? $0.waiting == true && !$0.done : $0.pending
    }
    return rows.first { $0.id == j.task } ?? rows.first
  }
  var kind: Entry.Kind { j.page == .dot ? .mission : j.page == .people ? .person : .idea }
  var visibleEntries: [Entry] {
    j.items(kind).filter {
      filter.isEmpty || ["Toutes", "Tout"].contains(filter) || filter == $0.status
        || filter == $0.space || filter == $0.format
    }
  }
  var current: Entry? {
    let list = visibleEntries
    return list.first { $0.id == j.selected } ?? list.first
  }
  /// Le panneau de droite n'apparaît que s'il a quelque chose à montrer.
  var aside: Bool {
    switch j.page {
    case .tasks, .audio: false
    case .note: item != nil
    case .space, .search: !people.isEmpty
    case .people, .ideas, .dot: current != nil
    default: true
    }
  }
  var people: [Entry] {
    let takes = Set(desk.takes.filter { $0.project == j.space }.map(\.id))
    return j.items(.person).filter { p in
      j.page == .search
        ? !j.query.isEmpty && matches([p.title, p.body] + (p.mentions ?? []).map(\.text))
        : p.space == j.space || (p.mentions ?? []).contains { $0.take.map(takes.contains) == true }
    }
  }
  var todo: Int { a.tasks.filter { $0.pending && $0.noDate != true && ($0.due < now || same($0.due, now)) }.count }
  var body: some View {
    GeometryReader { geo in
      let narrow = geo.size.width < 1050
      HStack(spacing: 0) {
        if !folded {
          sidebar.frame(width: narrow ? 200 : 228)
          Divider()
        }
        VStack(spacing: 0) {
          toolbar
          Divider()
          HStack(spacing: 0) {
            Group {
              if j.page == .note, let item, desk.recording != item.id {
                Detail(desk: desk, take: item).id(item.id)
              } else {
                ScrollView {
                  LazyVStack(alignment: .leading, spacing: 16) {
                    title
                    bodyPage
                  }.frame(maxWidth: .infinity, alignment: .leading).padding(
                    .horizontal, narrow ? 24 : 42
                  ).padding(.vertical, 35)
                }.id(j.page)
              }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if aside {
              Divider()
              ScrollView {
                VStack(alignment: .leading, spacing: 18) { inspector }.frame(
                  maxWidth: .infinity, alignment: .leading
                ).padding(narrow ? 18 : 29).padding(.top, 11)
              }.frame(width: min(380, geo.size.width * 0.32)).id(j.page)
            }
          }
          if !desk.notice.isEmpty {
            HStack {
              Image(systemName: "info.circle")
              Text(desk.notice).textSelection(.enabled)
              Spacer()
              Button("Fermer", systemImage: "xmark") { desk.notice = "" }.labelStyle(.iconOnly)
            }.padding(13).background(brand.opacity(0.09))
          }
        }
      }
    }.ignoresSafeArea(.container, edges: .top).frame(minWidth: 940, minHeight: 630).background(
      Color(nsColor: .textBackgroundColor)
    )
    .font(.system(size: 14)).tint(brand)
    .onChange(of: appearance, initial: true) {
      NSApp.appearance =
        appearance == 0 ? nil : NSAppearance(named: appearance == 1 ? .aqua : .darkAqua)
    }
    .animation(reduced || motion ? nil : .easeOut(duration: 0.15), value: j.page)
    .sheet(item: $j.sheet) { sheet in
      Group {
        switch sheet {
        case .task(let r): TaskForm(r: r)
        case .entry(let e): EntryForm(e: e)
        case .share(let e): MissionForm(e: e)
        case .project(let p): ProjectForm(p: p)
        case .projects: ProjectImport()
        case .brief(let m): BriefSheet(moment: m)
        case .meeting(let m): MeetingSheet(meeting: m)
        }
      }.tint(brand).environment(\.locale, Locale(identifier: "fr_FR"))
    }
    .overlay(alignment: .bottom) { ToastView() }
    .task { desk.catchUp() }
    .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
      a.scheduleSync()
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    { _ in a.scheduleSync() }
    .onChange(of: j.page) {
      filter = ""
      searching = j.page == .search
    }
    .onChange(of: j.query) {
      if searching && !j.query.isEmpty && j.page != .search { j.go(.search) }
    }
    .onChange(of: j.taskSelectionRevision) {
      if j.page == .tasks, let r = a.tasks.first(where: { $0.id == j.task }) {
        filter = r.done ? "Terminées" : r.waiting == true ? "En attente" : "À faire"
      }
    }
    .onChange(of: desk.recording) { old, id in
      if let id {
        j.go(.note, id)
      } else if let old, j.page == .note, desk.takes.first(where: { $0.id == old })?.meeting != true {
        // Après une note vocale, retour à la journée : les propositions y arrivent.
        j.go(.today)
      }
    }
    .background {
      Button("Recherche") {
        folded = false
        searching = true
        j.go(.search)
      }.keyboardShortcut("k").hidden()
    }
  }
  var sidebar: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Spacer()
        Button("Masquer", systemImage: "sidebar.left") { folded = true }.labelStyle(.iconOnly)
          .buttonStyle(.plain).frame(width: 30, height: 30)
      }.frame(height: 60)
      HStack {
        Image(systemName: "magnifyingglass")
        TextField("Rechercher", text: $j.query).textFieldStyle(.plain).focused($searching).onSubmit
        { j.go(.search) }
        if j.query.isEmpty {
          Text("⌘ K").font(.caption)
        } else {
          Button("Effacer la recherche", systemImage: "xmark.circle.fill") {
            j.query = ""
            searching = true
          }.labelStyle(.iconOnly).buttonStyle(.plain)
        }
      }.foregroundStyle(.secondary).padding(9).background(subtle, in: corner).padding(.bottom, 14)
      ScrollView {
        VStack(alignment: .leading, spacing: 4) {
          ForEach([Page.today, .tasks, .calendar]) { nav($0) }
          if j.page == .dot || !j.items(.mission).isEmpty { nav(.dot) }
          caption("Bibliothèque")
          ForEach([Page.audio, .ideas, .people]) { nav($0) }
          HStack {
            caption("Projets")
            Spacer()
            Button("Nouveau projet", systemImage: "plus") {
              j.sheet = .project(projects.new())
            }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).padding(
              .top, 17
            ).padding(.trailing, 10)
          }
          ForEach(spaces, id: \.self) { s in
            Button {
              j.space = s
              j.go(.space)
            } label: {
              HStack {
                Circle().fill(tone(s)).frame(width: 9, height: 9).padding(5)
                Text(s)
                Spacer()
              }.padding(10).contentShape(Rectangle()).background(
                j.page == .space && j.space == s ? tone(s).opacity(0.11) : .clear, in: corner)
            }.buttonStyle(.plain).contextMenu { SpaceMenu(name: s) }
          }
        }
      }
      nav(.settings)
    }.padding(.horizontal, 14).padding(.bottom, 18).background(subtle)
  }
  func caption(_ s: String) -> some View {
    Text(s).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(
      .leading, 10
    ).padding(.top, 23).padding(.bottom, 6)
  }
  func nav(_ p: Page) -> some View {
    let on = j.page == p || (p == .audio && j.page == .note)
    return Button {
      j.go(p)
    } label: {
      HStack(spacing: 8) {
        Image(systemName: p.icon).frame(width: 20)
        Text(p.rawValue).lineLimit(1).minimumScaleFactor(0.86)
        Spacer()
        if p == .today && todo > 0 {
          Text(String(todo)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
      }.frame(height: 37).padding(.horizontal, 9).foregroundStyle(on ? brand : .primary)
        .fontWeight(on ? .semibold : .regular).background(
          on ? brand.opacity(0.14) : .clear, in: corner
        ).contentShape(Rectangle())
    }.buttonStyle(.plain)
  }
  var toolbar: some View {
    HStack(spacing: 17) {
      if folded {
        Button("Navigation", systemImage: "sidebar.left") { folded = false }.padding(.leading, 68)
      }
      Button("Retour", systemImage: "chevron.left") { j.back() }.disabled(j.history.isEmpty)
        .keyboardShortcut("[")
      Button("Suivant", systemImage: "chevron.right") { j.next() }.disabled(j.forward.isEmpty)
        .keyboardShortcut("]")
      Spacer()
      if let live = desk.recording {
        Button("Prise en cours") { j.go(.note, live) }.labelStyle(.titleOnly)
      }
      Menu {
        MicrophonePicker().pickerStyle(.inline)
        Divider()
        Toggle("Inclure le son du Mac", isOn: $meeting)
      } label: {
        Image(systemName: meeting ? "desktopcomputer" : "mic")
      }.fixedSize().disabled(desk.recording != nil || desk.pending).help("Source audio")
      Button {
        desk.toggle()
      } label: {
        Label(
          desk.recording == nil ? "Enregistrer" : "Arrêter",
          systemImage: desk.recording == nil ? "waveform" : "stop.fill"
        ).labelStyle(.titleAndIcon).fontWeight(.semibold).foregroundStyle(
          desk.recording == nil ? brand : .red
        ).padding(.horizontal, 16).frame(height: 35).background(brand.opacity(0.11), in: Capsule())
      }.disabled(desk.pending).help("⌘R")
    }.labelStyle(.iconOnly).buttonStyle(.plain).padding(.horizontal, 26).frame(height: 60)
  }
  var todayLabel: String {
    let value = now.formatted(
      .dateTime.locale(Locale(identifier: "fr_FR")).weekday(.wide).day().month(.wide))
    return value.prefix(1).uppercased() + value.dropFirst()
  }
  var title: some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(
        [
          Page.space: "Projet", .dot: "Activité", .settings: "Sur ce Mac", .calendar: "Agenda",
          .audio: "Bibliothèque", .people: "Bibliothèque", .ideas: "Bibliothèque",
        ][j.page] ?? todayLabel
      ).fontWeight(
        .semibold
      ).foregroundStyle(brand)
      Text(
        j.page == .space
          ? j.space
          : j.page == .note
            ? "Enregistrement"
            : j.page == .calendar
              ? j.day.formatted(.dateTime.locale(Locale(identifier: "fr_FR")).month(.wide).year())
                .capitalized : j.page.rawValue
      ).font(.system(size: 33, weight: .bold))
    }.padding(.bottom, 10)
  }
  func newTask() -> some View {
    QuickAdd(space: j.page == .space ? j.space : "", day: j.page == .today ? now : nil).id(
      j.page.rawValue + j.space)
  }
  func dateChip(_ r: Reminder) -> some View {
    DateChip(value: r.noDate == true ? nil : r.due, timed: r.allDay != true) { date, timed in
      var t = r
      t.plan(date, timed)
      a.put(t)
    }
  }
  /// `narrow` place la date sous le titre, pour la colonne de droite.
  func taskRow(_ r: Reminder, narrow: Bool = false) -> some View {
    HStack(alignment: .top, spacing: 14) {
      Button {
        a.finish(r)
      } label: {
        Image(systemName: r.done ? "checkmark.circle.fill" : "circle").font(.system(size: 20))
          .foregroundStyle(r.done ? Color.green : .secondary)
      }.buttonStyle(.plain).accessibilityLabel(r.done ? "Rouvrir" : "Terminer")
      Button {
        j.sheet = .task(r)
      } label: {
        HStack(alignment: .top) {
          VStack(alignment: .leading, spacing: 7) {
            Text(r.name).font(.system(size: 16, weight: .medium)).strikethrough(r.done)
            HStack {
              if let s = r.space, !s.isEmpty {
                Text(s).font(.caption).lineLimit(1).padding(.horizontal, 9).padding(.vertical, 4).background(
                  tone(s).opacity(0.13), in: corner)
              }
              if r.priority == true { Image(systemName: "flag.fill").foregroundStyle(brand) }
              if r.waiting == true { Text("En attente").foregroundStyle(.secondary) }
              if r.source != nil { Image(systemName: "waveform").foregroundStyle(.secondary) }
              if let n = r.steps?.count, n > 0 {
                Text("\(r.checked?.count ?? 0)/\(n)").foregroundStyle(.secondary)
              }
            }
          }
          Spacer()
        }.frame(minHeight: 36).contentShape(Rectangle())
      }.buttonStyle(.plain)
      if !r.done && !narrow { dateChip(r) }
    }.padding(11).background(
      j.page == .tasks && j.task == r.id ? brand.opacity(0.11) : .clear, in: corner
    )
    .rowMenu { TaskMenu(r: r) }
  }
  func list(_ rows: [Reminder], narrow: Bool = false) -> some View {
    LazyVStack(alignment: .leading, spacing: 3) {
      ForEach(rows) { r in
        taskRow(r, narrow: narrow)
        if narrow && !r.done { dateChip(r).padding(.leading, 46).padding(.bottom, 8) }
        Divider().padding(.leading, 46)
      }
    }
  }
  func empty(_ s: String, _ icon: String) -> some View {
    Label(s, systemImage: icon).foregroundStyle(.secondary).card()
  }
  func eventRow(_ e: EKEvent) -> some View {
    Line(
      title: e.title ?? "Rendez-vous",
      info: e.isAllDay
        ? "Journée entière"
        : j.page == .calendar
          ? "Jusqu’à " + shortTime(e.endDate)
          : shortTime(e.startDate) + " – " + shortTime(e.endDate),
      symbol: e.callURL == nil ? "calendar" : "video", color: .blue,
      selected: j.page == .calendar && chosen == e.startDate
    ) {
      j.go(.calendar)
      j.day = e.startDate
      chosen = e.startDate
    }.rowMenu { EventMenu(e: e) }
  }
  func appleRow(_ r: EKReminder) -> some View {
    Label {
      VStack(alignment: .leading) {
        Text(r.title ?? "Rappel")
        Text(
          "Rappels · "
            + (r.dueDateComponents?.date?.formatted(date: .abbreviated, time: .shortened)
              ?? "Sans échéance")
        ).foregroundStyle(.secondary).font(.caption)
      }
    } icon: {
      Image(systemName: "bell")
    }.frame(maxWidth: .infinity, alignment: .leading).rowMenu { AppleMenu(r: r) }.card()
  }
  func tabs(_ names: [String]) -> some View {
    HStack(spacing: 18) {
      ForEach(names, id: \.self) { s in
        let on = filter == s || filter.isEmpty && s == names.first
        Button(s) { filter = s }.buttonStyle(.plain).foregroundStyle(
          on ? Color.primary : .secondary
        ).fontWeight(on ? .semibold : .regular).padding(.vertical, 12).overlay(alignment: .bottom) {
          if on { Rectangle().fill(brand).frame(height: 2) }
        }
      }
      Spacer(minLength: 0)
    }.overlay(alignment: .bottom) { Divider() }
  }
  @ViewBuilder var bodyPage: some View {
    switch j.page {
    case .today:
      if let moment = DayPoint.now(), !moment.isDone { BriefCard(moment: moment) }
      newTask()
      // La même prise passe d'une liste à l'autre : chaque liste a ses propres identifiants.
      ForEach(desk.takes.filter { desk.jobs.contains($0.id) }, id: \.workKey) { t in
        HStack(spacing: 12) {
          ProgressView().controlSize(.small)
          VStack(alignment: .leading, spacing: 3) {
            Text(t.title).fontWeight(.medium)
            Text(t.stage).font(.callout).foregroundStyle(.secondary)
          }
        }.card()
      }
      let review = desk.takes.filter {
        !desk.jobs.contains($0.id) && !($0.analysis?.pending.isEmpty ?? true)
      }
      if !review.isEmpty {
        Text("À valider").sectionTitle()
        ForEach(review.prefix(2), id: \.reviewKey) {
          ReviewCard(take: $0, linked: true, limit: $0.id == review.first?.id ? 3 : 0)
        }
        if review.count > 2 {
          Button("\(review.count - 2) de plus dans Enregistrements", systemImage: "chevron.right") {
            j.go(.audio)
          }.buttonStyle(.plain).font(.callout).foregroundStyle(brand)
        }
      }
      let late = sorted.filter { $0.pending && $0.due < now && !same($0.due, now) }
      if !late.isEmpty {
        HStack {
          Text("En retard").sectionTitle()
          Text(String(late.count)).foregroundStyle(.red).padding(.top, 9)
          Spacer()
          Button("Tout prévoir aujourd’hui") {
            for var t in late {
              t.move(to: now)
              a.put(t)
            }
          }.controlSize(.small)
        }
        list(late)
      }
      let t = sorted.filter { $0.pending && same($0.due, now) }.sorted {
        ($0.priority == true) && ($1.priority != true)
      }
      let finished = a.tasks.filter { $0.done && same($0.finished ?? $0.due, now) }.count
      HStack {
        Text("Aujourd’hui").sectionTitle()
        Text(finished > 0 ? "\(finished)/\(t.count + finished) faites" : String(t.count))
          .foregroundStyle(.secondary).padding(.top, 9)
        Spacer()
        Button("Faire le point", systemImage: "sun.horizon") {
          j.sheet = .brief(DayPoint.now() ?? .evening)
        }.buttonStyle(.plain).foregroundStyle(brand).font(.callout)
        Button("Voir toutes les tâches", systemImage: "ellipsis") { j.go(.tasks) }.labelStyle(
          .iconOnly
        ).buttonStyle(.plain)
      }
      if t.isEmpty {
        empty(
          finished > 0 ? "Tout est fait pour aujourd’hui." : "Rien de prévu. Dicte ta journée ou écris une tâche.",
          finished > 0 ? "checkmark.seal" : "sun.max")
      }
      list(t)
      ForEach(
        a.apple.filter {
          ($0.dueDateComponents?.date ?? .distantFuture) <= now
            || same($0.dueDateComponents?.date ?? .distantFuture, now)
        }, id: \.calendarItemIdentifier
      ) { appleRow($0) }
      ForEach(a.upcoming.filter { same($0.startDate, now) && $0.endDate > now }, id: \.self) {
        eventRow($0)
      }
      let tomorrow = sorted.filter { $0.pending && Calendar.current.isDateInTomorrow($0.due) }
      if !tomorrow.isEmpty {
        Text("Demain").sectionTitle()
        list(tomorrow)
      }
      let undated = sorted.filter { $0.pending && $0.noDate == true }
      if !undated.isEmpty {
        Text("À planifier").sectionTitle()
        list(undated)
      }
      let missions = j.items(.mission).filter { $0.status != "Terminé" }
      if !missions.isEmpty {
        Button("Avec Dot   ↗") { j.go(.dot) }.buttonStyle(.plain).sectionTitle()
        ForEach(missions.prefix(4)) { entryRow($0) }
      }
    case .tasks:
      tabs(["À faire", "En attente", "Terminées"])
      newTask()
      let tasks = sorted.filter {
        filter == "Terminées"
          ? $0.done : filter == "En attente" ? $0.waiting == true && !$0.done : $0.pending
      }
      if tasks.isEmpty { empty("Aucune tâche dans cette liste", "checkmark.circle") }
      ForEach(
        Array(Set(tasks.map { Calendar.current.startOfDay(for: $0.due) })).sorted(), id: \.self
      ) { day in
        Text(
          same(day, now)
            ? "Aujourd’hui"
            : Calendar.current.isDateInTomorrow(day)
              ? "Demain"
              : day > now.addingTimeInterval(86400 * 36500)
                ? "Sans date"
                : day.formatted(
                  .dateTime.locale(Locale(identifier: "fr_FR")).weekday(.wide).day().month(.wide))
        ).sectionTitle()
        list(tasks.filter { same($0.due, day) })
      }
      if !a.apple.isEmpty && (filter == "" || filter == "À faire") {
        Text("Rappels Apple").sectionTitle()
        ForEach(a.apple, id: \.calendarItemIdentifier) { appleRow($0) }
      }
    case .calendar: calendarPage
    case .settings: settingsPage
    case .note:
      if desk.recording != nil {
        LiveCapture(d: desk)
      } else {
        empty("Sélectionne une prise", "waveform")
      }
    case .audio: audioPage
    case .space:
      if let p = projects.find(j.space) {
        HStack {
          if !p.about.isEmpty { Text(p.about).foregroundStyle(.secondary) }
          Spacer()
          Button("Modifier le projet", systemImage: "slider.horizontal.3") {
            j.sheet = .project(p)
          }.controlSize(.small)
        }
      }
      newTask()
      let mine = sorted.filter { $0.space == j.space }
      let notes = j.entries.filter { $0.space == j.space && $0.kind != .person }
      let takes = desk.takes.filter { $0.project == j.space }
      if mine.isEmpty && notes.isEmpty && takes.isEmpty {
        empty("Ce projet est vide. Ajoute une tâche ou classe un enregistrement ici.", "folder")
      }
      if mine.contains(where: { !$0.done }) {
        Text("À faire").sectionTitle()
        list(mine.filter { !$0.done })
      }
      if !notes.isEmpty {
        Text("Idées et notes").sectionTitle()
        ForEach(notes) { entryRow($0) }
      }
      if !takes.isEmpty {
        Text("Enregistrements").sectionTitle()
        ForEach(takes) { recordRow($0) }
      }
      if mine.contains(where: \.done) {
        Text("Terminées").sectionTitle()
        list(mine.filter(\.done))
      }
    case .search:
      if folded {
        TextField("Rechercher", text: $j.query).textFieldStyle(.roundedBorder).focused($searching)
      }
      if j.query.isEmpty {
        empty("Saisis un mot pour retrouver une tâche ou une note.", "magnifyingglass")
      }
      if !j.query.isEmpty {
        let results = sorted.filter { matches([$0.name, $0.notes ?? ""]) }
        let entries = j.entries.filter {
          $0.kind != .person && matches([$0.title, $0.body, $0.excerpt, $0.result])
        }
        let takes = desk.takes.filter {
          matches([$0.title, $0.project, $0.transcript, $0.summary])
        }
        let meetings = a.upcoming.filter { matches([$0.title ?? ""]) }
        if results.isEmpty && entries.isEmpty && takes.isEmpty && meetings.isEmpty {
          empty("Aucun résultat dans tes activités", "magnifyingglass")
        }
        list(results)
        ForEach(entries) {
          entryRow($0)
        }
        ForEach(takes) {
          recordRow($0)
        }
        ForEach(meetings, id: \.self) { eventRow($0) }
      }
    default: entriesPage
    }
  }
  func matches(_ values: [String]) -> Bool {
    values.contains { $0.localizedCaseInsensitiveContains(j.query) }
  }
}
