//
//  HapticManager.swift
//  Level10
//
//  Created by Dennis Beatty on 6/26/22.
//

import CoreHaptics
import UIKit

enum MeldHaptic: String, CaseIterable {
    case swellAndTap, doubleTap, softPulse

    static let preferenceKey = "meldHaptic"

    var title: String {
        switch self {
        case .swellAndTap: return "Swell & Tap"
        case .doubleTap: return "Double Tap"
        case .softPulse: return "Soft Pulse"
        }
    }

    var description: String {
        switch self {
        case .swellAndTap: return "A soft pulse with a crisp finish"
        case .doubleTap: return "Two crisp taps"
        case .softPulse: return "One gentle, sustained pulse"
        }
    }

    var events: [CHHapticEvent] {
        switch self {
        case .swellAndTap:
            return [
                event(.hapticContinuous, intensity: 0.4, sharpness: 0.25, duration: 0.18),
                event(.hapticTransient, intensity: 0.7, sharpness: 0.65, time: 0.21)
            ]
        case .doubleTap:
            return [
                event(.hapticTransient, intensity: 0.45, sharpness: 0.6),
                event(.hapticTransient, intensity: 0.75, sharpness: 0.75, time: 0.19)
            ]
        case .softPulse:
            return [event(.hapticContinuous, intensity: 0.52, sharpness: 0.15, duration: 0.24)]
        }
    }

    private func event(_ type: CHHapticEvent.EventType, intensity: Float, sharpness: Float,
                       time: TimeInterval = 0, duration: TimeInterval = 0) -> CHHapticEvent {
        CHHapticEvent(eventType: type, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
        ], relativeTime: time, duration: duration)
    }
}

struct HapticManager {
    @MainActor private static var meldEngine: CHHapticEngine?

    static func playError() {
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.error)
    }
    
    static func playLightImpact() {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
    }
    
    static func playMediumImpact() {
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
    }
    
    static func playSelectionChanged() {
        let generator = UISelectionFeedbackGenerator()
        generator.selectionChanged()
    }
    
    static func playSuccess() {
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)
    }
    
    @MainActor
    static func playMeld() {
        let preference = UserDefaults.standard.string(forKey: MeldHaptic.preferenceKey)
        playMeld(preference.flatMap(MeldHaptic.init(rawValue:)) ?? .swellAndTap)
    }

    @MainActor
    static func playMeld(_ cue: MeldHaptic) {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }

        do {
            let engine: CHHapticEngine
            if let meldEngine {
                engine = meldEngine
            } else {
                engine = try CHHapticEngine()
                engine.playsHapticsOnly = true
                engine.isAutoShutdownEnabled = true
                meldEngine = engine
            }

            let pattern = try CHHapticPattern(events: cue.events, parameters: [])
            try engine.start()
            try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        } catch {
            meldEngine = nil
            playMediumImpact()
        }
    }

    static func playWarning() {
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.warning)
    }
}
