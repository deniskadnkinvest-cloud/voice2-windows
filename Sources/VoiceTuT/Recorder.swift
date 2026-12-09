import AVFoundation
import CoreAudio
import CoreMedia
import OSLog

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
            guard !Task.isCancelled, !session.isCancelled else { return nil }
            if let streaming = session.stream {
                if let text = await streaming.finish() { return text }
                guard !Task.isCancelled, !session.isCancelled else { return nil }
                Recorder.diagnostics.notice("Live recognition failed; retrying from the saved audio")
            }
            let duration: Double
            do {
                let file = try AVAudioFile(forReading: url)
                duration = Double(file.length) / file.processingFormat.sampleRate
                guard duration.isFinite, duration > 0 else {
                    Recorder.diagnostics.error("Saved recording has no audio frames")
                    return nil
                }
            } catch {
                Recorder.diagnostics.error("Could not open saved audio for recognition")
                return nil
            }
            guard !Task.isCancelled, let worker = session.startFileRecognition() else { return nil }
            // Allow for long recordings and slower Macs while keeping cancellation available.
            return await worker.finish(recording: url, timeoutSeconds: max(90, 60 + 4 * duration))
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

    static func hasAudioFrames(at url: URL) -> Bool {
        guard let file = try? AVAudioFile(forReading: url) else { return false }
        return file.length > 0
    }

    private static let diagnostics = Logger(subsystem: "com.voicetut.local", category: "dictation")

    static var recoveryDirectory: URL {
        URL.applicationSupportDirectory.appendingPathComponent("VoiceTuT/Recovery", isDirectory: true)
    }

    private var previousFinalization: DispatchGroup?
    var isFinalizing: Bool { previousFinalization?.wait(timeout: .now()) == .timedOut }

    func recoveredRecording(from url: URL) -> Recording {
        Recording(url: url, session: Session(), finalized: previousFinalization ?? DispatchGroup(), meter: PeakMeter())
    }

    private(set) var currentURL: URL?
    fileprivate final class Session: @unchecked Sendable {
        private let lock = NSLock()
        private var worker: StreamingRecognition?
        private var cancelled = false
        var stream: StreamingRecognition? { lock.withLock { worker } }
        var isCancelled: Bool { lock.withLock { cancelled } }

        func setWorker(_ worker: StreamingRecognition?) {
            let shouldCancel = lock.withLock {
                self.worker = worker
                return cancelled
            }
            if shouldCancel { worker?.cancel() }
        }

        func startFileRecognition() -> StreamingRecognition? {
            lock.withLock {
                guard !cancelled, !Task.isCancelled, let newWorker = StreamingRecognition.startIfInstalled() else { return nil }
                worker = newWorker
                return newWorker
            }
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

    private var engine: AVAudioEngine?
    private var deviceSession: AVCaptureSession?
    private var deviceDelegate: DeviceCaptureDelegate?
    private var streamingCapture: StreamingCapture?
    private let captureOutputQueue = DispatchQueue(label: "com.voicetut.device-audio", qos: .userInitiated)

    private final class StreamingCapture {
        private let lock = NSLock()
        private var file: AVAudioFile?
        private var converter: AVAudioConverter?
        private var hasReceivedAudio = false
        private var reportedWriteError = false

        init(file: AVAudioFile) { self.file = file }

        func close(onlyIfEmpty: Bool = false) -> Bool {
            lock.withLock {
                if onlyIfEmpty && hasReceivedAudio { return false }
                file = nil
                converter = nil
                return true
            }
        }

        func append(_ buffer: AVAudioPCMBuffer, output: AVAudioFormat,
                    recognition: StreamingRecognition?, meter: PeakMeter) {
            lock.withLock {
                guard let file, buffer.format.sampleRate > 0 else { return }
                if converter?.inputFormat != buffer.format {
                    converter = AVAudioConverter(from: buffer.format, to: output)
                }
                guard let converter else { return }
                let ratio = output.sampleRate / buffer.format.sampleRate
                let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 1024)
                guard let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return }
                var consumed = false
                let status = converter.convert(to: converted, error: nil) { _, inputStatus in
                    if consumed { inputStatus.pointee = .noDataNow; return nil }
                    consumed = true
                    inputStatus.pointee = .haveData
                    return buffer
                }
                guard status != .error, converted.frameLength > 0,
                      let samples = converted.floatChannelData?[0] else { return }
                hasReceivedAudio = true
                do {
                    try file.write(from: converted)
                } catch {
                    if !reportedWriteError {
                        reportedWriteError = true
                        Recorder.diagnostics.error("Could not write captured audio (code \((error as NSError).code, privacy: .public))")
                    }
                }

                let count = Int(converted.frameLength)
                var maximum: Float = 0
                for index in 0..<count { maximum = max(maximum, abs(samples[index])) }
                meter.update(maximum > 0 ? 20 * log10(maximum) : -160)
                recognition?.append(samples, count: count)
            }
        }
    }

    private final class DeviceCaptureDelegate: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
        private let receive: (AVAudioPCMBuffer) -> Void

        init(receive: @escaping (AVAudioPCMBuffer) -> Void) { self.receive = receive }

        func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer,
                           from connection: AVCaptureConnection) {
            let count = CMSampleBufferGetNumSamples(sample)
            guard count > 0, count <= Int(Int32.max),
                  let description = CMSampleBufferGetFormatDescription(sample),
                  let stream = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
                  stream.mFormatID == kAudioFormatLinearPCM, stream.mSampleRate.isFinite,
                  stream.mSampleRate > 0, stream.mChannelsPerFrame > 0,
                  let buffer = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(cmAudioFormatDescription: description),
                                               frameCapacity: AVAudioFrameCount(count)) else { return }
            buffer.frameLength = AVAudioFrameCount(count)
            guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count),
                                                              into: buffer.mutableAudioBufferList) == noErr else { return }
            receive(buffer)
        }
    }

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
    func start(device: @escaping @Sendable () -> (AudioDeviceID?, String),
               onCaptureFailure: @escaping @Sendable () -> Void) -> Bool {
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
            if let capture = makeStreamingCapture(at: url), let format = Self.outputFormat {
                let receive: (AVAudioPCMBuffer) -> Void = { buffer in
                    capture.append(buffer, output: format, recognition: streaming, meter: meter)
                }
                // Selecting a different device after constructing AVAudioEngine can leave
                // its graph using the Bluetooth default device's previous format.
                let started: Bool
                if let deviceID {
                    started = startDeviceSession(deviceID: deviceID, receive: receive)
                        || startEngine(deviceID: deviceID, receive: receive)
                } else {
                    started = startEngine(deviceID: nil, receive: receive)
                        || startDeviceSession(deviceID: nil, receive: receive)
                }
                if started {
                    streamingCapture = capture
                    audioQueue.asyncAfter(deadline: .now() + 1.5) { [self] in
                        guard streamingCapture === capture else { return }
                        if deviceSession != nil { captureOutputQueue.sync {} }
                        guard capture.close(onlyIfEmpty: true) else { return }
                        Self.diagnostics.error("Streaming audio capture delivered no frames; switching to the system recorder")
                        stopStreamingCapture()
                        streaming?.cancel()
                        session.setWorker(nil)
                        startSystemRecorder(url: url, meter: meter, onFailure: onCaptureFailure)
                    }
                    return
                }
                _ = capture.close()
            }
            streaming?.cancel()
            session.setWorker(nil)
            startSystemRecorder(url: url, meter: meter, onFailure: onCaptureFailure)
        }
        return true
    }

    private static let outputFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false
    )

    private func startEngine(deviceID: AudioDeviceID?, receive: @escaping (AVAudioPCMBuffer) -> Void) -> Bool {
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

        let hardwareFormat = input.inputFormat(forBus: 0)
        guard hardwareFormat.sampleRate > 0, hardwareFormat.channelCount > 0 else { return false }
        input.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, _ in receive(buffer) }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            let code = (error as NSError).code
            Self.diagnostics.error("Streaming audio capture failed to start (code \(code, privacy: .public))")
            input.removeTap(onBus: 0)
            return false
        }
        self.engine = engine
        Self.diagnostics.notice("Audio capture started using the streaming engine")
        return true
    }

    private func startDeviceSession(deviceID: AudioDeviceID?, receive: @escaping (AVAudioPCMBuffer) -> Void) -> Bool {
        let device: AVCaptureDevice?
        if let deviceID {
            device = AudioDevices.uid(for: deviceID).flatMap(AVCaptureDevice.init(uniqueID:))
        } else {
            device = AVCaptureDevice.default(for: .audio)
        }
        guard let device, device.hasMediaType(.audio) else { return false }
        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: device)
        } catch {
            let code = (error as NSError).code
            Self.diagnostics.error("Could not open direct microphone input (code \(code, privacy: .public))")
            return false
        }

        let session = AVCaptureSession()
        let output = AVCaptureAudioDataOutput()
        let delegate = DeviceCaptureDelegate(receive: receive)
        output.setSampleBufferDelegate(delegate, queue: captureOutputQueue)
        guard session.canAddInput(input) else { return false }
        session.addInput(input)
        guard session.canAddOutput(output) else { return false }
        session.addOutput(output)
        session.startRunning()
        guard session.isRunning else { return false }
        deviceSession = session
        deviceDelegate = delegate
        Self.diagnostics.notice("Audio capture started using a direct streaming microphone")
        return true
    }

    private func makeStreamingCapture(at url: URL) -> StreamingCapture? {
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
            Self.diagnostics.error("Could not open recording file (code \((error as NSError).code, privacy: .public))")
            return nil
        }
        return StreamingCapture(file: file)
    }

    private func stopStreamingCapture() {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        if let deviceSession {
            deviceSession.stopRunning()
            captureOutputQueue.sync {}
        }
        deviceSession = nil
        deviceDelegate = nil
        _ = streamingCapture?.close()
        streamingCapture = nil
    }

    // MARK: - Default AVAudioRecorder path

    private func startSystemRecorder(url: URL, meter: PeakMeter, onFailure: () -> Void) {
        if FileManager.default.fileExists(atPath: url.path), Self.hasAudioFrames(at: url) {
            Self.diagnostics.notice("Preserving partial audio instead of restarting capture")
            onFailure()
            return
        }
        guard let recorder = startLegacy(url: url) else {
            Self.diagnostics.error("Audio capture failed to start on both recording paths")
            onFailure()
            return
        }
        Self.diagnostics.notice("Audio capture started using the system recorder")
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
            Self.diagnostics.error("System recorder failed to start (code \((error as NSError).code, privacy: .public))")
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
            stopStreamingCapture()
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
