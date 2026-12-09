import AudioToolbox
import CoreAudio
import Foundation

/// Captures only the music apps' audio output (Spotify, Apple Music) using a Core Audio process tap (macOS 14.4+).
/// The apps keep playing normally; we just get a copy of the samples.
final class PlayerAudioTap {
    private let ring: SampleRing
    private let queue = DispatchQueue(label: "TouchBarWave.tap", qos: .userInteractive)
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?

    private(set) var tappedProcesses: [AudioObjectID] = []
    private(set) var sampleRate: Double = 48_000

    init(ring: SampleRing) {
        self.ring = ring
    }

    deinit { stop() }

    /// Core Audio process objects for an app and all its helper processes (Spotify plays through "com.spotify.client.helper").
    static func processes(bundleID: String) -> [AudioObjectID] {
        CA.objectIDs(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
            .filter { CA.string($0, kAudioProcessPropertyBundleID)?.hasPrefix(bundleID) == true }
            .sorted()
    }

    static func isPlaying(_ processes: [AudioObjectID]) -> Bool {
        processes.contains { CA.value($0, kAudioProcessPropertyIsRunningOutput, default: UInt32(0)) != 0 }
    }

    func start(processes: [AudioObjectID]) throws {
        stop()
        guard !processes.isEmpty else { return }

        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.uuid = UUID()
        description.muteBehavior = .unmuted
        description.isPrivate = true
        description.name = "TouchBarWave music tap"
        try check(AudioHardwareCreateProcessTap(description, &tapID), "Create process tap")

        let format = CA.value(tapID, kAudioTapPropertyFormat, default: AudioStreamBasicDescription())
        if format.mSampleRate > 0 { sampleRate = format.mSampleRate }

        let outputDevice = CA.value(
            AudioObjectID(kAudioObjectSystemObject),
            kAudioHardwarePropertyDefaultSystemOutputDevice,
            default: AudioObjectID(kAudioObjectUnknown)
        )
        guard let outputUID = CA.string(outputDevice, kAudioDevicePropertyDeviceUID) else {
            stop()
            throw CoreAudioError(what: "Read default output device", status: kAudioHardwareBadDeviceError)
        }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "TouchBarWave Tap",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        do {
            try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID), "Create aggregate device")

            let ring = self.ring
            try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { _, input, _, _, _ in
                ring.write(UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)))
            }, "Create IO proc")
            try check(AudioDeviceStart(aggregateID, procID), "Start device")
        } catch {
            stop()
            throw error
        }
        tappedProcesses = processes
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
        }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        tappedProcesses = []
    }
}
