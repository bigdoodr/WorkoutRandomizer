//  SessionPreviewView.swift
//  Bodyweight WorkoutRandomizer
//
//  The workout preview (3.0, Fitness+ style): total time, exercise count, then the session in
//  order, grouped by part (warm-up, each round or block, cool-down), with a still from each move's
//  video and when you last did it. Opens from Preview before a workout and from Plan during one,
//  where the step you're on is marked NOW.

import SwiftUI

struct SessionPreviewView: View {
    let plan: SessionPlan
    /// The step under way, when opened mid-session.
    var currentStep: Int? = nil
    var tint: Color = .green
    /// Shown as a Start button at the bottom when set (the generator's Preview).
    var onStart: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var history = WorkoutHistoryStore.shared

    private struct Section: Identifiable {
        let id: Int
        let title: String?
        let steps: [Int]
    }

    /// Consecutive steps that share a part (phase and round label) form a section.
    private var sections: [Section] {
        var result: [Section] = []
        var currentKey: String?
        var currentTitle: String?
        var steps: [Int] = []
        func close() {
            if !steps.isEmpty { result.append(Section(id: result.count, title: currentTitle, steps: steps)) }
            steps = []
        }
        for (index, step) in plan.steps.enumerated() {
            let title: String? = {
                switch step.phase {
                case .warmUp: return "Warm-Up"
                case .coolDown: return "Cool-Down"
                case .main: return step.roundLabel
                }
            }()
            let key = "\(step.phase.rawValue)|\(title ?? "")"
            if key != currentKey {
                close()
                currentKey = key
                currentTitle = title
            }
            steps.append(index)
        }
        close()
        return result
    }

    private var restSeconds: Int {
        plan.steps.filter { !$0.isWork }.reduce(0) { $0 + $1.duration }
    }

    var body: some View {
        NavigationStack {
            List {
                SwiftUI.Section {
                    HStack(spacing: 0) {
                        stat(SessionFormat.duration(plan.totalSeconds), label: "Total")
                        Divider()
                        stat("\(plan.exerciseCount)", label: plan.kind == .stretch ? "Stretches" : "Exercises")
                        Divider()
                        stat(SessionFormat.duration(restSeconds), label: "Rest")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }

                ForEach(sections) { section in
                    SwiftUI.Section {
                        ForEach(section.steps, id: \.self) { index in
                            row(index)
                        }
                    } header: {
                        if let title = section.title { Text(title) }
                    }
                }
            }
            .navigationTitle(plan.title)
            #if os(iOS) || os(visionOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let onStart {
                    Button {
                        dismiss()
                        onStart()
                    } label: {
                        Label("Start Workout", systemImage: "play.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(tint, in: RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .padding()
                    .background(.bar)
                    .accessibilityIdentifier("preview.start")
                }
            }
        }
        #if os(macOS)
        // A sheet on the Mac takes its size from its content, and a List has none.
        .frame(minWidth: 560, idealWidth: 640, minHeight: 640, idealHeight: 760)
        #endif
    }

    private func stat(_ value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func row(_ index: Int) -> some View {
        let step = plan.steps[index]
        let isNow = index == currentStep
        if step.isWork {
            HStack(spacing: 12) {
                #if os(iOS)
                VideoThumbnail(url: videoURL(step))
                    .frame(width: 72)
                #endif
                VStack(alignment: .leading, spacing: 2) {
                    Text(step.displayName).font(.body.weight(.medium))
                    if let last = history.lastTime(of: step.name) {
                        Text("Last: \(last.formatted(.relative(presentation: .named)))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if isNow { nowBadge }
                Text(SessionFormat.clock(step.duration))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .listRowBackground(isNow ? tint.opacity(0.12) : nil)
        } else {
            HStack {
                Image(systemName: step.kind == .getReady ? "figure.stand" : "pause.circle")
                    .foregroundStyle(.blue)
                Text(step.kind == .getReady ? "Get Ready" : "Rest")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                if isNow { nowBadge }
                Text(SessionFormat.clock(step.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .listRowBackground(isNow ? tint.opacity(0.12) : nil)
        }
    }

    private var nowBadge: some View {
        Text("NOW")
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint, in: Capsule())
            .foregroundStyle(.white)
    }

    private func videoURL(_ step: SessionStep) -> URL? {
        if let path = step.videoPath { return VideoManager.shared.playableURL(forRelativePath: path) }
        return VideoManager.shared.url(for: step.name)
    }
}
