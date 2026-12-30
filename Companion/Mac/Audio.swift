import AVFoundation
import CoreAudio
import FoundationModels
import Speech

struct Problem: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

// A process tap has no display/video access. The aggregate device exists only during recording.
final class SystemTrack {
  private let queue = DispatchQueue(label: "Memo.systemAudio")
  private var tap = AudioObjectID(kAudioObjectUnknown)
  private var device = AudioObjectID(kAudioObjectUnknown)
  private var io: AudioDeviceIOProcID?
  private var file: AVAudioFile?
  private var origin: UInt64?
  private var framesWritten: Int64 = 0
  private let writer = DispatchQueue(label: "Memo.encoder")

  func pause() { queue.sync { origin = nil } }
  func resume(_ seconds: Double) {
    queue.sync { origin = mach_absolute_time() &- AVAudioTime.hostTime(forSeconds: seconds) }
  }
  func beginTimeline() {
    let now = mach_absolute_time()
    queue.sync { origin = now }
  }

  // Some output devices suspend callbacks during silence. Keep both tracks on the microphone clock.
  private func append(_ pcm: AVAudioPCMBuffer, at seconds: Double) {
    guard let file else { return }
    do {
      let target = Int64(seconds * pcm.format.sampleRate)
      var missing = target - framesWritten
      if missing > Int64(pcm.format.sampleRate * 0.04) {
        guard let zero = AVAudioPCMBuffer(pcmFormat: pcm.format, frameCapacity: 8192) else {
          throw Problem("Mémoire audio insuffisante.")
        }
        zero.frameLength = zero.frameCapacity
        for b in UnsafeMutableAudioBufferListPointer(zero.mutableAudioBufferList) {
          if let data = b.mData { memset(data, 0, Int(b.mDataByteSize)) }
        }
        while missing > 0 {
          zero.frameLength = AVAudioFrameCount(min(missing, 8192))
          try file.write(from: zero)
          framesWritten += Int64(zero.frameLength)
          missing -= Int64(zero.frameLength)
        }
      }
      try file.write(from: pcm)
      framesWritten += Int64(pcm.frameLength)
    } catch {
      interruption?(error.localizedDescription)
      interruption = nil
      self.file = nil
    }
  }
  private let url: URL?
  var interruption: ((String) -> Void)?
  init(_ url: URL?) { self.url = url }

  // Open the input without a file or timeline, then release it immediately.
  static func prepareAccess() async throws {
    let track = SystemTrack(nil)
    do { try await track.start() } catch {
      await track.stop()
      throw error
    }
    await track.stop()
  }

  private func check(_ code: OSStatus) throws {
    guard code == noErr else {
      throw Problem(
        "Son du Mac indisponible (\(code)). Vérifie l’autorisation d’enregistrement audio du système dans Confidentialité et sécurité."
      )
    }
  }

  func start() async throws {
    var pid = getpid()
    var process = AudioObjectID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    var property = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
      mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    let translated = AudioObjectGetPropertyData(
      AudioObjectID(kAudioObjectSystemObject), &property,
      UInt32(MemoryLayout<pid_t>.size), &pid, &size, &process)
    let description = CATapDescription(
      stereoGlobalTapButExcludeProcesses:
        translated == noErr && process != kAudioObjectUnknown ? [process] : [])
    description.name = "Aris · Son du Mac"
    description.uuid = UUID()
    description.isPrivate = true
    description.muteBehavior = .unmuted
    try check(AudioHardwareCreateProcessTap(description, &tap))
    var asbd = AudioStreamBasicDescription()
    property.mSelector = kAudioTapPropertyFormat
    size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
    try check(AudioObjectGetPropertyData(tap, &property, 0, nil, &size, &asbd))
    guard let format = AVAudioFormat(streamDescription: &asbd) else {
      throw Problem("Format audio non pris en charge.")
    }
    let config: [String: Any] = [
      kAudioAggregateDeviceNameKey: "Aris",
      kAudioAggregateDeviceUIDKey: UUID().uuidString,
      kAudioAggregateDeviceIsPrivateKey: true,
      kAudioAggregateDeviceTapAutoStartKey: true,
      kAudioAggregateDeviceTapListKey: [
        [
          kAudioSubTapUIDKey: description.uuid.uuidString,
          kAudioSubTapDriftCompensationKey: true,
        ]
      ],
    ]
    try check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &device))
    if let url {
      file = try AVAudioFile(
        forWriting: url,
        settings: [
          AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate,
          AVNumberOfChannelsKey: format.channelCount, AVEncoderBitRateKey: 128000,
        ], commonFormat: format.commonFormat, interleaved: format.isInterleaved)
    }
    try check(
      AudioDeviceCreateIOProcIDWithBlock(&io, device, queue) { [weak self] _, input, _, _, _ in
        let now = mach_absolute_time()
        guard let self, let origin = self.origin, now >= origin,
          input.pointee.mNumberBuffers > 0, input.pointee.mBuffers.mDataByteSize > 0,
          let source = AVAudioPCMBuffer(
            pcmFormat: format, bufferListNoCopy: input, deallocator: nil),
          let pcm = source.copy() as? AVAudioPCMBuffer
        else { return }
        let elapsed =
          AVAudioTime.seconds(forHostTime: now - origin) - Double(pcm.frameLength)
          / format.sampleRate
        self.writer.async { self.append(pcm, at: elapsed) }
      })
    try check(AudioDeviceStart(device, io))
  }

  func stop() async {
    if let io {
      AudioDeviceStop(device, io)
      AudioDeviceDestroyIOProcID(device, io)
      self.io = nil
    }
    queue.sync { origin = nil }
    writer.sync {
      interruption = nil
      file = nil
    }
    if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
    if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
  }
}

struct Passage: Codable {
  let seconds: Double
  let text: String
  var line: String {
    let s = max(0, Int(seconds))
    return String(format: "[%02d:%02d:%02d] ", s / 3600, s / 60 % 60, s % 60) + text
  }
}

enum Local {
  static func transcribe(
    _ url: URL, label: String, language: String, names: [String] = []
  ) async throws -> [Passage] {
    let input = try AVAudioFile(forReading: url)
    guard input.length > 0 else { return [] }
    guard
      let locale = await SpeechTranscriber.supportedLocale(
        equivalentTo: Locale(identifier: language))
    else {
      throw Problem("Langue indisponible sur ce Mac.")
    }
    let module = SpeechTranscriber(
      locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
      try await request.downloadAndInstall()
    }
    let analyzer = SpeechAnalyzer(modules: [module])
    if !names.isEmpty {
      // Les noms du carnet et des projets aident la dictée à les écrire correctement.
      let context = AnalysisContext()
      context.contextualStrings[.general] = names
      try? await analyzer.setContext(context)
    }
    let collect = Task {
      var passages: [Passage] = []
      for try await result in module.results {
        let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
          passages.append(Passage(seconds: result.range.start.seconds, text: label + text))
        }
      }
      return passages
    }
    do {
      try await analyzer.start(inputAudioFile: input, finishAfterFile: true)
      return try await collect.value
    } catch {
      collect.cancel()
      throw error
    }
  }

  static func merge(_ lines: [Passage]) -> String {
    // Only suppress long, matching speaker bleed within the same short time window.
    var system = [String: [Double]]()
    func key(_ text: String) -> String {
      String(text.drop(while: { $0 != ":" })).lowercased().filter { $0.isLetter || $0.isNumber }
    }
    for line in lines where line.text.hasPrefix("Mac : ") {
      system[key(line.text), default: []].append(line.seconds)
    }
    return lines.sorted { $0.seconds < $1.seconds }.filter { line in
      guard line.text.hasPrefix("Micro : ") else { return true }
      let phrase = key(line.text)
      return phrase.count < 18 || system[phrase]?.contains { abs($0 - line.seconds) <= 1.5 } != true
    }.map(\.line).joined(separator: "\n")
  }

  static func digest(_ text: String) async -> String { await Analyst.digest(text) }
}

// Confine session configuration and start/stop to a serial queue, off the UI thread.
final class SelectedInput: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
  private let session = AVCaptureSession()
  private let output = AVCaptureAudioFileOutput()
  private let queue = DispatchQueue(label: "Aris.Microphone", qos: .userInitiated)
  private var finished = false
  private var waiter: CheckedContinuation<Void, Never>?
  private var started: CheckedContinuation<Void, Error>?
  var interrupted: (@Sendable (String) -> Void)?
  var seconds: Double {
    let t = output.recordedDuration.seconds
    return t.isFinite ? t : 0
  }
  var level: Double {
    let power = output.connection(with: .audio)?.audioChannels.first?.averagePowerLevel ?? -60
    return max(0, min(1, (Double(power) + 60) / 60))
  }
  func pause() { output.pauseRecording() }
  func resume() { output.resumeRecording() }
  func start(uid: String, url: URL) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      queue.async { [self] in
        do {
          guard let device = AVCaptureDevice(uniqueID: uid), device.isConnected,
            device.hasMediaType(.audio)
          else { throw Problem("Micro déconnecté. Choisis une autre source audio.") }
          let input = try AVCaptureDeviceInput(device: device)
          guard session.canAddInput(input) else { throw Problem("Ce microphone est indisponible.") }
          session.addInput(input)
          guard session.canAddOutput(output) else { throw Problem("Sortie audio indisponible.") }
          session.addOutput(output)
          output.audioSettings = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 96000,
          ]
          session.startRunning()
          guard session.isRunning else { throw Problem("Impossible de démarrer le microphone.") }
          started = continuation
          output.startRecording(to: url, outputFileType: .m4a, recordingDelegate: self)
        } catch { continuation.resume(throwing: error) }
      }
    }
  }
  func stop() async {
    await withCheckedContinuation { continuation in
      queue.async { [self] in
        if finished {
          continuation.resume()
          return
        }
        waiter = continuation
        output.stopRecording()
      }
    }
  }
  func fileOutput(
    _ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL,
    from connections: [AVCaptureConnection]
  ) {
    queue.async { [self] in
      started?.resume()
      started = nil
    }
  }
  func fileOutput(
    _ output: AVCaptureFileOutput, didFinishRecordingTo fileURL: URL,
    from connections: [AVCaptureConnection], error: Error?
  ) {
    queue.async { [self] in
      finished = true
      session.stopRunning()
      if let started {
        started.resume(throwing: error ?? Problem("Micro indisponible."))
        self.started = nil
      } else if waiter == nil || error != nil {
        interrupted?(error?.localizedDescription ?? "Micro déconnecté.")
      }
      waiter?.resume()
      waiter = nil
    }
  }
}
