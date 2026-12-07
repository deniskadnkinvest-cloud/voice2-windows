import AVFoundation
import CoreAudio

// Stream live audio to TinyASR and keep a recoverable recording until transcription succeeds.
final class Recorder {
    struct Recording {
        let url: URL
        fileprivate let session: Session
        fileprivate let finalized: DispatchGroup
        fileprivate let meter: PeakMeter

        var peak: Float { meter.peak }
        func cancelRecognition() { session.cancel() }

        func transcribe() async -> String? {
            if let streaming = session.stream { return await streaming.finish() }
            guard !Task.isCancelled, FileManager.default.isReadableFile(atPath: url.path),
                  let worker = StreamingRecognition.startIfInstalled() else { return nil }
            session.setWorker(worker)
            return await worker.finish(recording: url)
        }

        func waitUntilFinalized() async -> Bool {
            let group = finalized
            return await withCheckedContinuation { continuation in
                let deadline = DispatchTime.now() + 2
                DispatchQueue.global().async {
                    continuation.resume(returning: group.wait(timeout: deadline) == .success)
                }
            }
        }

    }

    static var recoveryDirectory: URL {
        URL.applicationSupportDirectory.appendingPathComponent("VoiceTuT/Recovery", isDirectory: true)
    }

    private var previousFinalization: DispatchGroup?
    var isFinalizing: Bool { previousFinalization?.wait(timeout: .now()) == .timedOut }

    private(set) var currentURL: URL?
    fileprivate final class Session: @unchecked Sendable {
        private let lock = NSLock()
        private var worker: StreamingRecognition?
        private var cancelled = false
        var stream: StreamingRecognition? { lock.withLock { worker } }

        func setWorker(_ worker: StreamingRecognition?) {
            let shouldCancel = lock.withLock {
                self.worker = worker
                return cancelled
            }
            if shouldCancel { worker?.cancel() }
        }

        func cancel() {
            let worker = lock.withLock {
                cancelled = true
                return self.worker
            }
            worker?.cancel()
        }
    }

    private var session = Session()

    // Серийная очередь для ВСЕХ операций AVAudioEngine/CoreAudio — никогда не main.
    private let audioQueue = DispatchQueue(label: "com.voicetut.audio", qos: .userInitiated)

    // AVAudioEngine path
    private var engine: AVAudioEngine?
    private var audioFile: AVAudioFile?
    private var converter: AVAudioConverter?

    // Fallback / default path
    private var legacyRecorder: AVAudioRecorder?
    private var fallbackMeter: DispatchSourceTimer?

    fileprivate final class PeakMeter {
        private let lock = NSLock()
        private var maximum: Float = -160

        var peak: Float { lock.withLock { maximum } }

        func update(_ peak: Float) {
            lock.withLock { maximum = max(maximum, peak) }
        }
    }

    private var meter = PeakMeter()

    /// A nil device uses the system microphone.
    func start(device: @escaping @Sendable () -> (AudioDeviceID?, String)) -> Bool {
        guard !isFinalizing else { return false }
        let directory = Self.recoveryDirectory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            return false
        }
        let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("wav")
        currentURL = url
        let meter = PeakMeter()
        self.meter = meter
        let session = Session()
        self.session = session

        audioQueue.async { [self] in
            let (deviceID, label) = device()
            print("[Recorder] Input: \(label)")
            let streaming = StreamingRecognition.startIfInstalled()
            session.setWorker(streaming)
            if (deviceID != nil || streaming != nil),
               startEngine(url: url, deviceID: deviceID, recognition: streaming, meter: meter) {
                return
            }
            streaming?.cancel()
            session.setWorker(nil)
            guard let recorder = startLegacy(url: url) else { return }
            legacyRecorder = recorder
            let timer = DispatchSource.makeTimerSource(queue: audioQueue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(100))
            timer.setEventHandler { [weak recorder] in
                guard let recorder else { return }
                recorder.updateMeters()
                meter.update(recorder.peakPower(forChannel: 0))
            }
            fallbackMeter = timer
            timer.resume()
        }
        return true
    }

    // MARK: - AVAudioEngine path (выполняется ТОЛЬКО на audioQueue)

    private func startEngine(
        url: URL, deviceID: AudioDeviceID?, recognition: StreamingRecognition?, meter: PeakMeter
    ) -> Bool {
        let engine = AVAudioEngine()
        let input = engine.inputNode

        if let deviceID, let unit = input.audioUnit {
            var id = deviceID
            let st = AudioUnitSetProperty(
                unit, kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global, 0,
                &id, UInt32(MemoryLayout<AudioDeviceID>.size)
            )
            if st != noErr { print("[Recorder] setDevice failed: \(st)") }
        }

        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.channelCount > 0, inFormat.sampleRate > 0 else {
            print("[Recorder] invalid input format")
            return false
        }
        guard let outFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false
        ), let conv = AVAudioConverter(from: inFormat, to: outFormat) else {
            return false
        }

        let fileSettings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let file: AVAudioFile
        do {
            file = try AVAudioFile(
                forWriting: url, settings: fileSettings,
                commonFormat: .pcmFormatFloat32, interleaved: false
            )
        } catch {
            print("[Recorder] AVAudioFile failed: \(error)")
            return false
        }

        self.converter = conv
        self.audioFile = file

        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { [weak self] buffer, _ in
            self?.processTapBuffer(buffer, inFormat: inFormat, outFormat: outFormat, recognition: recognition, meter: meter)
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            print("[Recorder] engine.start failed: \(error)")
            input.removeTap(onBus: 0)
            self.converter = nil
            self.audioFile = nil
            return false
        }
        self.engine = engine
        print("[Recorder] Engine started")
        return true
    }

    private func processTapBuffer(
        _ buffer: AVAudioPCMBuffer, inFormat: AVAudioFormat, outFormat: AVAudioFormat,
        recognition: StreamingRecognition?, meter: PeakMeter
    ) {
        guard let conv = converter, let file = audioFile else { return }
        let ratio = outFormat.sampleRate / inFormat.sampleRate
        let cap = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 1024)
        guard let outBuf = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: cap) else { return }

        var consumed = false
        var err: NSError?
        let status = conv.convert(to: outBuf, error: &err) { _, inStatus in
            if consumed { inStatus.pointee = .noDataNow; return nil }
            consumed = true; inStatus.pointee = .haveData; return buffer
        }
        guard status != .error, outBuf.frameLength > 0 else { return }

        if let ch = outBuf.floatChannelData {
            let n = Int(outBuf.frameLength)
            var maxAbs: Float = 0
            let p = ch[0]
            for i in 0..<n { let v = abs(p[i]); if v > maxAbs { maxAbs = v } }
            let db = maxAbs > 0 ? 20 * log10(maxAbs) : -160
            meter.update(db)
            recognition?.append(p, count: n)
        }
        try? file.write(from: outBuf)
    }

    // MARK: - Default AVAudioRecorder path

    private func startLegacy(url: URL) -> AVAudioRecorder? {
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatLinearPCM),
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        do {
            let r = try AVAudioRecorder(url: url, settings: settings)
            r.isMeteringEnabled = true
            return r.record() ? r : nil
        } catch {
            print("[Recorder] legacy failed: \(error)")
            return nil
        }
    }

    // MARK: - Public

    func stop() -> Recording? {
        guard let url = currentURL else { return nil }
        currentURL = nil
        let finalized = DispatchGroup()
        previousFinalization = finalized
        let meter = self.meter
        finalized.enter()
        audioQueue.async { [self] in
            defer { finalized.leave() }
            if let engine {
                engine.inputNode.removeTap(onBus: 0)
                engine.stop()
            }
            engine = nil
            converter = nil
            audioFile = nil
            fallbackMeter?.cancel()
            fallbackMeter = nil
            if let legacyRecorder {
                legacyRecorder.updateMeters()
                meter.update(legacyRecorder.peakPower(forChannel: 0))
                legacyRecorder.stop()
            }
            legacyRecorder = nil
        }
        return Recording(url: url, session: session, finalized: finalized, meter: meter)
    }
}
