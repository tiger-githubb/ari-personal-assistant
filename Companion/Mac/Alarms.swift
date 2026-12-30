import AVFoundation
import EventKit
import SwiftUI

struct Reminder: Identifiable, Codable, Equatable {
  var id = UUID()
  var name: String
  var due: Date
  var done = false
  var source: UUID?
  var notes: String?
  var space: String?
  var waiting: Bool?
  var lead: Int?
  var steps: [String]?
  var checked: [Int]?
  var priority: Bool?
  var repeatDays: Int?
  var snooze: Date?
  /// Sans échéance. `due` vaut alors une date lointaine.
  var noDate: Bool?
  /// Prévue ce jour-là, sans heure.
  var allDay: Bool?
  var finished: Date?
}

@MainActor final class Agenda: ObservableObject {
  static let shared = Agenda()
  private let calendar = EKEventStore()
  private let file = root.appending(path: "Tasks.json")
  @Published var tasks = [Reminder]()
  @Published var upcoming = [EKEvent]()
  @Published var enabled = UserDefaults.standard.bool(forKey: "calendar")
  @Published var apple = [EKReminder]()
  @Published var reminders = UserDefaults.standard.bool(forKey: "appleReminders")
  @Published var excluded = UserDefaults.standard.stringArray(forKey: "excluded") ?? []
  @Published private(set) var calendars: [EKCalendar] = []
  @Published private(set) var remindersLoaded = false
  private var loadID = UUID()
  private var refreshTask: Task<Void, Never>?
  func scheduleSync() {
    refreshTask?.cancel()
    refreshTask = Task {
      try? await Task.sleep(for: .milliseconds(500))
      if !Task.isCancelled { sync() }
    }
  }
  var activeCount: Int { calendars.filter { !excluded.contains($0.calendarIdentifier) }.count }

  func enableReminders() async {
    do {
      reminders = try await calendar.requestFullAccessToReminders()
      if !reminders {
        Desk.shared.notice = "Autorise Rappels dans les réglages de confidentialité."
      }
    } catch { Desk.shared.notice = error.localizedDescription }
    sync()
  }
  @discardableResult func put(_ r: Reminder) -> Bool {
    var copy = tasks
    if let i = copy.firstIndex(where: { $0.id == r.id }) { copy[i] = r } else { copy.append(r) }
    return persist(copy)
  }
  func remove(_ r: Reminder) -> Bool { persist(tasks.filter { $0.id != r.id }) }
  private func persist(_ copy: [Reminder]) -> Bool {
    guard writable else {
      Desk.shared.notice = "Fichier de tâches inaccessible"
      return false
    }
    do {
      try JSONEncoder().encode(copy).write(to: file, options: .atomic)
      tasks = copy
      return true
    } catch {
      Desk.shared.report(error.localizedDescription)
      return false
    }
  }
  func complete(_ r: Reminder) {
    guard var t = tasks.first(where: { $0.id == r.id }) else { return }
    var copy = tasks
    t.done.toggle()
    t.finished = t.done ? Date() : nil
    if t.done, let days = t.repeatDays, days > 0, t.noDate != true {
      var next = t
      next.id = UUID()
      next.done = false
      next.finished = nil
      next.checked = []
      next.snooze = nil
      repeat {
        next.due =
          Calendar.current.date(byAdding: .day, value: days, to: next.due) ?? Date.distantFuture
      } while next.due <= Date()
      copy.append(next)
      t.repeatDays = nil
    }
    if let i = copy.firstIndex(where: { $0.id == t.id }) {
      copy[i] = t
      _ = persist(copy)
    }
  }
  private var deferred =
    UserDefaults.standard.dictionary(forKey: "snoozedEvents") as? [String: Date] ?? [:]
  private var active: String?
  private var alarm: NSWindow?
  private var sound: NSSound?
  private var nextLoad = Date.distantPast
  private var dismissed =
    UserDefaults.standard.dictionary(forKey: "dismissed") as? [String: Date] ?? [:]
  private var writable = true

  init() {
    if FileManager.default.fileExists(atPath: file.path) {
      do { tasks = try JSONDecoder().decode([Reminder].self, from: Data(contentsOf: file)) } catch {
        writable = false
        Desk.shared.report("Tasks.json illisible. Écriture suspendue.")
      }
    }
  }

  func save() {
    guard writable else { return }
    do { try JSONEncoder().encode(tasks).write(to: file, options: .atomic) } catch {
      Desk.shared.report(error.localizedDescription)
    }
  }

  func add(_ name: String, _ due: Date, _ source: UUID? = nil) {
    tasks.append(Reminder(name: name, due: due, source: source))
    save()
  }

  func connect() async {
    do {
      enabled = try await calendar.requestFullAccessToEvents()
      if !enabled { Desk.shared.report("Autorise Calendrier dans Confidentialité et sécurité.") }
    } catch { Desk.shared.report(error.localizedDescription) }
    sync()
  }

  func sync() {
    UserDefaults.standard.set(enabled, forKey: "calendar")
    nextLoad = Date().addingTimeInterval(60)
    UserDefaults.standard.set(excluded, forKey: "excluded")
    UserDefaults.standard.set(reminders, forKey: "appleReminders")
    let id = UUID()
    loadID = id
    if reminders && EKEventStore.authorizationStatus(for: .reminder) == .fullAccess {
      calendar.fetchReminders(
        matching: calendar.predicateForIncompleteReminders(
          withDueDateStarting: nil, ending: nil, calendars: nil)
      ) { result in
        Task { @MainActor in
          if self.reminders && self.loadID == id {
            self.remindersLoaded = result != nil
            self.apple = (result ?? []).sorted {
              ($0.dueDateComponents?.date ?? .distantFuture)
                < ($1.dueDateComponents?.date ?? .distantFuture)
            }
          }
        }
      }
    } else {
      remindersLoaded = false
      apple = []
    }
    guard enabled, EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
      calendars = []
      upcoming = []
      return
    }
    calendars = calendar.calendars(for: .event).sorted {
      ($0.source.title, $0.title) < ($1.source.title, $1.title)
    }
    let predicate = calendar.predicateForEvents(
      withStart: Date().addingTimeInterval(-86400 * 31), end: Date().addingTimeInterval(86400 * 91),
      calendars: nil)
    upcoming = calendar.events(matching: predicate).filter { event in
      !excluded.contains(event.calendar.calendarIdentifier) && event.status != .canceled
        && !(event.attendees ?? []).contains {
          $0.isCurrentUser && $0.participantStatus == .declined
        }
    }.sorted { $0.startDate < $1.startDate }
  }

  private func importTasks() {
    let inbox = root.appending(path: "Inbox")
    guard writable,
      let urls = try? FileManager.default.contentsOfDirectory(
        at: inbox, includingPropertiesForKeys: nil)
    else { return }
    for url in urls where url.pathExtension == "json" {
      guard let data = try? Data(contentsOf: url),
        let task = try? JSONDecoder().decode(Reminder.self, from: data),
        url.deletingPathExtension().lastPathComponent == task.id.uuidString
      else { continue }
      if !tasks.contains(where: { $0.id == task.id }) { tasks.append(task) }
      do {
        try JSONEncoder().encode(tasks).write(to: file, options: .atomic)
        try FileManager.default.removeItem(at: url)
      } catch { Desk.shared.notice = error.localizedDescription }
    }
  }

  func tick() {
    importTasks()
    Pilot.run()
    if Date() >= nextLoad { sync() }
    guard active == nil else { return }
    if let task = tasks.first(where: {
      $0.pending && $0.lead != -1 && $0.noDate != true && ($0.snooze ?? $0.alarmTime) <= Date()
        && dismissed[key($0)] == nil
    }) {
      ring(key(task), task.name, task.due, task.id)
      return
    }
    let minutes = UserDefaults.standard.object(forKey: "advance") as? Int ?? 5
    guard minutes >= 0 else { return }
    for event in upcoming where !event.isAllDay {
      let id =
        (event.eventIdentifier ?? event.title ?? "") + String(event.startDate.timeIntervalSince1970)
      let shouldRing =
        deferred[id].map { $0 <= Date() && $0.timeIntervalSinceNow > -300 }
        ?? (event.startDate.timeIntervalSinceNow <= Double(minutes * 60)
          && event.startDate.timeIntervalSinceNow > -300)
      if shouldRing && dismissed[id] == nil {
        ring(
          id, event.title ?? "Rendez-vous", event.startDate, nil, event.callURL, Meeting(event))
        break
      }
    }
  }

  func key(_ task: Reminder) -> String {
    task.id.uuidString + String(task.due.timeIntervalSince1970)
  }
  func ring(_ id: String, _ name: String, _ date: Date, _ task: UUID?, _ link: URL? = nil,
    _ meeting: Meeting? = nil
  ) {
    active = id
    let panel = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 540, height: 340),
      styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.titlebarAppearsTransparent = true
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.contentView = NSHostingView(
      rootView: VStack(spacing: 18) {
        Image(systemName: "bell.and.waves.left.and.right.fill").font(.largeTitle).foregroundStyle(
          .orange)
        Text(name).font(.title.bold()).lineLimit(2)
        Text(date, style: .time).font(.title2.monospacedDigit())
        if let link {
          Button("Rejoindre", systemImage: "video") {
            self.close(id)
            NSWorkspace.shared.open(link)
          }.buttonStyle(.borderedProminent).controlSize(.large)
        }
        if let meeting {
          Button("Voir la fiche", systemImage: "person.text.rectangle") {
            self.close(id)
            Desk.shared.show()
            Journal.shared.prepare(meeting)
          }.controlSize(.large)
        }
        HStack {
          Button("Dans 5 min") {
            if let i = self.tasks.firstIndex(where: { $0.id == task }) {
              self.tasks[i].snooze = Date().addingTimeInterval(300)
              self.save()
            } else {
              self.deferred[id] = Date().addingTimeInterval(300)
              UserDefaults.standard.set(self.deferred, forKey: "snoozedEvents")
            }
            self.close(id)
            do {
              self.dismissed.removeValue(forKey: id)
              UserDefaults.standard.set(self.dismissed, forKey: "dismissed")
            }
          }
          Button("Arrêter l’alarme") { self.close(id) }.buttonStyle(.borderedProminent)
            .keyboardShortcut(.cancelAction)
        }
      }.padding().frame(width: 540, height: 340))
    alarm = panel
    panel.center()
    panel.title = "Alarme Aris"
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
    sound = NSSound(named: "Glass") ?? NSSound(named: "Ping")
    sound?.loops = !UserDefaults.standard.bool(forKey: "singleBell")
    sound?.play()
  }
  func close(_ id: String) {
    sound?.stop()
    alarm?.orderOut(nil)
    alarm = nil
    dismissed[id] = Date()
    UserDefaults.standard.set(dismissed, forKey: "dismissed")
    active = nil
  }
}
