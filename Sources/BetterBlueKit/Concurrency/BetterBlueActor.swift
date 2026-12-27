//
//  BetterBlueActor.swift
//  BetterBlueKit
//
//  Dedicated global actor isolating mutable API client state without
//  requiring an Apple CFRunLoop or DispatchQueue.main pump.
//

import Foundation

/// Dedicated global actor isolating stateful API client operations in BetterBlueKit.
///
/// Unlike `@MainActor`, `BetterBlueActor` executes on Swift's standard
/// cooperative thread pool across all platforms — Apple OSes, Linux, Android,
/// Windows, BSD, WASI, server runtimes, CLI tools, and C-ABI hosts — without
/// needing `CFRunLoop` or `dispatchMain()`.
@globalActor
public actor BetterBlueActor {
    public static let shared = BetterBlueActor()
}
