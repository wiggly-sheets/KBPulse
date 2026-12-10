//
//  UnitSlider.swift
//  KBPulseApp
//
//  Labelled percent slider field.
//

import SwiftUI

struct UnitSlider: View {
    let label: String
    @Binding var value: Double

    private var percent: Binding<Int> {
        Binding(
            get: { (value * 100).rounded().clampedInt(in: ThemeRange.brightnessPercent) },
            set: { value = min(max(Double($0) / 100, ThemeRange.unit.lowerBound), ThemeRange.unit.upperBound) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(label)
                Spacer()
                TextField("", value: percent, format: .number)
                    .labelsHidden()
                    .frame(width: 44)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                Text("%")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Slider(value: $value, in: ThemeRange.unit)
        }
    }
}
