//
//  AudioRouteMonitor.swift
//  ft_ham
//
//  Created by Pablo Turrion on 11/11/26.
//

import AVFoundation
import Combine

/// Publishes the names of the audio input and output in use and follows
/// route changes. On a Mac the app always uses the system default devices,
/// so showing them tells the operator whether the radio interface is the one
/// selected in System Settings.
@MainActor
final class AudioRouteMonitor: ObservableObject {
    @Published private(set) var inputName: String?
    @Published private(set) var outputName: String?
    /// What looks wrong with the route for working a radio.
    @Published private(set) var warnings: [MacAudioRouteWarning] = []
    /// Inputs the operator can pick: built-in microphone, USB sound cards,
    /// the radio's own USB audio, headsets.
    @Published private(set) var inputOptions: [AudioInputOption] = []
    /// The picked input, or `nil` for the system's choice.
    @Published private(set) var selectedInputUID: String?

    private let session: AVAudioSession
    private var cancellable: AnyCancellable?

    init(session: AVAudioSession = .sharedInstance()) {
        self.session = session
        refresh()
        cancellable = NotificationCenter.default
            .publisher(for: AVAudioSession.routeChangeNotification, object: session)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        let route = session.currentRoute
        inputName = Self.displayName(for: route.inputs.map(\.portName))
        outputName = Self.displayName(for: route.outputs.map(\.portName))
        warnings = MacAudioRouteWarning.warnings(
            inputs: route.inputs.map(\.portType),
            outputs: route.outputs.map(\.portType)
        )
        inputOptions = (session.availableInputs ?? []).map {
            AudioInputOption(id: $0.uid, name: $0.portName)
        }
        selectedInputUID = AudioInputPreference.resolve(
            stored: AudioInputPreference.storedUID(),
            available: inputOptions.map(\.id)
        )
    }

    /// Uses `uid` as the input from now on, or the system's choice for `nil`.
    /// The engine follows through the route change this causes.
    func selectInput(uid: String?) {
        AudioInputPreference.store(uid)
        AudioInputPreference.apply(to: session)
        refresh()
        UsageAnalytics.shared.recordAction(.audioInput, .selected, source: MacUsageSource.audioInput(uid: uid))
    }

    /// Joins the port names of one direction, or `nil` when there is none.
    nonisolated static func displayName(for portNames: [String]) -> String? {
        let names = portNames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }
}

/// An audio input the operator can choose.
struct AudioInputOption: Identifiable, Equatable {
    let id: String
    let name: String
}

/// The operator's chosen audio input, kept across launches and applied each
/// time the audio session is set up. Works on iPhone, iPad and Mac: a USB
/// sound card or the radio's USB audio can be picked without changing the
/// system default.
enum AudioInputPreference {
    static let storageKey = "preferredAudioInputUID"

    static func storedUID(defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: storageKey)
    }

    static func store(_ uid: String?, defaults: UserDefaults = .standard) {
        if let uid {
            defaults.set(uid, forKey: storageKey)
        } else {
            defaults.removeObject(forKey: storageKey)
        }
    }

    /// The stored input when it is plugged in, else `nil` (system choice).
    /// An interface that is unplugged comes back on its own when plugged in
    /// again, because the stored choice is kept.
    static func resolve(stored: String?, available: [String]) -> String? {
        guard let stored, available.contains(stored) else { return nil }
        return stored
    }

    /// Sets the preferred input on the session. Failing quietly is fine:
    /// the system keeps its own choice.
    static func apply(to session: AVAudioSession, defaults: UserDefaults = .standard) {
        let ports = session.availableInputs ?? []
        let uid = resolve(stored: storedUID(defaults: defaults), available: ports.map(\.uid))
        let port = uid.flatMap { uid in ports.first { $0.uid == uid } }
        try? session.setPreferredInput(port)
    }
}

/// A Mac route that cannot work a radio: the built-in microphone hears the
/// room, not the receiver, and the built-in speakers never reach the
/// transmitter. Operators connect the radio through a USB sound card or the
/// radio's own USB audio, which macOS does not select on its own.
enum MacAudioRouteWarning: Equatable, CaseIterable {
    case builtInMicrophone
    case builtInSpeakers

    static func warnings(
        inputs: [AVAudioSession.Port],
        outputs: [AVAudioSession.Port]
    ) -> [MacAudioRouteWarning] {
        var result: [MacAudioRouteWarning] = []
        if inputs.contains(.builtInMic) { result.append(.builtInMicrophone) }
        if outputs.contains(.builtInSpeaker) { result.append(.builtInSpeakers) }
        return result
    }

    var message: LocalizedStringResource {
        switch self {
        case .builtInMicrophone:
            return "The input is the Mac's built-in microphone. It works, but it hears the room, not your radio. Choose your radio's audio interface as the input."
        case .builtInSpeakers:
            return "TX audio is going to the Mac's speakers, not to your radio. Choose your radio's audio interface as the output in System Settings > Sound."
        }
    }

    var systemImage: String {
        switch self {
        case .builtInMicrophone: return "mic.slash"
        case .builtInSpeakers: return "speaker.slash"
        }
    }
}

/// Opens the Sound pane of System Settings on a Mac.
enum MacSoundSettings {
    static let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")!
}
