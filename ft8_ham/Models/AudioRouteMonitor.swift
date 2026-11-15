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
    }

    /// Joins the port names of one direction, or `nil` when there is none.
    nonisolated static func displayName(for portNames: [String]) -> String? {
        let names = portNames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return names.isEmpty ? nil : names.joined(separator: ", ")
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
            return "The input is the Mac's built-in microphone, so FT Ham can't hear your radio. Choose your radio's audio interface as the input in System Settings > Sound."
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
