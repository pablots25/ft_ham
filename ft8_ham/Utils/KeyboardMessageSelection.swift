//
//  KeyboardMessageSelection.swift
//  ft_ham
//
//  Created by Pablo Turrion on 15/11/26.
//

import Foundation

/// Moves a selection through the received messages from the keyboard, so a
/// Mac or an iPad with a keyboard can pick a station and reply without the
/// pointer. Only messages that can be replied to are selectable.
enum KeyboardMessageSelection {
    enum Direction {
        /// Toward older messages (up the list).
        case previous
        /// Toward newer messages (down the list).
        case next
    }

    static func isSelectable(_ message: FT8Message) -> Bool {
        message.allowsReply && !message.isTX && message.msgType != .internalTimestamp
    }

    /// The selection after one step. With nothing selected, or when the
    /// selected message has scrolled out of the list, it starts at the newest
    /// message. It stops at either end instead of wrapping.
    static func move(
        from current: UUID?,
        in messages: [FT8Message],
        _ direction: Direction
    ) -> UUID? {
        // An Array, not a lazy view: indices of a lazy filter are positions in
        // `messages`, so `index - 1` landed on skipped (TX or no-reply) rows.
        let ids = messages.filter(isSelectable).map(\.id)
        guard let newest = ids.last else { return nil }
        guard let current, let index = ids.firstIndex(of: current) else { return newest }
        switch direction {
        case .previous: return ids[max(index - 1, ids.startIndex)]
        case .next: return ids[min(index + 1, ids.index(before: ids.endIndex))]
        }
    }

    /// The selected message, if it is still in the list and selectable.
    static func message(for id: UUID?, in messages: [FT8Message]) -> FT8Message? {
        guard let id else { return nil }
        return messages.last { $0.id == id && isSelectable($0) }
    }
}
