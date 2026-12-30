import SwiftUI
import AVFoundation

@main struct MemoPhone: App {
    var body: some Scene { WindowGroup { Pocket() } }
}

struct Pocket: View {
    @State private var recorder: AVAudioRecorder?
    @State private var player: AVAudioPlayer?
    @State private var start = Date()
    @State private var files = [URL]()
    @State private var selection: URL?
    @State private var problem = ""
    @State private var code = ""
    @StateObject private var nearby = Nearby()
    private let folder = URL.applicationSupportDirectory.appending(path:"Prises")

    func reload() {
        files = ((try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)) ?? [])
            .filter { $0.pathExtension == "m4a" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        selection = files.first
    }

    func toggle() async {
        let session = AVAudioSession.sharedInstance()
        if let recorder {
            recorder.stop()
            self.recorder = nil
            try? session.setActive(false)
            reload()
            return
        }
        guard await AVAudioApplication.requestRecordPermission() else { problem = "Autorise le micro dans Réglages."; return }
        do {
            player?.stop()
            try session.setCategory(.playAndRecord, options:[.defaultToSpeaker])
            try session.setActive(true)
            try FileManager.default.createDirectory(at:folder, withIntermediateDirectories:true)
            var local = folder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try local.setResourceValues(values)
            let url = folder.appending(path:Date().ISO8601Format().replacingOccurrences(of:":",with:"-")+".m4a")
            guard !FileManager.default.fileExists(atPath:url.path) else { return }
            let input = try AVAudioRecorder(url:url,settings:[AVFormatIDKey:kAudioFormatMPEG4AAC,AVSampleRateKey:44100,AVNumberOfChannelsKey:1,AVEncoderBitRateKey:96000])
            guard input.record() else { problem = "Micro indisponible."; return }
            start = Date()
            recorder = input
            problem = ""
        } catch { problem = error.localizedDescription }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { Task { await toggle() } } label: {
                        VStack(spacing:14) {
                            Image(systemName:recorder == nil ? "mic.circle.fill" : "stop.circle.fill").font(.system(size:74))
                            if recorder != nil { Text(start,style:.timer).monospacedDigit() }
                            Text(recorder == nil ? "Enregistrer" : "Arrêter").bold()
                        }.frame(maxWidth:.infinity).padding()
                    }.foregroundStyle(recorder == nil ? Color.teal : .red).disabled(nearby.busy)
                    if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
                } footer: { Text("Micro de l’iPhone uniquement. Préviens les participants avant de commencer.") }
                if recorder == nil {
                    Section("Prises sur cet iPhone") {
                        ForEach(files,id:\.self) { url in
                            Button { selection = url; player?.stop() } label: {
                                HStack {
                                    Text(url.deletingPathExtension().lastPathComponent)
                                    Spacer()
                                    if selection == url { Image(systemName:"checkmark.circle.fill") }
                                }
                            }.disabled(nearby.busy)
                        }.onDelete { indices in
                            guard !nearby.busy else { return }
                            for i in indices {
                                do { try FileManager.default.removeItem(at:files[i]) }
                                catch { problem = error.localizedDescription }
                            }
                            reload()
                        }
                    }
                    if let selection {
                        HStack {
                            Button("Écouter / arrêter") {
                                if player?.isPlaying == true { player?.stop(); return }
                                do {
                                    try AVAudioSession.sharedInstance().setCategory(.playback)
                                    player = try AVAudioPlayer(contentsOf:selection)
                                    player?.play()
                                } catch { problem = error.localizedDescription }
                            }.buttonStyle(.borderless)
                            Spacer()
                            ShareLink(item:selection)
                        }
                        Section("Sur le Mac, clique sur « Recevoir de l’iPhone »") {
                            TextField("Code du Mac",text:$code).autocorrectionDisabled().textInputAutocapitalization(.characters)
                            Button(nearby.busy ? "Annuler" : "Envoyer au Mac") {
                                if nearby.busy { nearby.stop() }
                                else { nearby.send(selection,code:code.uppercased()); code = "" }
                            }.disabled(!nearby.busy && code.count != 12)
                            if !nearby.status.isEmpty { Text(nearby.status) }
                        }
                    }
                }
            }.navigationTitle("Mémo").onAppear { reload() }
            .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)) { _ in
                if let recorder, !recorder.isRecording { recorder.stop(); self.recorder = nil; reload(); problem = "Prise interrompue." }
            }
        }.tint(.teal)
    }
}
