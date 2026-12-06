//  HistoryView.swift
//  Bodyweight WorkoutRandomizer
//
//  Workout history (3.0): the weekly streak and this week's totals on top, then every finished
//  session, newest first. Swipe to delete one; Clear History removes them all.

import SwiftUI

struct HistoryView: View {
    @State private var history = WorkoutHistoryStore.shared
    @State private var confirmingClear = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 0) {
                    summary(value: "\(history.streakWeeks)",
                            label: history.streakWeeks == 1 ? "Week Streak" : "Weeks Streak",
                            icon: "flame.fill", color: .orange)
                    Divider()
                    summary(value: "\(history.thisWeek.workouts)", label: "This Week",
                            icon: "calendar", color: .blue)
                    Divider()
                    summary(value: "\(history.thisWeek.minutes)", label: "Minutes",
                            icon: "clock.fill", color: .green)
                }
                .padding(.vertical, 6)
            } footer: {
                Text("A streak counts the weeks in a row with at least one workout. One you stop early counts if you finished at least one exercise.")
            }

            if history.entries.isEmpty {
                Section {
                    ContentUnavailableView("No Workouts Yet", systemImage: "figure.mixed.cardio",
                                           description: Text("Finished workouts, routines and stretches appear here."))
                }
            } else {
                Section("Sessions") {
                    ForEach(history.entries) { entry in
                        HistoryRow(entry: entry)
                    }
                    .onDelete { offsets in
                        for index in offsets { history.delete(id: history.entries[index].id) }
                    }
                }
            }
        }
        .navigationTitle("History")
        .toolbar {
            if !history.entries.isEmpty {
                ToolbarItem(placement: .destructiveAction) {
                    Button("Clear", role: .destructive) { confirmingClear = true }
                }
            }
        }
        .confirmationDialog("Clear all workout history?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) { history.clear() }
        } message: {
            Text("This removes the history stored on this device. Workouts saved to Apple Health stay there.")
        }
    }

    private func summary(value: String, label: String, icon: String, color: Color) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(color)
            Text(value).font(.title2.weight(.bold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct HistoryRow: View {
    let entry: WorkoutHistoryEntry

    private var icon: String {
        switch entry.kind {
        case .stretch: return "figure.flexibility"
        case .routine: return "folder.fill"
        case .generated: return "shuffle"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).font(.body.weight(.medium)).lineLimit(1)
                Text(entry.date.formatted(date: .abbreviated, time: .shortened)
                     + (entry.stoppedEarly == true ? " · Stopped early" : ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(SessionFormat.duration(entry.totalSeconds)).font(.subheadline.monospacedDigit())
                HStack(spacing: 6) {
                    Text("\(entry.exercises.count) done")
                    if let hr = entry.averageHeartRate {
                        Label("\(Int(hr))", systemImage: "heart.fill").labelStyle(.titleAndIcon)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The recap's "Your Week" card: streak, this week, and the change since the last session like this one.
struct RecapTrendsCard: View {
    let trends: RecapTrends

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Your Week", systemImage: "chart.line.uptrend.xyaxis")
                .font(.headline)
            HStack(spacing: 16) {
                metric("\(trends.streakWeeks)", trends.streakWeeks == 1 ? "week streak" : "weeks streak", .orange)
                metric("\(trends.thisWeek.workouts)", trends.thisWeek.workouts == 1 ? "workout" : "workouts", .blue)
                metric("\(trends.thisWeek.minutes)", "minutes", .green)
            }
            if let c = trends.comparison {
                Divider()
                Text("Since \(c.previousDate.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 16) {
                    delta(seconds: c.durationDelta)
                    delta(count: c.exerciseDelta, unit: "exercises")
                    if let hr = c.averageHeartRateDelta {
                        delta(count: Int(hr.rounded()), unit: "avg BPM")
                    }
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.gray.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
    }

    private func metric(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.weight(.bold)).foregroundStyle(color).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func delta(seconds: Int) -> some View {
        let sign = seconds > 0 ? "+" : seconds < 0 ? "−" : "±"
        return VStack(alignment: .leading, spacing: 2) {
            Text("\(sign)\(SessionFormat.clock(abs(seconds)))").font(.subheadline.weight(.semibold)).monospacedDigit()
            Text("time").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func delta(count: Int, unit: String) -> some View {
        let sign = count > 0 ? "+" : count < 0 ? "−" : "±"
        return VStack(alignment: .leading, spacing: 2) {
            Text("\(sign)\(abs(count))").font(.subheadline.weight(.semibold)).monospacedDigit()
            Text(unit).font(.caption).foregroundStyle(.secondary)
        }
    }
}
