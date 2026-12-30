//  NextMovePreview.swift
//  Bodyweight WorkoutRandomizer
//
//  The next exercise's clip, muted and looping, shown on compact players for the last seconds
//  before it starts (`SessionPresentation.previewsNext`). The roomy layout's Up Next card already
//  plays it throughout.

import SwiftUI

struct NextMovePreview: View {
    let name: String
    var note: String? = nil
    let videoURL: URL

    var body: some View {
        #if os(iOS)
        UpNextCard(name: name, note: note, videoURL: videoURL, scale: 0.85, loops: true)
        #else
        HStack(spacing: 12) {
            ExerciseDemoVideo(url: videoURL)
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(width: 200)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 4) {
                Text("UP NEXT")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(name).font(.title3.bold())
                if let note {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: 520)
        .background(.gray.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        #endif
    }
}
