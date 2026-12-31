import Foundation

final class ActiveAIRun: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    func attach(process: Process) {
        lock.lock()
        let alreadyCancelled = cancelled
        self.process = process
        lock.unlock()
        if alreadyCancelled && process.isRunning {
            process.terminate()
        }
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let proc = process
        lock.unlock()

        if let proc, proc.isRunning {
            proc.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) {
                if proc.isRunning {
                    kill(proc.processIdentifier, SIGKILL)
                }
            }
        }
    }
}

struct AIRunRequest: @unchecked Sendable {
    let model: AIModelOption
    let ccxProfile: String?
    let systemPrompt: String
    let contextText: String?
    let history: [ChatMessage]
    let userPrompt: String
    let imageData: Data?
}

/// Mutable streaming buffers confined strictly to a serial `parseQueue` per subprocess run.
private final class StreamParseState: @unchecked Sendable {
    var accumulated = ""
    var lastResultText = ""
    var errorMessage: String?
    var outBuffer = Data()
    var stderrBuffer = Data()
    var plainLines: [String] = []
}

final class AIRunnerService: Sendable {
    static let shared = AIRunnerService()
    private init() {}

    func stream(
        request: AIRunRequest,
        onDelta: @escaping @MainActor @Sendable (String) -> Void,
        onComplete: @escaping @MainActor @Sendable (String) -> Void,
        onError: @escaping @MainActor @Sendable (String) -> Void
    ) -> ActiveAIRun {
        let handle = ActiveAIRun()

        DispatchQueue.global(qos: .userInitiated).async {
            switch request.model.provider {
            case .claudeCCX:
                self.runClaude(request: request, handle: handle, onDelta: onDelta, onComplete: onComplete, onError: onError)
            case .codex:
                self.runCodex(request: request, handle: handle, onDelta: onDelta, onComplete: onComplete, onError: onError)
            case .gemini:
                self.runGemini(request: request, handle: handle, onDelta: onDelta, onComplete: onComplete, onError: onError)
            }
        }

        return handle
    }

    // MARK: - Prompt Builder

    private func buildCombinedPrompt(request: AIRunRequest, includeSystemInline: Bool) -> String {
        var sections: [String] = []

        if includeSystemInline && !request.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sections.append("[System Instruction]\n\(request.systemPrompt)")
        }

        if let ctx = request.contextText?.trimmingCharacters(in: .whitespacesAndNewlines), !ctx.isEmpty {
            sections.append("[Selected Text]\n\"\"\"\n\(ctx)\n\"\"\"")
        }

        // Include prior turns so user can chat multi-turn & even switch models mid-chat
        let priorMessages = request.history.filter { !$0.isError && !$0.content.isEmpty }
        if !priorMessages.isEmpty {
            var transcript = "[Conversation History]\n"
            for msg in priorMessages.suffix(12) {
                let roleTag = msg.role == .user ? "User" : "Assistant"
                transcript += "\(roleTag): \(msg.content)\n\n"
            }
            sections.append(transcript.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        sections.append("[Current Request]\n\(request.userPrompt)")
        return sections.joined(separator: "\n\n")
    }

    // MARK: - Claude via ccx / claude CLI (Real-time Token Streaming + Native Base64 Image)

    private func runClaude(
        request: AIRunRequest,
        handle: ActiveAIRun,
        onDelta: @escaping @MainActor @Sendable (String) -> Void,
        onComplete: @escaping @MainActor @Sendable (String) -> Void,
        onError: @escaping @MainActor @Sendable (String) -> Void
    ) {
        let ccxPath = CLIEnvironment.resolveBinary("ccx")
        let claudePath = CLIEnvironment.resolveBinary("claude")

        let executable: String
        var args: [String] = []

        let claudeFlags: [String] = [
            "-p",
            "--input-format", "stream-json",
            "--output-format", "stream-json",
            "--verbose",
            "--include-partial-messages",
            "--tools", "",
            "--strict-mcp-config",
            "--setting-sources", "",
            "--no-session-persistence",
            "--model", request.model.modelID,
            "--system-prompt", request.systemPrompt
        ]

        if let ccxPath, let profile = request.ccxProfile, !profile.isEmpty {
            executable = ccxPath
            args = ["run", profile, "--"] + claudeFlags
        } else if let claudePath {
            executable = claudePath
            args = claudeFlags
        } else {
            DispatchQueue.main.async {
                onError("Couldn't find `ccx` or `claude` CLI. Install Claude Code CLI or check your PATH.")
            }
            return
        }

        // Build multimodal stream-json user message
        var contentBlocks: [[String: Any]] = []
        if let imgData = request.imageData {
            contentBlocks.append([
                "type": "image",
                "source": [
                    "type": "base64",
                    "media_type": "image/png",
                    "data": imgData.base64EncodedString()
                ]
            ])
        }
        let promptText = buildCombinedPrompt(request: request, includeSystemInline: false)
        contentBlocks.append([
            "type": "text",
            "text": promptText
        ])

        let payload: [String: Any] = [
            "type": "user",
            "message": [
                "role": "user",
                "content": contentBlocks
            ]
        ]

        guard let jsonData = try? JSONSerialization.data(withJSONObject: payload),
              var jsonLine = String(data: jsonData, encoding: .utf8) else {
            DispatchQueue.main.async { onError("Couldn't encode the request for Claude.") }
            return
        }
        jsonLine.append("\n")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.environment = CLIEnvironment.enrichedEnvironment()
        process.currentDirectoryURL = FileManager.default.temporaryDirectory

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = errPipe

        handle.attach(process: process)

        let state = StreamParseState()
        let parseQueue = DispatchQueue(label: "com.cursorai.claude.parse")

        @Sendable func handleClaudeLine(_ line: String) {
            guard line.hasPrefix("{"),
                  let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = obj["type"] as? String else { return }

            if type == "stream_event",
               let event = obj["event"] as? [String: Any],
               let eventType = event["type"] as? String,
               eventType == "content_block_delta",
               let delta = event["delta"] as? [String: Any],
               let deltaType = delta["type"] as? String,
               deltaType == "text_delta",
               let text = delta["text"] as? String {
                state.accumulated += text
                DispatchQueue.main.async {
                    if !handle.isCancelled {
                        onDelta(text)
                    }
                }
            } else if type == "result" {
                let isErr = (obj["is_error"] as? Bool) ?? false
                let resText = (obj["result"] as? String) ?? ""
                if isErr {
                    state.errorMessage = resText.isEmpty ? "Claude returned an unknown error." : resText
                } else if !resText.isEmpty {
                    state.lastResultText = resText
                }
            } else if type == "assistant", state.accumulated.isEmpty,
                      let msg = obj["message"] as? [String: Any],
                      let blocks = msg["content"] as? [[String: Any]] {
                let joined = blocks.compactMap { $0["text"] as? String }.joined()
                if !joined.isEmpty {
                    state.lastResultText = joined
                }
            }
        }

        outPipe.fileHandleForReading.readabilityHandler = { fh in
            let chunk = fh.availableData
            if chunk.isEmpty {
                fh.readabilityHandler = nil
                return
            }
            parseQueue.async {
                state.outBuffer.append(chunk)
                while let nlIndex = state.outBuffer.firstIndex(of: 0x0A) {
                    let lineData = state.outBuffer.subdata(in: 0..<nlIndex)
                    state.outBuffer.removeSubrange(0...nlIndex)
                    if !lineData.isEmpty,
                       let line = String(data: lineData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) {
                        handleClaudeLine(line)
                    }
                }
            }
        }

        errPipe.fileHandleForReading.readabilityHandler = { fh in
            let chunk = fh.availableData
            if chunk.isEmpty {
                fh.readabilityHandler = nil
                return
            }
            parseQueue.async {
                state.stderrBuffer.append(chunk)
            }
        }

        do {
            try process.run()
            if let inputBytes = jsonLine.data(using: .utf8) {
                try? inPipe.fileHandleForWriting.write(contentsOf: inputBytes)
            }
            try? inPipe.fileHandleForWriting.close()
        } catch {
            DispatchQueue.main.async {
                onError("Couldn't start Claude CLI: \(error.localizedDescription)")
            }
            return
        }

        process.waitUntilExit()
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil

        // Drain any trailing bytes
        let remainingOut = outPipe.fileHandleForReading.readDataToEndOfFile()
        let remainingErr = errPipe.fileHandleForReading.readDataToEndOfFile()

        let snapshot: (accumulated: String, finalText: String, apiError: String?, stderr: String) = parseQueue.sync {
            if !remainingOut.isEmpty {
                state.outBuffer.append(remainingOut)
            }
            if !state.outBuffer.isEmpty, let str = String(data: state.outBuffer, encoding: .utf8) {
                for rawLine in str.split(separator: "\n") {
                    handleClaudeLine(rawLine.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            if !remainingErr.isEmpty {
                state.stderrBuffer.append(remainingErr)
            }
            let finalText = state.accumulated.isEmpty ? state.lastResultText : state.accumulated
            let stderrStr = String(data: state.stderrBuffer, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (state.accumulated, finalText, state.errorMessage, stderrStr)
        }

        if handle.isCancelled { return }

        let terminationStatus = process.terminationStatus
        DispatchQueue.main.async {
            if let err = snapshot.apiError, !err.isEmpty {
                onError(err)
            } else if !snapshot.finalText.isEmpty {
                if snapshot.accumulated.isEmpty {
                    onDelta(snapshot.finalText)
                }
                onComplete(snapshot.finalText)
            } else if terminationStatus != 0 {
                let msg = snapshot.stderr.isEmpty
                    ? "Claude CLI exited with code \(terminationStatus). Check your `ccx` token in Settings."
                    : snapshot.stderr
                onError(msg)
            } else {
                onComplete("")
            }
        }
    }

    // MARK: - OpenAI Codex CLI (ChatGPT Subscription + Native -i Image)

    private func runCodex(
        request: AIRunRequest,
        handle: ActiveAIRun,
        onDelta: @escaping @MainActor @Sendable (String) -> Void,
        onComplete: @escaping @MainActor @Sendable (String) -> Void,
        onError: @escaping @MainActor @Sendable (String) -> Void
    ) {
        guard let codexPath = CLIEnvironment.resolveBinary("codex") else {
            DispatchQueue.main.async {
                onError("Couldn't find `codex` CLI.")
            }
            return
        }

        var tempImageURL: URL?
        if let imgData = request.imageData {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("cursorai-codex-\(UUID().uuidString).png")
            do {
                try imgData.write(to: url, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                tempImageURL = url
            } catch {
                DispatchQueue.main.async {
                    onError("Couldn't save temporary image for Codex: \(error.localizedDescription)")
                }
                return
            }
        }
        defer {
            if let tempImageURL {
                try? FileManager.default.removeItem(at: tempImageURL)
            }
        }

        var args = [
            "exec",
            "--skip-git-repo-check",
            "--ephemeral",
            "--json"
        ]
        if !request.model.modelID.isEmpty {
            args.append(contentsOf: ["-m", request.model.modelID])
        }
        if let tempImageURL {
            args.append(contentsOf: ["-i", tempImageURL.path])
        }
        args.append("-") // read prompt from stdin

        let promptText = buildCombinedPrompt(request: request, includeSystemInline: true)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: codexPath)
        process.arguments = args
        process.environment = CLIEnvironment.enrichedEnvironment()
        process.currentDirectoryURL = FileManager.default.temporaryDirectory

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = errPipe

        handle.attach(process: process)

        let state = StreamParseState()
        let parseQueue = DispatchQueue(label: "com.cursorai.codex.parse")

        @Sendable func handleJSONLine(_ line: String) {
            guard line.hasPrefix("{"),
                  let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = obj["type"] as? String else { return }

            if (type == "item.completed" || type == "item.updated"),
               let item = obj["item"] as? [String: Any],
               (item["type"] as? String) == "agent_message",
               let text = item["text"] as? String {
                if text.hasPrefix(state.accumulated) {
                    let delta = String(text.dropFirst(state.accumulated.count))
                    state.accumulated = text
                    if !delta.isEmpty {
                        DispatchQueue.main.async {
                            if !handle.isCancelled { onDelta(delta) }
                        }
                    }
                } else if state.accumulated.isEmpty {
                    state.accumulated = text
                    DispatchQueue.main.async {
                        if !handle.isCancelled { onDelta(text) }
                    }
                }
            } else if type == "turn.failed",
                      let errObj = obj["error"] as? [String: Any],
                      let msg = errObj["message"] as? String {
                state.errorMessage = extractReadableCodexError(msg)
            } else if type == "error", let msg = obj["message"] as? String {
                state.errorMessage = extractReadableCodexError(msg)
            }
        }

        outPipe.fileHandleForReading.readabilityHandler = { fh in
            let chunk = fh.availableData
            if chunk.isEmpty {
                fh.readabilityHandler = nil
                return
            }
            parseQueue.async {
                state.outBuffer.append(chunk)
                while let nlIndex = state.outBuffer.firstIndex(of: 0x0A) {
                    let lineData = state.outBuffer.subdata(in: 0..<nlIndex)
                    state.outBuffer.removeSubrange(0...nlIndex)
                    if let line = String(data: lineData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) {
                        handleJSONLine(line)
                    }
                }
            }
        }

        errPipe.fileHandleForReading.readabilityHandler = { fh in
            let chunk = fh.availableData
            if chunk.isEmpty {
                fh.readabilityHandler = nil
                return
            }
            parseQueue.async {
                state.stderrBuffer.append(chunk)
            }
        }

        do {
            try process.run()
            if let data = promptText.data(using: .utf8) {
                try? inPipe.fileHandleForWriting.write(contentsOf: data)
            }
            try? inPipe.fileHandleForWriting.close()
        } catch {
            DispatchQueue.main.async {
                onError("Couldn't start Codex CLI: \(error.localizedDescription)")
            }
            return
        }

        process.waitUntilExit()
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil

        let remOut = outPipe.fileHandleForReading.readDataToEndOfFile()
        let remErr = errPipe.fileHandleForReading.readDataToEndOfFile()
        let snapshot: (emittedText: String, errorMessage: String?, stderr: String) = parseQueue.sync {
            if !remOut.isEmpty { state.outBuffer.append(remOut) }
            if let str = String(data: state.outBuffer, encoding: .utf8) {
                for rawLine in str.split(separator: "\n") {
                    handleJSONLine(rawLine.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            if !remErr.isEmpty { state.stderrBuffer.append(remErr) }
            let stderrStr = String(data: state.stderrBuffer, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (state.accumulated, state.errorMessage, stderrStr)
        }

        if handle.isCancelled { return }

        let terminationStatus = process.terminationStatus
        DispatchQueue.main.async {
            if let errorMessage = snapshot.errorMessage, snapshot.emittedText.isEmpty {
                onError(errorMessage)
            } else if !snapshot.emittedText.isEmpty {
                onComplete(snapshot.emittedText)
            } else {
                onError(snapshot.stderr.isEmpty ? "Codex returned no output (exit \(terminationStatus))." : snapshot.stderr)
            }
        }
    }

    private func extractReadableCodexError(_ raw: String) -> String {
        if let data = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = obj["error"] as? [String: Any],
           let msg = err["message"] as? String {
            return msg
        }
        return raw
    }

    // MARK: - Gemini CLI

    private func runGemini(
        request: AIRunRequest,
        handle: ActiveAIRun,
        onDelta: @escaping @MainActor @Sendable (String) -> Void,
        onComplete: @escaping @MainActor @Sendable (String) -> Void,
        onError: @escaping @MainActor @Sendable (String) -> Void
    ) {
        guard let geminiPath = CLIEnvironment.resolveBinary("gemini") else {
            DispatchQueue.main.async {
                onError("Couldn't find `gemini` CLI.")
            }
            return
        }

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cursorai-gemini-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: workDir)
        }

        var promptText = buildCombinedPrompt(request: request, includeSystemInline: true)
        var args = ["-o", "stream-json"]
        if !request.model.modelID.isEmpty {
            args.append(contentsOf: ["-m", request.model.modelID])
        }

        if let imgData = request.imageData {
            let imgURL = workDir.appendingPathComponent("screenshot.png")
            try? imgData.write(to: imgURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: imgURL.path)
            args.append(contentsOf: ["--include-directories", workDir.path])
            promptText = "@screenshot.png\n\n" + promptText
        }

        args.append(contentsOf: ["-p", promptText])

        let process = Process()
        process.executableURL = URL(fileURLWithPath: geminiPath)
        process.arguments = args
        process.environment = CLIEnvironment.enrichedEnvironment()
        process.currentDirectoryURL = workDir

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        handle.attach(process: process)

        let state = StreamParseState()
        let parseQueue = DispatchQueue(label: "com.cursorai.gemini.parse")

        @Sendable func parseGeminiLine(_ line: String) {
            guard !line.isEmpty else { return }
            if line.hasPrefix("{"),
               let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
               let type = obj["type"] as? String {
                if type == "message", (obj["role"] as? String) == "assistant",
                   let content = obj["content"] as? String {
                    let isDelta = (obj["delta"] as? Bool) ?? true
                    if isDelta {
                        state.accumulated += content
                        DispatchQueue.main.async {
                            if !handle.isCancelled { onDelta(content) }
                        }
                    } else if content.hasPrefix(state.accumulated) {
                        let diff = String(content.dropFirst(state.accumulated.count))
                        state.accumulated = content
                        if !diff.isEmpty {
                            DispatchQueue.main.async {
                                if !handle.isCancelled { onDelta(diff) }
                            }
                        }
                    }
                } else if type == "result", let response = obj["response"] as? String, state.accumulated.isEmpty {
                    state.accumulated = response
                    DispatchQueue.main.async {
                        if !handle.isCancelled { onDelta(response) }
                    }
                }
            } else {
                state.plainLines.append(line)
            }
        }

        outPipe.fileHandleForReading.readabilityHandler = { fh in
            let chunk = fh.availableData
            if chunk.isEmpty {
                fh.readabilityHandler = nil
                return
            }
            parseQueue.async {
                state.outBuffer.append(chunk)
                while let nlIndex = state.outBuffer.firstIndex(of: 0x0A) {
                    let lineData = state.outBuffer.subdata(in: 0..<nlIndex)
                    state.outBuffer.removeSubrange(0...nlIndex)
                    if let line = String(data: lineData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) {
                        parseGeminiLine(line)
                    }
                }
            }
        }

        errPipe.fileHandleForReading.readabilityHandler = { fh in
            let chunk = fh.availableData
            if chunk.isEmpty {
                fh.readabilityHandler = nil
                return
            }
            parseQueue.async {
                state.stderrBuffer.append(chunk)
            }
        }

        do {
            try process.run()
        } catch {
            DispatchQueue.main.async {
                onError("Couldn't start Gemini CLI: \(error.localizedDescription)")
            }
            return
        }

        process.waitUntilExit()
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil

        let remOut = outPipe.fileHandleForReading.readDataToEndOfFile()
        let remErr = errPipe.fileHandleForReading.readDataToEndOfFile()
        let snapshot: (accumulated: String, plainLines: [String], stderr: String) = parseQueue.sync {
            if !remOut.isEmpty { state.outBuffer.append(remOut) }
            if let str = String(data: state.outBuffer, encoding: .utf8) {
                for rawLine in str.split(separator: "\n") {
                    parseGeminiLine(rawLine.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            if !remErr.isEmpty { state.stderrBuffer.append(remErr) }
            let stderrStr = String(data: state.stderrBuffer, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (state.accumulated, state.plainLines, stderrStr)
        }

        if handle.isCancelled { return }

        let terminationStatus = process.terminationStatus
        DispatchQueue.main.async {
            if !snapshot.accumulated.isEmpty {
                onComplete(snapshot.accumulated)
            } else {
                let errMsg = !snapshot.plainLines.isEmpty ? snapshot.plainLines.joined(separator: "\n") : snapshot.stderr
                onError(errMsg.isEmpty ? "Gemini CLI returned no output (exit \(terminationStatus))." : errMsg)
            }
        }
    }
}
