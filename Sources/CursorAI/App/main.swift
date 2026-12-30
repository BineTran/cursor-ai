import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    #if DEBUG
    if let index = CommandLine.arguments.firstIndex(of: "--snapshots"),
       CommandLine.arguments.indices.contains(index + 1) {
        let part = CommandLine.arguments.indices.contains(index + 2) ? CommandLine.arguments[index + 2] : nil
        SnapshotRenderer.run(directory: CommandLine.arguments[index + 1], part: part)
        exit(SnapshotRenderer.failures == 0 ? 0 : 1)
    }
    #endif
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
