import AVFoundation
import EventKit
import SwiftUI
import UniformTypeIdentifiers

private let ink = Color.primary
private let paper = Color.primary.opacity(0.045)
private let signal = Color(red: 0.84, green: 0.17, blue: 0.20)
private let ocean = brand

private func clockText(_ seconds: Double) -> String {
  let s = Int(max(0, seconds))
  return String(format: "%02d:%02d", s / 60, s % 60)
}

private struct Waveform {
  var peaks = Array(repeating: Float.zero, count: 160)
  var duration = 0.0
  static func read(_ take: Take) async -> Self {
    var result = Self()
    let files = take.tracks.compactMap { try? AVAudioFile(forReading: $0) }
    for file in files {
      result.duration = max(result.duration, Double(file.length) / file.processingFormat.sampleRate)
    }
    for file in files {
      guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096) else {
        continue
      }
      let stride = max(
        1, Int(result.duration * file.processingFormat.sampleRate) / result.peaks.count)
      while file.framePosition < file.length && !Task.isCancelled {
        let start = Int(file.framePosition)
        do { try file.read(into: buf) } catch { break }
        guard buf.frameLength > 0, let samples = buf.floatChannelData?[0] else { break }
        for i in Swift.stride(from: 0, to: Int(buf.frameLength), by: 8) {
          let index = min(result.peaks.count - 1, (start + i) / stride)
          result.peaks[index] = max(result.peaks[index], abs(samples[i]))
        }
      }
    }
    let high = max(0.001, result.peaks.max() ?? 0)
    result.peaks = result.peaks.map { sqrt($0 / high) }
    return result
  }
}

struct Player: View {
  @ObservedObject var desk: Desk
  let take: Take
  @State private var wave = Waveform()
  var body: some View {
    TimelineView(.animation(minimumInterval: 0.12, paused: desk.playing != take.id)) { _ in
      let active = desk.playing == take.id
      let position = active || desk.paused == take.id ? desk.playhead : 0
      HStack(spacing: 18) {
        Button {
          desk.play(take)
        } label: {
          Image(systemName: active ? "pause.fill" : "play.fill").font(.system(size: 17))
            .foregroundStyle(.white).frame(width: 44, height: 44).background(brand, in: Circle())
        }.buttonStyle(.plain).accessibilityLabel(active ? "Pause" : "Écouter")
        VStack(spacing: 6) {
          GeometryReader { geo in
            Canvas { context, size in
              let step = size.width / Double(wave.peaks.count)
              for (i, peak) in wave.peaks.enumerated() {
                let h = max(2, CGFloat(peak) * size.height)
                let rect = CGRect(
                  x: Double(i) * step, y: (size.height - h) / 2, width: step * 0.62, height: h)
                context.fill(
                  Path(roundedRect: rect, cornerRadius: 2),
                  with: .color(
                    Double(i) * wave.duration < position * Double(wave.peaks.count)
                      ? ocean : ink.opacity(0.54)))
              }
            }.contentShape(Rectangle()).onTapGesture { point in
              desk.play(
                take,
                from: max(0, min(wave.duration - 0.05, point.x / geo.size.width * wave.duration)))
            }
          }.frame(height: 48)
          HStack {
            Text(clockText(position))
            Spacer()
            Text(clockText(wave.duration))
          }
          .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
      }
    }.padding(.horizontal, 20).padding(.vertical, 16).background(
      paper, in: RoundedRectangle(cornerRadius: 14)
    )
    .task { wave = await Waveform.read(take) }
    .disabled(desk.recording != nil || wave.duration == 0)
  }
}

struct Detail: View {
  @ObservedObject var journal = Journal.shared
  @ObservedObject var desk: Desk
  let take: Take
  @State private var summary = true
  @State private var copied = false
  @State private var fixing = false
  var live: Bool { desk.recording == take.id }
  var busy: Bool { desk.jobs.contains(take.id) }
  var content: String { summary ? take.summary : take.transcript }

  private func field(_ key: WritableKeyPath<Take, String>) -> Binding<String> {
    Binding(
      get: { take[keyPath: key] },
      set: { value in desk.update(take.id) { $0[keyPath: key] = value } })
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 8) {
          TextField("Sans titre", text: field(\.title)).font(.system(size: 29, weight: .bold))
            .textFieldStyle(.plain)
          HStack(spacing: 12) {
            Text(take.created, format: .dateTime.day().month(.wide).year().hour().minute())
            Divider().frame(height: 13)
            Image(systemName: "folder")
            Menu(take.project.isEmpty ? "Ajouter un projet" : take.project) {
              Button("Aucun projet") { desk.file(take.id, under: "") }
              ForEach(spaces, id: \.self) { s in
                Button(s) { desk.file(take.id, under: s) }
              }
            }.menuStyle(.borderlessButton).fixedSize()
            if let nature = take.nature, !live {
              Menu {
                ForEach(Nature.allCases, id: \.self) { n in
                  Button(n.label, systemImage: n == nature ? "checkmark" : n.icon) { desk.reclassify(take.id, as: n) }
                    .disabled(n == nature)
                }
              } label: {
                Label(nature.label, systemImage: nature.icon)
              }.menuStyle(.borderlessButton).fixedSize().disabled(busy).help("Changer le type et refaire le compte rendu")
            }
            if let maybe = take.maybe, let event = Agenda.shared.event(at: take.created) {
              Button("C’était « \(maybe) » ?") {
                desk.update(take.id) {
                  $0.title = "Réunion"
                  $0.join(Meeting(event), sure: true)
                }
              }.buttonStyle(.plain).foregroundStyle(brand).lineLimit(1).help("Reprendre le titre et les participants de l’agenda")
            }
            if let place = take.place {
              Label(place, systemImage: "location").lineLimit(1)
            }
          }.foregroundStyle(.secondary)
        }
        Button("Créer une tâche", systemImage: "bell.badge") {
          journal.newTask(source: take.id, category: take.project)
        }.labelStyle(.iconOnly).buttonStyle(.plain).help("Créer une tâche")
        Menu {
          TakeMenu(desk: desk, take: take)
        } label: {
          Image(systemName: "ellipsis.circle")
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
      }
      if live {
        HStack {
          Label("Enregistrement en cours", systemImage: "waveform").foregroundStyle(signal)
          Spacer()
          Button("Ajouter un repère", systemImage: "bookmark") { desk.mark() }
          Button("Supprimer", role: .destructive) { desk.abandon() }.disabled(desk.pending)
        }.padding(20).background(paper, in: RoundedRectangle(cornerRadius: 12))
      } else {
        Player(desk: desk, take: take)
      }
      if !take.markers.isEmpty {
        ScrollView(.horizontal) {
          HStack {
            ForEach(Array(take.markers.enumerated()), id: \.offset) { _, mark in
              Button(clockText(Double(mark)), systemImage: "bookmark") {
                desk.play(take, from: Double(mark))
              }.disabled(live)
            }
          }
        }.frame(height: 28)
      }
      HStack(spacing: 24) {
        ForEach([true, false], id: \.self) { value in
          Button {
            summary = value
            copied = false
          } label: {
            Text(value ? "Synthèse" : "Transcription").font(.system(size: 15, weight: .semibold))
              .foregroundStyle(summary == value ? ink : .secondary).padding(.vertical, 12)
              .overlay(alignment: .bottom) {
                if summary == value { Capsule().fill(ocean).frame(height: 2.5) }
              }
          }.buttonStyle(.plain)
        }
        Spacer()
        if !take.transcript.isEmpty && !busy {
          Button("Corriger un mot", systemImage: "character.cursor.ibeam") { fixing = true }
            .buttonStyle(.plain).foregroundStyle(.secondary).popover(isPresented: $fixing) {
              FixWord(take: take)
            }
        }
        Button(copied ? "Copié" : "Copier", systemImage: copied ? "checkmark" : "doc.on.doc") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(content, forType: .string)
          copied = true
        }.buttonStyle(.plain).foregroundStyle(.secondary).disabled(content.isEmpty)
      }.overlay(alignment: .bottom) { Divider() }
      if desk.waiting.contains(take.id) {
        Button("En attente de ressources · Traiter maintenant") { desk.forced.insert(take.id) }
      } else if busy {
        HStack {
          ProgressView().controlSize(.small)
          Text(
            take.transcript.isEmpty
              ? "Transcription sur le Mac…" : "Traitement des pistes et de la synthèse…")
        }
      }
      if let issue = take.issue {
        Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
      }
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 20) {
          if live {
            Text("La transcription commencera à l’arrêt de la prise.").foregroundStyle(.secondary)
          } else if content.isEmpty && !busy {
            Button(take.transcript.isEmpty ? "Transcrire cette prise" : "Recalculer la synthèse") {
              desk.process(take.id)
            }
          } else if summary {
            ForEach(Array(content.split(separator: "\n").enumerated()), id: \.offset) { _, part in
              let line = String(part).trimmingCharacters(in: .whitespaces)
              let header =
                (line.hasPrefix("**") && line.hasSuffix("**")) || line.hasPrefix("#")
                || line.hasPrefix("Extraits ·") || line.hasSuffix(":")
              HStack(alignment: .firstTextBaseline, spacing: 12) {
                if !header { Circle().fill(brand).frame(width: 6, height: 6).offset(y: -3) }
                Text(
                  line.replacingOccurrences(of: "^[#*• -]+", with: "", options: .regularExpression)
                    .replacingOccurrences(of: "**", with: "")
                ).font(.system(size: header ? 14 : 16, weight: header ? .semibold : .regular))
                  .foregroundStyle(header ? Color.secondary : Color.primary).lineSpacing(5)
                  .textSelection(.enabled)
              }
            }
          } else {
            ForEach(Array(content.split(separator: "\n").enumerated()), id: \.offset) {
              index, line in
              if line.hasPrefix("["), let end = line.firstIndex(of: "]") {
                let stamp = String(line.dropFirst().prefix(while: { $0 != "]" }))
                let seconds = stamp.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                  Button(clockText(Double(seconds))) { desk.play(take, from: Double(seconds)) }
                    .font(.system(size: 12, weight: .medium, design: .monospaced)).buttonStyle(
                      .plain
                    ).foregroundStyle(ocean)
                    .disabled(desk.recording != nil)
                  VStack(alignment: .leading) {
                    if let id = take.speakers?[stamp],
                      let p = journal.entries.first(where: { $0.id == id })
                    {
                      Text(p.title).font(.caption.bold()).foregroundStyle(brand)
                    }
                    Text(
                      String(line[line.index(after: end)...]).trimmingCharacters(in: .whitespaces)
                    )
                    .textSelection(.enabled).font(.system(size: 16)).lineSpacing(7)
                  }.padding(10).background(
                    Highlight.detect(String(line))?.color.opacity(0.11) ?? .clear, in: corner)
                  Spacer()
                  Menu {
                    Button("Garder ce passage") {
                      journal.sheet = .entry(
                        Entry(
                          kind: .idea, space: take.project, source: take.id, start: seconds,
                          excerpt: take.context(index),
                          highlight: Highlight.detect(String(line)) ?? .fact))
                    }
                    Button("Créer une tâche") {
                      journal.newTask(
                        source: take.id, category: take.project, notes: take.context(index))
                    }
                    ForEach(journal.items(.person)) { p in
                      Button("Attribuer à " + p.title) {
                        desk.update(take.id) { t in
                          var names = t.speakers ?? [:]
                          names[stamp] = p.id
                          t.speakers = names
                          t.people = Array(Set((t.people ?? []) + [p.id]))
                        }
                      }
                    }
                    Button("Retirer le nom") { desk.update(take.id) { $0.speakers?[stamp] = nil } }
                  } label: {
                    Image(systemName: "ellipsis")
                  }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
              } else {
                Text(String(line)).textSelection(.enabled)
              }
            }
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }
    }.padding(32)
  }
}
