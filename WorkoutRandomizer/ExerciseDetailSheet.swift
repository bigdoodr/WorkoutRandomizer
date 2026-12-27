//  ExerciseDetailSheet.swift
//  Bodyweight WorkoutRandomizer
//
//  One exercise from the Exercises tab: its demo video, what it works, and how to do it. The
//  form cues come from the shared exercise database (fitness/v1/exercises.json on the site),
//  the same ones ExpandableExerciseTimer's Library shows.

import FitnessData
import SwiftUI
#if canImport(AVKit)
import AVKit
#endif

struct ExerciseDetailSheet: View {
    let entry: CatalogEntry
    let isStretch: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var catalog = ExerciseCatalog.shared
    @State private var favorites = FavoritesStore.shared
    @State private var queue = RoutineBuilderQueue.shared
    @State private var added = false

    private var name: String { entry.exercise.name }
    private var database: ExerciseEntry? { catalog.entry(named: name) }
    private var cues: [String] { database?.cues ?? [] }

    private var videoModeIsEnabled: Bool {
        VideoMode(rawValue: VideoManager.shared.videoMode) != VideoMode.none
    }

    private var equipmentText: String {
        let items = entry.exercise.equipment.filter { $0 != "None" && !$0.isEmpty }
        return items.isEmpty ? "None" : items.map { WorkoutEquipment.optional.contains($0) ? "\($0) (optional)" : $0 }.joined(separator: ", ")
    }

    var body: some View {
        NavigationStack {
            List {
#if os(macOS)
                // A Mac sheet has no navigation bar to show the title in.
                Text(name)
                    .font(.title2.bold())
                    .listRowSeparator(.hidden)
                    .accessibilityAddTraits(.isHeader)
#endif
                videoSection

                Section {
                    LabeledContent("Focus", value: entry.focusArea)
                    LabeledContent("Difficulty", value: entry.difficulty)
                    if let primary = database?.primary, !primary.isEmpty {
                        LabeledContent("Works", value: catalog.muscleNames(primary).joined(separator: ", "))
                    }
                    if let secondary = database?.secondary, !secondary.isEmpty {
                        LabeledContent("Also works", value: catalog.muscleNames(secondary).joined(separator: ", "))
                    }
                    LabeledContent("Equipment", value: equipmentText)
                    if entry.exercise.singleSided {
                        LabeledContent("Sides", value: "One side at a time")
                    }
                    if let aliases = database?.aliases, !aliases.isEmpty {
                        LabeledContent("Also called", value: aliases.joined(separator: ", "))
                    }
                }

                Section("How to Do It") {
                    if cues.isEmpty {
                        Text("No instructions for this exercise yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(cues.enumerated()), id: \.offset) { index, cue in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text("\(index + 1)")
                                    .font(.subheadline.monospacedDigit().bold())
                                    .foregroundStyle(.secondary)
                                Text(cue)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }

                Section {
                    Button {
                        queue.add(name: name, singleSided: entry.exercise.singleSided, isStretch: isStretch)
                        added = true
                    } label: {
                        Label(added ? "Added to Routine" : "Add to Routine",
                              systemImage: added ? "checkmark.circle.fill" : "text.badge.plus")
                    }
                    .disabled(added)

                    Button {
                        favorites.toggle(name)
                    } label: {
                        let isFavorite = favorites.isFavorite(name)
                        Label(isFavorite ? "Remove from Favorites" : "Add to Favorites",
                              systemImage: isFavorite ? "star.fill" : "star")
                    }
                }
            }
            .navigationTitle(name)
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .macSheetSize(minWidth: 600, minHeight: 680)
    }

    @ViewBuilder
    private var videoSection: some View {
        if let url = VideoManager.shared.url(for: name) {
            Section {
                ExerciseDemoVideo(url: url)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .listRowInsets(EdgeInsets())
            }
        } else if !videoModeIsEnabled {
            Section {
                Text("Videos are off. Choose Stream or Download All in Settings to see demos.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } else {
            Section {
                Label("No video for this exercise yet.", systemImage: "video.slash")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A muted demo clip that loops, with a spinner until the first frame is ready.
private struct ExerciseDemoVideo: View {
    let url: URL

#if canImport(AVKit)
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    @State private var isReady = false

    var body: some View {
        ZStack {
            if let player {
#if os(macOS)
                AVPlayerLayerView(player: player)
#else
                VideoPlayer(player: player)
#endif
            }
            if !isReady {
                ProgressView()
                    .tint(.white)
            }
        }
        .task(id: url) {
            let queue = AVQueuePlayer()
            queue.isMuted = true
            queue.automaticallyWaitsToMinimizeStalling = false
            let item = AVPlayerItem(url: url)
            looper = AVPlayerLooper(player: queue, templateItem: item)
            player = queue
            isReady = false
            queue.play()
            // The spinner stays until playback has actually started.
            while !Task.isCancelled && queue.timeControlStatus != .playing {
                try? await Task.sleep(for: .milliseconds(100))
            }
            isReady = true
        }
        .onDisappear {
            player?.pause()
            looper = nil
            player = nil
        }
    }
#else
    var body: some View {
        Color.black
    }
#endif
}
