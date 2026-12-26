// BrowseRoutinesView.swift
// Lists the routines Casey adds to the website's routine file, one row per program. Tap a routine
// to see its exercises (and try it); tap Add to copy it into Saved, in its program under
// My Programs (or in My Routines, in the folder the file names, when it isn't in a series).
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

/// A program's row: its icon, its name, and who made it with its routine count.
struct ProgramRow: View {
    let title: String
    let source: String?
    let count: Int
    /// A routine that lends the row its icon and color.
    let look: SavedWorkoutRoutine?

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 8)
                .fill(look?.accentColor ?? .blue)
                .frame(width: 44, height: 44)
                .overlay {
                    Image(systemName: look?.systemImage ?? "folder.fill")
                        .foregroundStyle(.white)
                        .font(.title3)
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body)
                    .fontWeight(.medium)
                Text([source, "\(count) routine\(count == 1 ? "" : "s")"].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// One row per program (a series, or a routine in none). A program opens to its routines.
struct BrowseRoutinesView: View {
    @State private var feed = RoutineFeed.shared
    @State private var store = SavedRoutineStore.shared

    var body: some View {
        // Reading store.routines keeps the checkmarks in step when a routine is added or deleted.
        let added = Set(store.routines.compactMap(\.feedID))
        List {
            if feed.programs.isEmpty {
                Text("Routines added on the website show up here. Pull down to check for new ones.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(feed.programs) { program in
                if program.series == nil, let entry = program.routines.first {
                    FeedRoutineRow(entry: entry, title: entry.name, isAdded: added.contains(entry.id))
                } else {
                    NavigationLink {
                        BrowseProgramView(program: program)
                    } label: {
                        HStack {
                            ProgramRow(title: program.title, source: program.source, count: program.routines.count,
                                       look: program.routines.first.flatMap { SavedWorkoutRoutine(feed: $0) })
                            if program.routines.allSatisfy({ added.contains($0.id) }) {
                                Spacer()
                                AddedMark()
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Browse Routines")
        .refreshable {
            await feed.refresh(force: true)
        }
    }
}

/// One program's routines, with a button that adds them all. Names leave out the part every
/// routine in the program shares.
private struct BrowseProgramView: View {
    let program: RoutineProgram
    @State private var store = SavedRoutineStore.shared

    var body: some View {
        let added = Set(store.routines.compactMap(\.feedID))
        let remaining = program.routines.filter { !added.contains($0.id) }
        let names = program.shortNames
        List {
            Section {
                if remaining.isEmpty {
                    Label("Program added", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.secondary)
                } else {
                    Button {
                        remaining.forEach { RoutineFeed.shared.addToSaved($0) }
                    } label: {
                        Label(remaining.count == program.routines.count ? "Add Program" : "Add the Other \(remaining.count)",
                              systemImage: "plus.circle.fill")
                    }
                    .accessibilityLabel("Add every routine in \(program.title)")
                }
            } footer: {
                Text("Added programs are in the Saved tab, under My Programs.")
            }
            Section(program.source.map { "Routines · \($0)" } ?? "Routines") {
                ForEach(program.routines) { entry in
                    FeedRoutineRow(entry: entry, title: names[entry.id] ?? entry.name, showsSource: false,
                                   isAdded: added.contains(entry.id))
                }
            }
        }
        .navigationTitle(program.title)
#if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
#endif
    }
}

/// One website routine: opens the routine, with an Add button or a checkmark at the end.
private struct FeedRoutineRow: View {
    let entry: FeedRoutine
    let title: String
    var showsSource = true
    let isAdded: Bool

    var body: some View {
        if let routine = SavedWorkoutRoutine(feed: entry) {
            HStack {
                NavigationLink {
                    SavedRoutineDetailView(routine: routine)
                } label: {
                    RoutineRow(routine: routine, title: title, showsSource: showsSource)
                }
                if isAdded {
                    AddedMark()
                } else {
                    Button("Add") {
                        RoutineFeed.shared.addToSaved(entry)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Add \(entry.name) to Saved Routines")
                }
            }
        }
    }
}

private struct AddedMark: View {
    var body: some View {
        Image(systemName: "checkmark")
            .foregroundStyle(.secondary)
            .accessibilityLabel("Added to Saved Routines")
    }
}
