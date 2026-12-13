//
//  AnimationEditorCard.swift
//  KBPulseApp
//
//  Editor controls for one animation in a theme.
//

import SwiftUI

struct AnimationEditorCard: View {
    @Binding var animation: Theme.Animation
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onDuplicate: () -> Void
    let onInsertAfter: () -> Void
    let onDelete: () -> Void
    let issues: [ThemeIssue]
    let onDropAnimation: (UUID) -> Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.secondary)
                    .help("Drag to reorder")
                    .draggable(animation.id.uuidString)
                TextField("", text: $animation.name, prompt: Text("Animation name"))
                    .labelsHidden()
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Button(action: onMoveUp) {
                    Image(systemName: "arrow.up")
                }
                .buttonStyle(.borderless)
                .disabled(!canMoveUp)
                .help("Move animation up")
                Button(action: onMoveDown) {
                    Image(systemName: "arrow.down")
                }
                .buttonStyle(.borderless)
                .disabled(!canMoveDown)
                .help("Move animation down")
                Menu {
                    Button("Duplicate") { onDuplicate() }
                    Button("Insert After") { onInsertAfter() }
                    Divider()
                    Button("Delete", role: .destructive) { onDelete() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .help("Animation actions")
            }
            AnimationTimelineStrip(animation: animation)
            TextField("Description", text: Binding(
                get: { animation.comment ?? "" },
                set: { animation.comment = $0.isEmpty ? nil : $0 }
            ), axis: .vertical)
                .lineLimit(2...4)
            UnitSlider(label: "Brightness", value: $animation.brightness)
            HStack(spacing: 16) {
                MillisecondField(label: "Fade", value: $animation.fadeDuration, range: ThemeRange.fadeMs)
                MillisecondField(label: "Hold after fade", value: $animation.delay, range: ThemeRange.delayMs)
            }
            HStack(spacing: 16) {
                Picker("Haptic", selection: $animation.haptic) {
                    ForEach(HapticCue.allCases) { cue in
                        Text(cue.title).tag(cue)
                    }
                }
                Stepper("Repeat \(animation.repeatCount)",
                        value: $animation.repeatCount, in: ThemeRange.repeatCount)
            }
            UnitSlider(label: "Random hold variation", value: $animation.jitter)
            ForEach(issues, id: \.description) { issue in
                InlineIssue(issue: issue)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .dropDestination(for: String.self) { items, _ in
            guard let first = items.first, let id = UUID(uuidString: first) else { return false }
            return onDropAnimation(id)
        }
    }
}
