//
//  CQModifierRule.swift
//  ft_ham
//

import Foundation

/// What the protocol lets a CQ carry after the word "CQ".
///
/// FT8 and FT4 pack the modifier into the 28-bit callsign field, which has
/// room for exactly two forms: three digits (`CQ 000` to `CQ 999`, by
/// convention the kHz the caller listens on) or one to four letters A to Z
/// (`CQ DX`, `CQ POTA`, `CQ TEST`). Anything else, such as a prefix like
/// `5B`, a mix like `DX1` or a slash, cannot be encoded: the encoder rejects
/// the whole message and nothing goes on the air.
enum CQModifierRule {

    /// The modifier selected in settings, resolved to what can be sent.
    enum Resolution: Equatable {
        /// No modifier selected, or "Other" with an empty custom value.
        case none
        /// A modifier the protocol can encode.
        case valid(String)
        /// A custom value the protocol cannot encode. The CQ goes out without it.
        case invalid(String)

        /// The modifier that goes on the air, if any.
        var outbound: String? {
            if case .valid(let value) = self { return value }
            return nil
        }

        /// Identifies the resolved selection in `MessageParams`, so editing a
        /// custom modifier regenerates the messages. The raw "OTHER" selection
        /// alone stays the same while the custom text changes.
        var cacheKey: String {
            switch self {
            case .none: return CQModifier.none.rawValue
            case .valid(let value): return "valid:\(value)"
            case .invalid(let value): return "invalid:\(value)"
            }
        }
    }

    enum Keys {
        static let modifier = "cqModifier"
        static let custom = "cqModifierOther"
    }

    static let maxLength = 4

    /// Returns `value` (uppercased and trimmed) if FT8/FT4 can encode it as a
    /// CQ modifier, `nil` otherwise.
    static func encodable(_ value: String) -> String? {
        let upper = value.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !upper.isEmpty else { return nil }
        let scalars = upper.unicodeScalars
        let isLetters = scalars.count <= maxLength && scalars.allSatisfy { ("A"..."Z").contains($0) }
        let isThreeDigits = scalars.count == 3 && scalars.allSatisfy { ("0"..."9").contains($0) }
        return (isLetters || isThreeDigits) ? upper : nil
    }

    /// Keeps only what can ever be part of a modifier (A to Z and 0 to 9,
    /// at most four characters) while the user types a custom one.
    static func sanitizedInput(_ value: String) -> String {
        let filtered = value.uppercased().unicodeScalars.filter {
            ("A"..."Z").contains($0) || ("0"..."9").contains($0)
        }
        return String(String.UnicodeScalarView(filtered.prefix(maxLength)))
    }

    /// Whether a non-empty custom value needs the format hint.
    static func needsFormatHint(_ customValue: String) -> Bool {
        let trimmed = customValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && encodable(trimmed) == nil
    }

    /// Resolves the stored selection (`cqModifier`, plus `cqModifierOther`
    /// when it is "OTHER") into what the CQ can carry.
    static func resolve(selection: String, custom: String) -> Resolution {
        let upper = selection.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !upper.isEmpty, upper != CQModifier.none.rawValue else { return .none }

        let raw: String
        if upper == CQModifier.other.rawValue {
            raw = custom.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            raw = upper
        }
        guard !raw.isEmpty else { return .none }
        if let value = encodable(raw) { return .valid(value) }
        return .invalid(raw)
    }

    static func resolve(from defaults: UserDefaults = .standard) -> Resolution {
        resolve(
            selection: defaults.string(forKey: Keys.modifier) ?? CQModifier.none.rawValue,
            custom: defaults.string(forKey: Keys.custom) ?? ""
        )
    }
}
