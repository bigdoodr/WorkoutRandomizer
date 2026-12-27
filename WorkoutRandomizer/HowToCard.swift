//  HowToCard.swift
//  Bodyweight WorkoutRandomizer
//
//  "How to Do It" on the player: one tap opens the move's instructions beneath the video, with the
//  countdown still running. It stays open or closed from one move, and one workout, to the next.

import SwiftUI

struct HowToCard: View {
    /// The move the instructions are for: the current one, or the one after a rest.
    let name: String
    /// True on a rest screen, where the heading has to say which move it's about.
    var isUpcoming: Bool = false
    /// A clip to show with the instructions, for screens that don't already have one.
    var videoURL: URL? = nil
    var tint: Color = .blue
    var scale: CGFloat = 1

    @AppStorage("playerShowsHowTo", store: .appData) private var isExpanded = false

    var body: some View {
        let cues = ExerciseCatalog.shared.cues(for: name)
        if !cues.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "list.number")
                        Text(isUpcoming ? "How to Do \(name)" : "How to Do It")
                            .multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.caption.bold())
                            .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    }
                    .font(.system(size: 15 * scale, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("session.howTo")
                .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")

                if isExpanded {
                    VStack(alignment: .leading, spacing: 8 * scale) {
                        if let videoURL {
                            ExerciseDemoVideo(url: videoURL)
                                .aspectRatio(16 / 9, contentMode: .fit)
                                .background(Color.black)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .frame(maxWidth: 420)
                                .frame(maxWidth: .infinity)
                        }
                        ForEach(Array(cues.enumerated()), id: \.offset) { index, cue in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text("\(index + 1)")
                                    .font(.system(size: 15 * scale, weight: .bold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Text(cue)
                                    .font(.system(size: 16 * scale))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.bottom, 12)
                }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}
