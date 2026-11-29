//  IntentionCoach.swift
//  Bodyweight WorkoutRandomizer
//
//  The heart-rate nudges a generated workout shows above the controls ("Sweet spot — you're
//  torching fat right now!"). Moved out of WorkoutPlayerView unchanged: the messages, the 3-minute
//  Zone 4–5 safety nudge and the banner's look are the same.

import SwiftUI

enum IntentionCoach {
    // Zones 4-5 are meant for short bursts (per standard HR zone guidance: Zone 5 is
    // "unsustainable for more than 1-3 minutes", Zone 4 is "only short phases possible").
    // Once a continuous high-intensity streak crosses this, stop cheering the user on
    // and nudge them to recover instead — regardless of intention.
    static let highIntensitySafetyThresholdSeconds = 180

    static func payload(intention: WorkoutIntention, zone: String, heartRate hr: Double,
                        highIntensityStreakSeconds: Int) -> IntentionBannerPayload? {

        if (zone == "Zone 4" || zone == "Zone 5")
            && highIntensityStreakSeconds >= Self.highIntensitySafetyThresholdSeconds {
            return IntentionBannerPayload(
                message: "You've been pushing hard for a while — ease back to recover before your next push.",
                icon: "arrow.down.heart.fill",
                tone: .nudgeDown
            )
        }

        switch (intention, zone) {

        // Fat Burn
        case (.fatBurn, "Zone 1"):
            return IntentionBannerPayload(message: "Pick up the pace — your fat-burn zone is just ahead!", icon: "hare.fill", tone: .nudgeUp)
        case (.fatBurn, "Zone 2"), (.fatBurn, "Zone 3"):
            return IntentionBannerPayload(message: "Sweet spot — you're torching fat right now! 🔥", icon: "flame.fill", tone: .positive)
        case (.fatBurn, "Zone 4"), (.fatBurn, "Zone 5"):
            return IntentionBannerPayload(message: "Ease up a little — you're burning carbs, not fat.", icon: "tortoise.fill", tone: .nudgeDown)

        // Cardio Endurance
        case (.cardioEndurance, "Zone 1"):
            return IntentionBannerPayload(message: "Push harder to build your aerobic base!", icon: "arrow.up.circle.fill", tone: .nudgeUp)
        case (.cardioEndurance, "Zone 2") where hr < 110:
            return IntentionBannerPayload(message: "A bit more effort will grow your aerobic capacity!", icon: "arrow.up.circle.fill", tone: .nudgeUp)
        case (.cardioEndurance, "Zone 3"), (.cardioEndurance, "Zone 4"):
            return IntentionBannerPayload(message: "Aerobic engine firing — building real endurance! 💪", icon: "heart.fill", tone: .positive)
        case (.cardioEndurance, "Zone 5"):
            return IntentionBannerPayload(message: "Incredible effort! Your cardiovascular fitness is skyrocketing!", icon: "star.fill", tone: .positive)

        // Strength / Power
        case (.strengthPower, "Zone 1"), (.strengthPower, "Zone 2"):
            return IntentionBannerPayload(message: "Power lives in Zone 4+ — channel that energy!", icon: "arrow.up.circle.fill", tone: .nudgeUp)
        case (.strengthPower, "Zone 3"):
            return IntentionBannerPayload(message: "Getting there — push for that extra burst!", icon: "arrow.up.circle.fill", tone: .nudgeUp)
        case (.strengthPower, "Zone 4"), (.strengthPower, "Zone 5"):
            return IntentionBannerPayload(message: "POWER MODE — you're absolutely CRUSHING it! 💪", icon: "bolt.fill", tone: .positive)

        // General Fitness
        case (.generalFitness, "Zone 1"):
            return IntentionBannerPayload(message: "A little more effort will give your fitness a real boost!", icon: "arrow.up.circle.fill", tone: .nudgeUp)
        case (.generalFitness, "Zone 2"), (.generalFitness, "Zone 3"):
            return IntentionBannerPayload(message: "Perfect pace — you're right where you want to be!", icon: "checkmark.circle.fill", tone: .positive)
        case (.generalFitness, "Zone 4"), (.generalFitness, "Zone 5"):
            return IntentionBannerPayload(message: "You're working hard — keep it up! 🔥", icon: "flame.fill", tone: .positive)

        // HIIT
        case (.hiit, "Zone 1"), (.hiit, "Zone 2"):
            return IntentionBannerPayload(message: "That's rest-interval effort — go all-out on the next work interval!", icon: "arrow.up.circle.fill", tone: .nudgeUp)
        case (.hiit, "Zone 3"):
            return IntentionBannerPayload(message: "Closer — HIIT wants one more gear out of you!", icon: "arrow.up.circle.fill", tone: .nudgeUp)
        case (.hiit, "Zone 4"), (.hiit, "Zone 5"):
            return IntentionBannerPayload(message: "That's the HIIT effort you're after — max out this interval! ⚡️", icon: "bolt.heart.fill", tone: .positive)

        default:
            return nil
        }
    }

}

struct IntentionBannerPayload: Equatable {
    enum Tone: Equatable { case positive, nudgeUp, nudgeDown }
    let message: String
    let icon: String
    let tone: Tone
}

struct IntentionBannerView: View {
    let payload: IntentionBannerPayload
    let intentionColor: Color

    @State private var appeared = false

    private var displayColor: Color {
        switch payload.tone {
        case .positive: return intentionColor
        case .nudgeUp:  return .orange
        case .nudgeDown: return .teal
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: payload.icon)
                .font(.title3)
                .foregroundStyle(.white)
                .symbolEffect(.bounce, value: appeared)
            Text(payload.message)
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(.white)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Capsule().fill(displayColor.gradient))
        .shadow(color: displayColor.opacity(0.45), radius: 10, y: 4)
        .onAppear { appeared = true }
    }
}
