// BrowseRoutinesView.swift
// Lists the routines Casey adds to the website's routine file. Tap one to see its exercises
// (and try it); tap Add to copy it into Saved, in a section named for its series
// (or in My Routines, in the folder the file names, when it isn't in a series).
// Routines already built into the app aren't listed here.

import FitnessData
import SwiftUI

/// The Saved tab's entry point, with a count of routines not added yet.
struct BrowseRoutinesRow: View {
    @State private var feed = RoutineFeed.shared

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 8)
                .fill(.blue.gradient)
                .frame(width: 44, height: 44)
                .overlay {
                    Image(systemName: "square.grid.2x2.fill")
                        .foregroundStyle(.white)
                        .font(.title3)
                }
            VStack(alignment: .leading, spacing: 3) {
                Text("Browse Routines")
                    .font(.body)
                    .fontWeight(.medium)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var subtitle: String {
        switch feed.notYetAddedCount {
        case 0: return "Routines from the website"
        case 1: return "1 routine you haven't added"
        case let n: return "\(n) routines you haven't added"
        }
    }
}

struct BrowseRoutinesView: View {
    @State private var feed = RoutineFeed.shared
    @State private var store = SavedRoutineStore.shared

    var body: some View {
        List {
            if feed.browsable.isEmpty {
                Text("Routines added on the website show up here. Pull down to check for new ones.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(feed.browsable) { entry in
                if let routine = SavedWorkoutRoutine(feed: entry) {
                    HStack {
                        NavigationLink {
                            SavedRoutineDetailView(routine: routine)
                        } label: {
                            RoutineRow(routine: routine)
                        }
                        addButton(for: entry)
                    }
                }
            }
        }
        .navigationTitle("Browse Routines")
        .refreshable {
            await feed.refresh(force: true)
        }
    }

    @ViewBuilder
    private func addButton(for entry: FeedRoutine) -> some View {
        // Reading store.routines keeps the button in step when a routine is added or deleted.
        if store.routines.contains(where: { $0.feedID == entry.id }) {
            Label("Added", systemImage: "checkmark")
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Added to Saved Routines")
        } else {
            Button("Add") {
                feed.addToSaved(entry)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Add \(entry.name) to Saved Routines")
        }
    }
}
