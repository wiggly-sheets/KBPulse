//
//  BrightnessCurveView.swift
//  KBPulseApp
//
//  Brightness-over-time curve for a set of animations.
//

import SwiftUI

struct BrightnessCurveView: View {
    // Built once per view value, not on every GeometryReader body pass:
    // resizing the curve re-runs body with same animations.
    private let timeline: ThemeTimeline

    init(animations: [Theme.Animation]) {
        timeline = ThemeTimeline(animations: animations)
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            let totalDuration = max(timeline.duration, 1)

            ZStack {
                // Background grid
                Path { path in
                    for i in 0...4 {
                        let y = height * CGFloat(i) / 4
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: width, y: y))
                    }
                    for i in 0...10 {
                        let x = width * CGFloat(i) / 10
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: height))
                    }
                }
                .stroke(Color.gray.opacity(0.2), lineWidth: 0.5)

                // Brightness curve
                Path { path in
                    path.move(to: CGPoint(x: 0, y: height))

                    for step in timeline.steps {
                        let fadeX = width * CGFloat(step.fadeEnd) / CGFloat(totalDuration)
                        let y = height * (1 - CGFloat(step.brightness))
                        path.addLine(to: CGPoint(x: fadeX, y: y))

                        let delayX = width * CGFloat(step.endTime) / CGFloat(totalDuration)
                        path.addLine(to: CGPoint(x: delayX, y: y))
                    }
                }
                .stroke(Color.accentColor, lineWidth: 2)

                // Key points mark the end of each fade.
                let keyPoints: [(x: CGFloat, y: CGFloat)] = timeline.steps.map { step in
                    (
                        width * CGFloat(step.fadeEnd) / CGFloat(totalDuration),
                        height * (1 - CGFloat(step.brightness))
                    )
                }
                ForEach(keyPoints.indices, id: \.self) { i in
                    let point = keyPoints[i]
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 8, height: 8)
                        .position(x: point.x, y: point.y)
                }
            }
        }
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
