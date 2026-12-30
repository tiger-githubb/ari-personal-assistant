import Foundation

// Lancé par Tests/modele.sh : montre ce que le modèle Apple tire de conversations inventées.
// À relire à l'œil, car les réponses changent avec la version de macOS.
@main struct Modele {
  @MainActor static func main() async {
    setvbuf(stdout, nil, _IONBF, 0)
    let args = Array(CommandLine.arguments.dropFirst())
    guard let file = args.first, let text = try? String(contentsOfFile: file, encoding: .utf8) else { exit(2) }
    let started = Date()
    if ProcessInfo.processInfo.environment["ARI_TRACE"] != nil { Analyst.trace = { print("   ·", $0) } }
    var back = Backdrop(projects: [KnownProject(name: "Lumeo", aliases: ["luméo"])])
    if args.count > 1 {
      back.project = args[1]
      back.about = args.count > 2 ? args[2] : ""
      back.projects = [KnownProject(name: args[1], aliases: [])]
    }
    let study = await Analyst.study(text, back)
    print("=== \(URL(fileURLWithPath: file).lastPathComponent) · \(study.nature.label) · \(Int(Date().timeIntervalSince(started))) s")
    print("«", study.analysis.title, "»", study.analysis.failed ? "(incomplet)" : "")
    print(study.summary)
    for i in study.analysis.items { print("  [\(i.kind.rawValue)]", i.title, i.detail, i.due.map { "\($0)" } ?? "", i.project) }
  }
}
