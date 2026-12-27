//  DisplayFold.swift
//  Bodyweight WorkoutRandomizer

import SwiftUI

/// Where the fold of a half-folded iPhone Duo crosses a view, in the view's own coordinates.
struct DisplayFold: Equatable {
    /// The strip to keep clear. It already includes the margin iOS asks for on either side.
    let frame: CGRect

    /// True when the phone is folded like a laptop: the fold runs across, with content above and
    /// below it. False when it's folded like a book, with content on either side.
    var runsAcross: Bool { frame.width > frame.height }
}

extension GeometryProxy {
    /// The fold, while the phone is half-folded and there's useful room on both sides of it. Nil
    /// when the phone is flat or closed, on every other device, and before iOS 27.1. Read it in the
    /// GeometryReader's own body, so the layout follows the phone as it folds and unfolds.
    var displayFold: DisplayFold? {
#if os(iOS) && !targetEnvironment(macCatalyst)
        guard #available(iOS 27.1, *),
              let region = reservedRegions(kind: .division).first else { return nil }
        let fold = DisplayFold(frame: region.frame)
        // Beside another app in Split View, the fold only touches this view's edge.
        let minimumSide: CGFloat = 200
        let before = fold.runsAcross ? fold.frame.minY : fold.frame.minX
        let after = fold.runsAcross ? size.height - fold.frame.maxY : size.width - fold.frame.maxX
        return min(before, after) >= minimumSide ? fold : nil
#else
        return nil
#endif
    }
}
