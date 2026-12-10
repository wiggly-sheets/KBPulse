//
//  DetailSection.swift
//  KBPulseApp
//
//  Detail pane sections in the theme editor.
//

import Foundation

enum DetailSection: String, CaseIterable, Identifiable {
    case design = "Design"
    case reactions = "Reactions"
    case info = "Info"

    var id: String { rawValue }
}
