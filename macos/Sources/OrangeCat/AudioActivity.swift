import CoreAudio
import Foundation

struct AudioActivityMonitor {
    struct Sample {
        var outputActive = false
        var otherMicrophoneActive = false
    }

    private let probe: (Bool) -> Sample
    private var nextProbe: TimeInterval = 0
    private var lastOutput: TimeInterval?
    private var observingMicrophone = false
    private(set) var isPlaying = false
    private(set) var otherMicrophoneActive = false

    init(probe: @escaping (Bool) -> Sample = AudioActivityMonitor.currentActivity) {
        self.probe = probe
    }

    mutating func update(eligible: Bool, observeMicrophone: Bool, at now: TimeInterval) {
        guard eligible else {
            nextProbe = 0
            lastOutput = nil
            observingMicrophone = false
            isPlaying = false
            otherMicrophoneActive = false
            return
        }
        if now >= nextProbe || observeMicrophone != observingMicrophone {
            nextProbe = now + 0.5
            observingMicrophone = observeMicrophone
            let state = probe(observeMicrophone)
            if state.outputActive { lastOutput = now }
            otherMicrophoneActive = observeMicrophone && state.otherMicrophoneActive
        }
        // Keep short gaps from stopping and restarting the music effect.
        isPlaying = lastOutput.map { now - $0 <= 0.85 } ?? false
    }

    static func currentActivity(observeMicrophone: Bool) -> Sample {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var list = address(kAudioHardwarePropertyProcessObjectList)
        if !AudioObjectHasProperty(system, &list) {
            // Older systems expose device-wide activity for music, without per-process input state.
            guard let device = uintProperty(kAudioHardwarePropertyDefaultOutputDevice, on: system),
                  device != kAudioObjectUnknown else { return Sample() }
            return Sample(outputActive: uintProperty(kAudioDevicePropertyDeviceIsRunningSomewhere, on: device) == 1)
        }

        var size: UInt32 = 0
        let stride = MemoryLayout<AudioObjectID>.stride
        guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr,
              size >= UInt32(stride) else { return Sample() }
        var processes = [AudioObjectID](repeating: kAudioObjectUnknown, count: Int(size) / stride)
        let status = processes.withUnsafeMutableBytes { bytes in
            AudioObjectGetPropertyData(system, &list, 0, nil, &size, bytes.baseAddress!)
        }
        guard status == noErr else { return Sample() }

        let ownPID = UInt32(bitPattern: ProcessInfo.processInfo.processIdentifier)
        let ownBundle = Bundle.main.bundleIdentifier
        var activity = Sample()
        for process in processes.prefix(Int(size) / stride) {
            if !activity.outputActive {
                activity.outputActive = uintProperty(kAudioProcessPropertyIsRunningOutput, on: process) == 1
            }
            if observeMicrophone, !activity.otherMicrophoneActive,
               uintProperty(kAudioProcessPropertyIsRunningInput, on: process) == 1,
               let pid = uintProperty(kAudioProcessPropertyPID, on: process), pid != ownPID {
                // Exclude another instance of this same app, such as an older build still running.
                activity.otherMicrophoneActive = ownBundle == nil || bundleIdentifier(on: process) != ownBundle
            }
            if activity.outputActive && (!observeMicrophone || activity.otherMicrophoneActive) { break }
        }
        return activity
    }

    private static func bundleIdentifier(on process: AudioObjectID) -> String? {
        var key = address(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        let status = AudioObjectGetPropertyData(process, &key, 0, nil, &size, &value)
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func uintProperty(_ selector: AudioObjectPropertySelector, on object: AudioObjectID) -> UInt32? {
        var key = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(object, &key, 0, nil, &size, &value)
        return status == noErr && size == MemoryLayout<UInt32>.size ? value : nil
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }
}
