//
//  MillisecondField.swift
//  KBPulseApp
//
//  Labelled millisecond field with presets.
//

import SwiftUI

struct MillisecondField: View {
    let label: String
    @Binding var value: Double
    var range: ClosedRange<Double> = ThemeRange.millisecondMs

    private let presets: [Double] = [0, 100, 250, 500, 1000, 2500]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Menu {
                ForEach(presets, id: \.self) { preset in
                    Button("\(Int(preset)) ms") { value = preset }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(label)
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Choose a duration preset")
            HStack(spacing: 6) {
                TextField("", value: $value, format: .number.precision(.fractionLength(0...2)))
                    .labelsHidden()
                    .frame(width: 72)
                    .multilineTextAlignment(.trailing)
                Text("ms")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Stepper("", value: $value, in: range, step: 50)
                    .labelsHidden()
            }
        }
    }
}
