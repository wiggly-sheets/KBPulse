//
//  CLICommand.swift
//  KBPulseApp
//
//  Shared CLI notification name and userInfo keys. The kbpulse CLI posts via
//  DistributedNotificationCenter; AppState reads the same constants, so both
//  targets must compile this file.
//

import Foundation

enum CLICommand {
    static let notificationName = "com.ethanrdoesmc.kbpulse.command"
    static let commandKey = "command"
    static let profileKey = "profile"
}
