import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    #if DEBUG
    if let index = CommandLine.arguments.firstIndex(of: "--snapshots"),
       CommandLine.arguments.indices.contains(index + 1) {
        SnapshotRenderer.run(directory: CommandLine.arguments[index + 1])
        exit(SnapshotRenderer.failures == 0 ? 0 : 1)
    }
    #endif
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
