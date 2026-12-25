import os

/// App loggers. View with:
///   log stream --predicate 'subsystem == "com.facekunal.sunbaba"'
/// Never log audio or transcript text.
enum Log {
    private static let subsystem = "com.facekunal.sunbaba"

    static let hotKey = Logger(subsystem: subsystem, category: "hotkey")
    static let audio = Logger(subsystem: subsystem, category: "audio")
    static let transcription = Logger(subsystem: subsystem, category: "transcription")
    static let permissions = Logger(subsystem: subsystem, category: "permissions")
    static let latency = Logger(subsystem: subsystem, category: "latency")
    static let notes = Logger(subsystem: subsystem, category: "notes")
    static let usage = Logger(subsystem: subsystem, category: "usage")
    static let editing = Logger(subsystem: subsystem, category: "editing")
}
