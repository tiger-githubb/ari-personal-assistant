import AppKit
import SwiftUI

// Rend les écrans de l'app en PNG, avec les données de demo.py. Lancé par Tests/captures.sh.
@main struct Captures {
  @MainActor static func main() {
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
      let desk = Desk.shared, journal = Journal.shared
      let size = NSSize(width: 1280, height: 830)
      @MainActor func shoot<V: View>(_ name: String, dark: Bool = true, size: NSSize, _ view: V) async {
        let window = NSWindow(
          contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
          styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(
          rootView: view.environment(\.locale, Locale(identifier: "fr_FR"))
            .environment(\.colorScheme, dark ? .dark : .light)
            .background(Color(nsColor: .windowBackgroundColor)))
        window.contentView = host
        window.orderBack(nil)
        try? await Task.sleep(for: .milliseconds(1500))
        let pixels = NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        pixels.size = size
        host.cacheDisplay(in: host.bounds, to: pixels)
        try? pixels.representation(using: .png, properties: [:])?.write(
          to: out.appending(path: name + ".png"))
        window.orderOut(nil)
        print(name)
      }
      let meeting = desk.takes.first { $0.title.hasPrefix("Point client") }
      desk.selected = meeting?.id
      await shoot("aujourdhui", size: size, Library(desk: desk))
      await shoot("aujourdhui-clair", dark: false, size: size, Library(desk: desk))
      journal.go(.audio)
      await shoot("enregistrements", size: size, Library(desk: desk))
      journal.go(.note, meeting?.id)
      await shoot("prise", size: size, Library(desk: desk))
      journal.go(.people, journal.items(.person).first { $0.title.hasPrefix("Camille") }?.id)
      await shoot("personne", size: size, Library(desk: desk))
      journal.go(.ideas, journal.items(.idea).first?.id)
      await shoot("idees", size: size, Library(desk: desk))
      journal.go(.tasks)
      await shoot("taches", size: size, Library(desk: desk))
      await shoot("point", size: NSSize(width: 600, height: 620), BriefSheet(moment: .morning))
      exit(0)
    }
    app.run()
  }
}
