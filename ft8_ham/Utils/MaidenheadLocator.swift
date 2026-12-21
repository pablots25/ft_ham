//
//  MaidenheadLocator.swift
//  ft_ham
//
//  Validated parts of a Maidenhead locator, for code that turns a grid into
//  coordinates. Grids reach the map and the statistics from decodes, PSK
//  Reporter, imported ADIF files and the QSO editor, so they can hold any
//  text. Working on unchecked ASCII values ("char - 65") traps on a digit or a
//  symbol, so every conversion goes through `parse` first.
//

import Foundation

struct MaidenheadLocator: Equatable {
    /// Field, 0...17 (A...R).
    let lonField: Int
    let latField: Int
    /// Square, 0...9.
    let lonSquare: Int
    let latSquare: Int
    /// Subsquare, 0...23 (a...x). Present only when both letters are valid.
    let lonSubsquare: Int?
    let latSubsquare: Int?

    /// The locator's parts, or nil when the first four characters are not a
    /// valid square. Characters 5 and 6 count only when both are a...x (any
    /// case); otherwise the locator is read as its 4-character square.
    static func parse(_ text: String) -> MaidenheadLocator? {
        let chars = Array(text.trimmingCharacters(in: .whitespaces))
        guard chars.count >= 4,
              let lonField = letterIndex(chars[0], upTo: 17),
              let latField = letterIndex(chars[1], upTo: 17),
              let lonSquare = digit(chars[2]),
              let latSquare = digit(chars[3])
        else { return nil }

        var lonSub: Int?
        var latSub: Int?
        if chars.count >= 6,
           let lon = letterIndex(chars[4], upTo: 23),
           let lat = letterIndex(chars[5], upTo: 23) {
            lonSub = lon
            latSub = lat
        }
        return MaidenheadLocator(
            lonField: lonField, latField: latField,
            lonSquare: lonSquare, latSquare: latSquare,
            lonSubsquare: lonSub, latSubsquare: latSub
        )
    }

    /// Longitude of the south-west corner, in degrees.
    var west: Double {
        var lon = Double(lonField) * 20 - 180 + Double(lonSquare) * 2
        if let lonSubsquare { lon += Double(lonSubsquare) * (5.0 / 60.0) }
        return lon
    }

    /// Latitude of the south-west corner, in degrees.
    var south: Double {
        var lat = Double(latField) * 10 - 90 + Double(latSquare)
        if let latSubsquare { lat += Double(latSubsquare) * (2.5 / 60.0) }
        return lat
    }

    /// Width in degrees: 2 for a square, 5' for a subsquare.
    var width: Double { lonSubsquare == nil ? 2.0 : 5.0 / 60.0 }
    /// Height in degrees: 1 for a square, 2.5' for a subsquare.
    var height: Double { latSubsquare == nil ? 1.0 : 2.5 / 60.0 }

    /// Centre of the square or subsquare.
    var center: (lat: Double, lon: Double) {
        (lat: south + height / 2, lon: west + width / 2)
    }

    // MARK: - Characters

    /// 0-based position of an ASCII letter (any case) when it is within
    /// `0...maxIndex`.
    private static func letterIndex(_ char: Character, upTo maxIndex: Int) -> Int? {
        guard let ascii = char.asciiValue else { return nil }
        let index: Int
        switch ascii {
        case 65...90: index = Int(ascii) - 65
        case 97...122: index = Int(ascii) - 97
        default: return nil
        }
        return index <= maxIndex ? index : nil
    }

    /// Value of an ASCII digit.
    private static func digit(_ char: Character) -> Int? {
        guard let ascii = char.asciiValue, (48...57).contains(ascii) else { return nil }
        return Int(ascii) - 48
    }
}
