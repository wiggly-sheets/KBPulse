//
//  MillisecondSlider.swift
//  KBPulseApp
//
//  Labelled millisecond slider.
//

import SwiftUI

struct MillisecondSlider: View {
    let label: String
    @Binding var value: Double
    /// Defaults to the shared millisecond cap; decay and idle-dim callers
    /// both validate against the same 60000 ms cap.
    var range: ClosedRange<Double> = ThemeRange.millisecondMs

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                Spacer()
                Text("\(value.rounded().clampedInt(in: Int(range.lowerBound)...Int(range.upperBound))) ms")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range, step: 25)
        }
    }
}
