//
//  MirrorLog.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 30 November 2026
//
//  Purpose:
//  One-line logging for the mirror pipeline and touch forwarding, through Apple's unified
//  log (visible in Console.app on a Mac, filtered by subsystem "CarMirror").
//

import os

/// Writes diagnostic messages to the unified log.
enum MirrorLog {
    /// The shared logger.
    private static let logger = Logger(subsystem: "CarMirror", category: "Mirror")

    /// Logs one message (public, so it shows in Console without a debugger).
    static func write(_ message: String) {
        logger.log("\(message, privacy: .public)")
    }
}
