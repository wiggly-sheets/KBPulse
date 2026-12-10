//
//  AnimationTimelineStrip.swift
//  KBPulseApp
//
//  Fade/hold strip for one animation.
//

import SwiftUI

struct AnimationTimelineStrip: View {
    let animation: Theme.Animation

    var body: some View {
        GeometryReader { geometry in
            let total = max(animation.fadeDuration + animation.delay, 1)
            HStack(spacing: 0) {
                Rectangle()
                    .fill(Color.accentColor.opacity(0.35 + 0.65 * min(max(animation.brightness, 0), 1)))
                    .frame(width: geometry.size.width * CGFloat(animation.fadeDuration / total))
                Rectangle()
                    .fill(Color.secondary.opacity(0.18))
                    .frame(width: geometry.size.width * CGFloat(animation.delay / total))
            }
            .clipShape(Capsule())
            .background(Capsule().fill(.quaternary))
        }
        .frame(height: 8)
        .help("Accent is fade; gray is hold after fade. Opacity reflects target brightness.")
    }
}
