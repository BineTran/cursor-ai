import SwiftUI

struct MiniChatView: View {
    @ObservedObject var session: ChatSessionStore
    @ObservedObject var discovery: AIDiscoveryService
    @ObservedObject var settings: AppSettings

    let onClose: () -> Void
    let onOpenSettings: () -> Void
    let onStartScreenshot: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ChatHeader(
                session: session,
                discovery: discovery,
                settings: settings,
                onClose: onClose,
                onOpenSettings: onOpenSettings
            )
            Divider()
            ChatTranscript(
                session: session,
                discovery: discovery,
                settings: settings,
                onOpenSettings: onOpenSettings
            )
            Divider()
            ChatComposer(
                session: session,
                onStartScreenshot: onStartScreenshot,
                onEscape: onClose
            )
        }
        .frame(minWidth: 360, minHeight: 340)
        .floatingSurface()
    }
}
