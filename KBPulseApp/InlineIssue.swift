//
//  InlineIssue.swift
//  KBPulseApp
//
//  Inline validation message row.
//

import SwiftUI

struct InlineIssue: View {
    let issue: ThemeIssue

    var body: some View {
        Label(issue.message, systemImage: "exclamationmark.circle.fill")
            .font(.caption)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
    }
}
