//  MacFormStyle.swift
//  Bodyweight WorkoutRandomizer
//
//  Mac-only layout fixes for forms and sheets. Both are no-ops on iPhone and iPad.

import SwiftUI

extension View {
    /// On the Mac a Form defaults to a two-column layout that pushes labels into a narrow left
    /// column and crowds sheets ("Description (optional)" gets clipped). Use the grouped layout
    /// iPhone and iPad already show.
    @ViewBuilder
    func groupedFormOnMac() -> some View {
#if os(macOS)
        formStyle(.grouped)
#else
        self
#endif
    }

    /// Mac sheets size to their content, which leaves a grouped form cramped and a List with
    /// no rows on screen at all (a List has no height of its own). iOS ignores this.
    @ViewBuilder
    func macSheetSize(minWidth: CGFloat, minHeight: CGFloat) -> some View {
#if os(macOS)
        frame(minWidth: minWidth, minHeight: minHeight)
#else
        self
#endif
    }
}
