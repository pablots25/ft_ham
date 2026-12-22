//
//  LandscapeControlPanel.swift
//  ft_ham
//
//  The operating controls beside the decode lists on an iPhone in landscape.
//

import SwiftUI

/// The split between the controls and the decode lists in landscape, kept out
/// of the views so it can be tested.
enum LandscapePanelLayout {
    /// The controls' share of the width.
    static let panelFraction: CGFloat = 0.42
    /// Gap between the divider and the lists.
    static let contentLeadingPadding: CGFloat = 12

    static func panelWidth(in width: CGFloat) -> CGFloat {
        max(0, width * panelFraction)
    }

    /// The width left for the lists. Panel, gap and lists never add up to
    /// more than the screen: they used to, which pushed both off its edges.
    static func contentWidth(in width: CGFloat) -> CGFloat {
        max(0, width - panelWidth(in: width) - contentLeadingPadding)
    }
}

struct LandscapeControlPanel: View {
    var body: some View {
        // The grid shows every button. At text sizes where it is too tall,
        // the buttons go back to one scrolling row.
        ViewThatFits(in: .vertical) {
            controls(.grid)
            controls(.row)
        }
        .padding(.trailing, 12)
        .frame(maxHeight: .infinity)
    }

    private func controls(_ arrangement: TransmissionButtonsBar.Arrangement) -> some View {
        VStack(spacing: 12) {
            TransmissionButtonsBar(arrangement: arrangement)
            Divider()
            // Icons only: with the button title, the status shrank until it
            // could not be read.
            QSOStatusView(density: .compact)
            MessageSelector()
        }
    }
}
