//
//  VoiceCapture.swift
//  PokiWatch
//
//  Recording on the wrist. From Harbor's watch (itself from PokeWatch, 2026-08): watchOS has no
//  Speech framework, so nothing can transcribe here — the watch captures and the phone transcribes.
//

import AVFoundation
import Foundation
import Observation

/// Records while your thumb is down, and hands back the file when you let go.
///
/// The recording is 16 kHz mono AAC on purpose: the phone's Speech recogniser is happy at 16 kHz,
/// and mono at that rate is roughly 2 KB a second — a five-second ask is 10 KB across to the phone.
@Observable
final class VoiceCapture {
    private(set) var isRecording = false
    /// How loud you are, 0…1, sampled while recording.
    private(set) var level: Double = 0

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var meterTask: Task<Void, Never>?

    /// Where the clip lands. A fresh name every time: two recorders never share one — when the
    /// always-on ear's window is cut short by a thumb going down, finishing or discarding either
    /// clip can't replace the other before it crosses to the phone.
    @ObservationIgnored private var fileURL: URL?

    enum Permission { case granted, denied, unasked }

    var permission: Permission {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: .granted
        case .denied: .denied
        default: .unasked
        }
    }

    /// Asks once, the first time. watchOS shows the system prompt; a denial is permanent until the
    /// user changes it in Settings.
    func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    /// Begin. Returns false if the mic isn't ours to use.
    @discardableResult
    func start() -> Bool {
        guard !isRecording else { return true }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .default)
            try session.setActive(true)

            let url = FileManager.default.temporaryDirectory.appending(path: "poki-utterance-\(UUID().uuidString).m4a")
            let recorder = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 16_000.0,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
            ])
            recorder.isMeteringEnabled = true
            guard recorder.record() else { return false }

            self.recorder = recorder
            fileURL = url
            isRecording = true
            startMetering()
            return true
        } catch {
            stopSession()
            return false
        }
    }

    /// Stop, and hand back what was said — or `nil` if there was nothing usable.
    ///
    /// This has to be async: `stop()` returns immediately but the AAC file is finalised on another
    /// thread. Handing the URL straight to the uploader read a half-written — sometimes zero-byte —
    /// file. So wait for the size to settle before calling the clip finished.
    func finish() async -> URL? {
        guard let recorder, isRecording, let url = fileURL else { return nil }

        let duration = recorder.currentTime
        recorder.stop()
        self.recorder = nil
        fileURL = nil
        isRecording = false
        meterTask?.cancel()
        meterTask = nil
        level = 0
        stopSession()

        guard duration >= 0.4 else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }

        var previous = -1
        for _ in 0..<20 {
            let size = fileSize(url)
            if size > 0 && size == previous { return url }
            previous = size
            try? await Task.sleep(for: .milliseconds(50))
        }
        return previous > 0 ? url : nil
    }

    /// How loud it was at its loudest since `start`, 0…1 — for the always-on listener, which ships
    /// only the windows somebody spoke in. Read after `finish`, before the next `start`.
    private(set) var peak: Double = 0

    private func fileSize(_ url: URL) -> Int {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? Int) ?? 0
    }

    /// Throw the clip away without sending.
    func discard() async {
        guard let url = await finish() else { return }
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: Level

    private func startMetering() {
        peak = 0
        meterTask = Task { @MainActor [weak self] in
            while !Task.isCancelled, let recorder = self?.recorder {
                recorder.updateMeters()
                // −50 dB is effectively silence on a watch mic, so that's the floor.
                let db = Double(recorder.averagePower(forChannel: 0))
                let normalised = max(0, min(1, (db + 50) / 50))
                self?.level = normalised
                self?.peak = max(self?.peak ?? 0, normalised)
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func stopSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
