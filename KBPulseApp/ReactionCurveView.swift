//
//  ReactionCurveView.swift
//  KBPulseApp
//
//  Interactive curve preview for typing-reaction bumps.
//

import SwiftUI

struct ReactionCurveView: View {
    @Binding var reactive: ReactiveMode
    @State private var testKey: CurveKey?
    @State private var testProgress = 0.0
    @State private var testTask: Task<Void, Never>?
    @State private var activeKey: CurveKey?

    private enum CurveKey: CaseIterable {
        case space
        case enter
        case modifier

        var label: String {
            switch self {
            case .space: "Space"
            case .enter: "Enter"
            case .modifier: "Modifier"
            }
        }

        var color: Color {
            switch self {
            case .space: .blue
            case .enter: .green
            case .modifier: .orange
            }
        }

        var keyPath: WritableKeyPath<ReactiveMode, Double> {
            switch self {
            case .space: \.spaceBump
            case .enter: \.enterBump
            case .modifier: \.modifierBump
            }
        }
    }

    private struct CurveEntry {
        let key: CurveKey
        let label: String
        let value: Double
        let color: Color
    }

    private var entries: [CurveEntry] {
        CurveKey.allCases.map { key in
            CurveEntry(key: key, label: key.label,
                       value: reactive[keyPath: key.keyPath], color: key.color)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                let width = geometry.size.width
                let height = geometry.size.height
                let floor = clamped(reactive.floor)
                let floorY = height * (1 - CGFloat(floor))
                ZStack(alignment: .topLeading) {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: floorY))
                        path.addLine(to: CGPoint(x: width, y: floorY))
                    }
                    .stroke(Color.secondary.opacity(0.35),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 3]))

                    ForEach(entries.indices, id: \.self) { index in
                        let entry = entries[index]
                        let top = min(1, floor + max(entry.value, 0))
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: height * (1 - CGFloat(top))))
                            path.addLine(to: CGPoint(x: width, y: floorY))
                        }
                        .stroke(entry.color, lineWidth: 2)

                        Circle()
                            .fill(entry.color)
                            .frame(width: 12, height: 12)
                            .position(x: 8 + CGFloat(index) * 12,
                                      y: height * (1 - CGFloat(top)))
                    }

                    if let testKey,
                       let entry = entries.first(where: { $0.key == testKey }) {
                        let top = min(1, floor + max(entry.value, 0))
                        let value = top + (floor - top) * testProgress
                        Circle()
                            .fill(entry.color)
                            .frame(width: 7, height: 7)
                            .position(x: width * testProgress,
                                      y: height * (1 - CGFloat(value)))
                    }
                }
                .coordinateSpace(name: "reaction-curve")
                .contentShape(Rectangle())
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0,
                                coordinateSpace: .named("reaction-curve"))
                        .onChanged { value in
                            if activeKey == nil {
                                activeKey = nearestEntry(to: value.startLocation,
                                                         size: geometry.size).key
                            }
                            guard let activeKey else { return }
                            let fraction = Double(value.location.y / height)
                            updateBump(activeKey,
                                       to: ReactiveMode.bump(forVerticalFraction: fraction,
                                                             floor: floor))
                        }
                        .onEnded { _ in activeKey = nil }
                )
            }
            .frame(height: 80)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            HStack(spacing: 12) {
                ForEach(entries.indices, id: \.self) { index in
                    let entry = entries[index]
                    Label(entry.label, systemImage: "circle.fill")
                        .font(.caption)
                        .foregroundStyle(entry.color)
                }
                Spacer()
                Text("\(reactive.decay.rounded().clampedInt(in: Int(ThemeRange.decayMs.lowerBound)...Int(ThemeRange.decayMs.upperBound))) ms decay")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                ForEach(entries.indices, id: \.self) { index in
                    let entry = entries[index]
                    Button("Test \(entry.label)") { runTest(entry) }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                }
                Spacer()
            }

            Text("Drag an endpoint to set its bump. Test simulates one keystroke.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private func clamped(_ value: Double) -> Double {
        min(1, max(0, value))
    }

    private func nearestEntry(to point: CGPoint, size: CGSize) -> CurveEntry {
        let floor = clamped(reactive.floor)
        let closest = entries.enumerated().min { lhs, rhs in
            distance(lhs.element, index: lhs.offset, from: point, floor: floor, height: size.height)
                < distance(rhs.element, index: rhs.offset, from: point, floor: floor, height: size.height)
        }
        return closest?.element ?? entries[0]
    }

    private func distance(_ entry: CurveEntry,
                          index: Int,
                          from point: CGPoint,
                          floor: Double,
                          height: CGFloat) -> CGFloat {
        let top = min(1, floor + max(entry.value, 0))
        let x = 8 + CGFloat(index) * 12
        let y = height * (1 - CGFloat(top))
        return hypot(point.x - x, point.y - y)
    }

    private func updateBump(_ key: CurveKey, to value: Double) {
        reactive[keyPath: key.keyPath] = clamped(value)
    }

    private func runTest(_ entry: CurveEntry) {
        testTask?.cancel()
        testKey = entry.key
        testProgress = 0
        let duration = min(max(reactive.decay, 0) / 1000, ThemeRange.decayMs.upperBound / 1000)
        withAnimation(.linear(duration: duration)) { testProgress = 1 }
        testTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(max(duration, 0.1) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            testKey = nil
            testProgress = 0
        }
    }
}
