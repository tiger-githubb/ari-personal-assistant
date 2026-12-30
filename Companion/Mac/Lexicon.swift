import AppKit
import SwiftUI

// MARK: - Reconnaître deux écritures d'un même son

enum Ear {
  /// « Camile » et « Camille », « Matild » et « Mathilde » donnent la même clé.
  static func key(_ word: String) -> String {
    var s = plain(word).filter(\.isLetter)
    for (a, b) in [
      ("eau", "o"), ("au", "o"), ("ph", "f"), ("qu", "k"), ("ck", "k"), ("ch", "$"), ("ce", "se"),
      ("ci", "si"), ("cy", "si"), ("c", "k"), ("q", "k"), ("$", "ch"), ("ee", "i"), ("ie", "i"),
      ("y", "i"), ("ou", "u"), ("z", "s"),
    ] { s = s.replacingOccurrences(of: a, with: b) }
    s = s.replacingOccurrences(of: "(?<!c)h", with: "", options: .regularExpression)
    s = s.replacingOccurrences(of: "(.)\\1+", with: "$1", options: .regularExpression)
    if s.count > 3, s.hasSuffix("e") { s.removeLast() }
    return s
  }
  static func pattern(_ word: String) -> String {
    "(?<![\\p{L}\\d])" + NSRegularExpression.escapedPattern(for: word) + "(?![\\p{L}\\d])"
  }
  static func replace(_ text: String, _ heard: String, by right: String) -> String {
    guard !heard.isEmpty else { return text }
    return text.replacingOccurrences(
      of: pattern(heard), with: NSRegularExpression.escapedTemplate(for: right),
      options: [.regularExpression, .caseInsensitive])
  }
  static func contains(_ text: String, _ word: String) -> Bool {
    !word.isEmpty
      && text.range(of: pattern(word), options: [.regularExpression, .caseInsensitive]) != nil
  }
  /// Les mots à majuscule, dans l'ordre, sans doublon.
  static func names(in text: String) -> [String] {
    guard let regex = try? NSRegularExpression(pattern: "(?<![\\p{L}\\d])\\p{Lu}[\\p{L}-]{2,}")
    else { return [] }
    var seen = Set<String>()
    return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
      Range($0.range, in: text).map { String(text[$0]) }
    }.filter { seen.insert($0).inserted }
  }
  /// Un seul mot changé entre deux versions d'une phrase, et qui se ressemble.
  static func change(from old: String, to new: String) -> (heard: String, right: String)? {
    let trim = CharacterSet.punctuationCharacters
    let a = old.split(separator: " ").map { $0.trimmingCharacters(in: trim) }
    let b = new.split(separator: " ").map { $0.trimmingCharacters(in: trim) }
    guard a.count == b.count else { return nil }
    let changed = zip(a, b).filter { $0 != $1 }
    guard changed.count == 1, let (heard, right) = changed.first, heard.count > 2, right.count > 1,
      right.first?.isUppercase == true, plain(heard) != plain(right)
    else { return nil }
    let distance = People.distance(plain(heard), plain(right))
    guard key(heard) == key(right) || distance * 2 <= max(heard.count, right.count) else {
      return nil
    }
    return (heard, right)
  }
}

// MARK: - Dictionnaire

struct Term: Identifiable, Codable, Equatable {
  var id = UUID()
  var right: String
  /// Écritures fautives à remplacer.
  var heard = [String]()
}

@MainActor final class Lexicon: ObservableObject {
  static let shared = Lexicon()
  @Published private(set) var terms = [Term]()
  private let file = root.appending(path: "Lexicon.json")
  private var writable = true
  init() {
    guard FileManager.default.fileExists(atPath: file.path) else { return }
    do { terms = try JSONDecoder().decode([Term].self, from: Data(contentsOf: file)) } catch {
      writable = false
      Desk.shared.notice = "Lexicon.json illisible. Écriture suspendue."
    }
  }
  @discardableResult func write(_ copy: [Term]) -> Bool {
    guard writable else {
      Desk.shared.notice = "Dictionnaire inaccessible"
      return false
    }
    do {
      try JSONEncoder().encode(copy).write(to: file, options: .atomic)
      terms = copy
      return true
    } catch {
      Desk.shared.notice = error.localizedDescription
      return false
    }
  }
  @discardableResult func learn(_ right: String, heard: String = "") -> Bool {
    let right = right.trimmingCharacters(in: .whitespacesAndNewlines)
    let heard = heard.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !right.isEmpty else { return false }
    var copy = terms
    // Une écriture fautive ne mène qu'à un seul mot.
    for i in copy.indices { copy[i].heard.removeAll { plain($0) == plain(heard) } }
    // Le mot retenu ne peut plus être corrigé par une ancienne règle.
    for i in copy.indices { copy[i].heard.removeAll { plain($0) == plain(right) } }
    let i =
      copy.firstIndex { plain($0.right) == plain(right) }
      ?? {
        copy.insert(Term(right: right), at: 0)
        return 0
      }()
    copy[i].right = right
    if !heard.isEmpty && heard != right { copy[i].heard.append(heard) }
    return write(copy)
  }
  func remove(_ term: Term) { write(terms.filter { $0.id != term.id }) }

  /// Le nom de l'app, connu dès l'installation. « Aris » était son nom d'origine.
  static let own = Term(right: "Ari", heard: ["Aris", "Arie", "Arri", "Hari"])
  /// De vrais prénoms : corrigés seulement juste après « l'application », « l'assistant »…
  private static let cousins = ["Harry", "Harris", "Haris", "Alice"]
  /// Un proche ou un projet qui porte l'un de ces noms garde le sien.
  private func ownName(_ text: String) -> String {
    let written = Set(parts.map(plain))
    var result = text
    for heard in Self.own.heard where !written.contains(plain(heard)) {
      result = Ear.replace(result, heard, by: Self.own.right)
    }
    for heard in Self.cousins where !written.contains(plain(heard)) {
      result = result.replacingOccurrences(
        of: "\\b((?:application|appli|app|assistante?)\\s+)" + heard + "\\b",
        with: "$1" + Self.own.right, options: [.regularExpression, .caseInsensitive])
    }
    return result
  }

  /// Les noms que la dictée doit connaître : dictionnaire, personnes et projets.
  var vocabulary: [String] {
    var seen = Set<String>()
    return
      ([Self.own.right] + terms.map(\.right) + Journal.shared.items(.person).map(\.title)
      + Projects.shared.list.map(\.name)).filter { plain($0) != "moi" && seen.insert($0).inserted }
  }
  func real(_ word: String) -> Bool {
    NSSpellChecker.shared.checkSpelling(
      of: word, startingAt: 0, language: "fr", wrap: false, inSpellDocumentWithTag: 0,
      wordCount: nil
    ).location == NSNotFound
  }
  private var parts: [String] {
    vocabulary.flatMap { $0.split(whereSeparator: { " '’".contains($0) }).map(String.init) }.filter
    { $0.count > 2 }
  }
  /// Règles apprises, puis noms inconnus qui se prononcent comme un nom connu.
  func correct(_ text: String) -> String {
    var result = ownName(text)
    for (heard, right) in terms.flatMap({ t in t.heard.map { ($0, t.right) } }).sorted(by: {
      $0.0.count > $1.0.count
    }) { result = Ear.replace(result, heard, by: right) }
    let known = Dictionary(grouping: Set(parts), by: Ear.key).filter { $0.key.count > 3 }
    let written = Set(parts.map(plain))
    for word in Ear.names(in: result) where word.count > 3 && !written.contains(plain(word)) {
      if let options = known[Ear.key(word)], options.count == 1, !real(word) {
        result = Ear.replace(result, word, by: options[0])
      }
    }
    return result
  }
  /// Noms que ni le français ni le dictionnaire ne connaissent.
  func doubtful(in text: String) -> [String] {
    let written = Set(parts.map(plain))
    return Ear.names(in: text).filter { !written.contains(plain($0)) && !real($0) }
  }
}

// MARK: - Corriger partout

extension Take {
  mutating func rewrite(_ change: (String) -> String) {
    title = change(title)
    transcript = change(transcript)
    summary = change(summary)
    guard var next = analysis else { return }
    for i in next.items.indices {
      next.items[i].title = change(next.items[i].title)
      next.items[i].detail = change(next.items[i].detail)
    }
    analysis = next
  }
}

extension Desk {
  /// Retient l'orthographe et l'applique aux prises, tâches et fiches existantes.
  func fix(_ heard: String, _ right: String) {
    let lexicon = Lexicon.shared
    let terms = lexicon.terms
    let before = takes
    let undo = Undo()
    guard lexicon.learn(right, heard: heard) else { return }
    let change = { (s: String) in lexicon.correct(s) }
    for t in before where Ear.contains(t.transcript + " " + t.title, heard) {
      update(t.id) { $0.rewrite(change) }
    }
    for var r in Agenda.shared.tasks where Ear.contains(r.name + " " + (r.notes ?? ""), heard) {
      r.name = change(r.name)
      r.notes = r.notes.map(change)
      Agenda.shared.put(r)
    }
    let focus = Journal.shared.selected
    for var e in Journal.shared.entries {
      let old = e
      e.title = change(e.title)
      e.body = change(e.body)
      e.excerpt = change(e.excerpt)
      e.mentions = e.mentions?.map { m in
        var m = m
        m.text = change(m.text)
        return m
      }
      if e != old { Journal.shared.replace(e) }
    }
    Journal.shared.selected = focus
    let changed = takes.filter { t in
      before.first { $0.id == t.id }?.transcript != t.transcript && t.deposited == true
    }
    for t in changed { send(t, quiet: true) }
    Toast.shared.show("« \(heard) » s’écrit maintenant « \(right) »") {
      undo.run()
      lexicon.write(terms)
      for old in before {
        self.update(old.id) { t in
          t.title = old.title
          t.transcript = old.transcript
          t.summary = old.summary
          t.analysis = old.analysis
        }
      }
      for t in changed { if let old = before.first(where: { $0.id == t.id }) { self.send(old, quiet: true) } }
    }
  }
  /// Après une correction à la main : apprendre un nom, ou le proposer si le mot existe en français.
  func notice(from old: String, to new: String) {
    guard let (heard, right) = Ear.change(from: old, to: new) else { return }
    if heard.first?.isUppercase == true && !Lexicon.shared.real(heard) {
      fix(heard, right)
    } else {
      Toast.shared.show("Toujours écrire « \(right) » au lieu de « \(heard) » ?", "Retenir") {
        self.fix(heard, right)
      }
    }
  }
}

// MARK: - Annuler

/// Rend à leur état précédent les seules tâches et fiches modifiées entre-temps.
@MainActor struct Undo {
  private let tasks = Agenda.shared.tasks
  private let entries = Journal.shared.entries
  func run() {
    let agenda = Agenda.shared, journal = Journal.shared
    for t in agenda.tasks where !tasks.contains(where: { $0.id == t.id }) { _ = agenda.remove(t) }
    for t in tasks where !agenda.tasks.contains(t) { agenda.put(t) }
    for e in journal.entries where !entries.contains(where: { $0.id == e.id }) {
      journal.store(e, delete: true)
    }
    for e in entries where !journal.entries.contains(e) { journal.replace(e) }
  }
}

@MainActor final class Toast: ObservableObject {
  static let shared = Toast()
  @Published private(set) var text = ""
  @Published private(set) var label = ""
  private var action: () -> Void = {}
  private var clock: Task<Void, Never>?
  func show(_ text: String, _ label: String = "Annuler", _ action: @escaping () -> Void) {
    self.text = text
    self.label = label
    self.action = action
    clock?.cancel()
    clock = Task {
      try? await Task.sleep(for: .seconds(7))
      if !Task.isCancelled { self.text = "" }
    }
  }
  func act() {
    let action = action
    close()
    action()
  }
  func close() {
    clock?.cancel()
    text = ""
  }
}
struct ToastView: View {
  @ObservedObject var toast = Toast.shared
  var body: some View {
    Group {
      if !toast.text.isEmpty {
        HStack(spacing: 14) {
          Text(toast.text).lineLimit(2)
          Button(toast.label) { toast.act() }.buttonStyle(.plain).fontWeight(.semibold)
            .foregroundStyle(brand)
          Button("Fermer", systemImage: "xmark") { toast.close() }.labelStyle(.iconOnly)
            .buttonStyle(.plain).foregroundStyle(.secondary)
        }.padding(.horizontal, 18).padding(.vertical, 12).background(
          .regularMaterial, in: RoundedRectangle(cornerRadius: 14)
        ).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.1)))
          .shadow(color: .black.opacity(0.18), radius: 14, y: 5).frame(maxWidth: 560).padding(24)
          .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }.animation(.snappy(duration: 0.25), value: toast.text)
  }
}

// MARK: - Écrans

struct FixWord: View {
  let take: Take
  @State private var heard = ""
  @State private var right = ""
  @ObservedObject private var lexicon = Lexicon.shared
  @FocusState private var focus: Int?
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    let doubts = lexicon.doubtful(in: take.transcript)
    VStack(alignment: .leading, spacing: 14) {
      Text("Corriger un mot").font(.headline)
      if !doubts.isEmpty {
        Text("Ari n’est pas sûr de ces noms :").font(.callout).foregroundStyle(.secondary)
        ScrollView(.horizontal, showsIndicators: false) {
          HStack {
            ForEach(doubts, id: \.self) { w in
              Button(w) {
                heard = w
                right = w
                focus = 1
              }.controlSize(.small)
            }
          }
        }
      }
      TextField("Ari a écrit", text: $heard).focused($focus, equals: 0)
      TextField("Il faut écrire", text: $right).focused($focus, equals: 1).onSubmit(save)
      if !heard.isEmpty && !Ear.contains(take.transcript, heard) {
        Text("Ce mot n’est pas dans la transcription.").font(.callout).foregroundStyle(.secondary)
      }
      HStack {
        if !heard.isEmpty && heard == right {
          Button("C’est correct") {
            lexicon.learn(heard)
            heard = ""
            right = ""
          }
        }
        Spacer()
        Button("Corriger partout", action: save).buttonStyle(.borderedProminent).disabled(!ready)
      }
    }.textFieldStyle(.roundedBorder).padding(18).frame(width: 330).tint(brand)
      .onAppear { focus = 0 }
  }
  private var ready: Bool {
    !heard.trimmingCharacters(in: .whitespaces).isEmpty
      && !right.trimmingCharacters(in: .whitespaces).isEmpty && heard != right
  }
  private func save() {
    guard ready else { return }
    Desk.shared.fix(
      heard.trimmingCharacters(in: .whitespaces), right.trimmingCharacters(in: .whitespaces))
    dismiss()
  }
}

struct LexiconPage: View {
  @ObservedObject private var lexicon = Lexicon.shared
  @State private var right = ""
  @State private var heard = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Dictionnaire").sectionTitle()
      Text(
        "Les noms à bien écrire. Ari les apprend quand tu corriges une proposition ou une prise. Les personnes et les projets en font déjà partie."
      ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      HStack {
        TextField("Bonne écriture", text: $right).onSubmit(add)
        TextField("Écrit à tort (facultatif)", text: $heard).onSubmit(add)
        Button("Ajouter", action: add).disabled(
          right.trimmingCharacters(in: .whitespaces).isEmpty)
      }.textFieldStyle(.roundedBorder)
      Panel {
        HStack {
          Text(Lexicon.own.right).fontWeight(.medium)
          Text("nom de l’app, toujours reconnu").foregroundStyle(.secondary)
          Spacer()
        }.padding(.horizontal, 14).padding(.vertical, 10)
        if !lexicon.terms.isEmpty {
          Divider().padding(.leading, 14)
          ForEach(lexicon.terms) { t in
            HStack {
              Text(t.right).fontWeight(.medium)
              if !t.heard.isEmpty {
                Text("au lieu de " + t.heard.joined(separator: ", ")).foregroundStyle(.secondary)
              }
              Spacer()
              Button("Retirer " + t.right, systemImage: "xmark") { lexicon.remove(t) }.labelStyle(
                .iconOnly
              ).buttonStyle(.plain).foregroundStyle(.secondary)
            }.padding(.horizontal, 14).padding(.vertical, 10)
            if t.id != lexicon.terms.last?.id { Divider().padding(.leading, 14) }
          }
        }
      }
    }
  }
  private func add() {
    let word = right.trimmingCharacters(in: .whitespaces)
    let wrong = heard.trimmingCharacters(in: .whitespaces)
    guard !word.isEmpty else { return }
    if wrong.isEmpty { lexicon.learn(word) } else { Desk.shared.fix(wrong, word) }
    right = ""
    heard = ""
  }
}
