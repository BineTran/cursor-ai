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

struct AIRunRequest {
    let model: AIModelOption
    let ccxProfile: String?
    let systemPrompt: String
    let contextText: String?
    let history: [ChatMessage]
    let userPrompt: String
    let imageData: Data?
}

final class AIRunnerService {
    static let shared = AIRunnerService()
    private init() {}

    func stream(
        request: AIRunRequest,
        onDelta: @escaping @MainActor (String) -> Void,
        onComplete: @escaping @MainActor (String) -> Void,
        onError: @escaping @MainActor (String) -> Void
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
            sections.append("[Đoạn nội dung người dùng đã bôi đen]\n\"\"\"\n\(ctx)\n\"\"\"")
        }

        // Include prior turns so user can chat multi-turn & even switch models mid-chat
        let priorMessages = request.history.filter { !$0.isError && !$0.content.isEmpty }
        if !priorMessages.isEmpty {
            var transcript = "[Lịch sử hội thoại trước đó]\n"
            for msg in priorMessages.suffix(12) {
                let roleTag = msg.role == .user ? "User" : "Assistant"
                transcript += "\(roleTag): \(msg.content)\n\n"
            }
            sections.append(transcript.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        sections.append("[Yêu cầu hiện tại]\n\(request.userPrompt)")
        return sections.joined(separator: "\n\n")
    }

    // MARK: - Claude via ccx / claude CLI (Real-time Token Streaming + Native Base64 Image)

    private func runClaude(
        request: AIRunRequest,
        handle: ActiveAIRun,
        onDelta: @escaping @MainActor (String) -> Void,
        onComplete: @escaping @MainActor (String) -> Void,
        onError: @escaping @MainActor (String) -> Void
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
                onError("Không tìm thấy `ccx` hoặc `claude` CLI trên máy. Hãy cài Claude Code CLI hoặc kiểm tra PATH.")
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
            DispatchQueue.main.async { onError("Không thể mã hóa dữ liệu gửi tới Claude.") }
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

        var accumulated = ""
        var lastResultText = ""
        var apiErrorMessage: String?
        var outBuffer = Data()
        var stderrBuffer = Data()
        let parseQueue = DispatchQueue(label: "com.cursorai.claude.parse")

        outPipe.fileHandleForReading.readabilityHandler = { fh in
            let chunk = fh.availableData
            if chunk.isEmpty {
                fh.readabilityHandler = nil
                return
            }
            parseQueue.async {
                outBuffer.append(chunk)
                while let nlIndex = outBuffer.firstIndex(of: 0x0A) {
                    let lineData = outBuffer.subdata(in: 0..<nlIndex)
                    outBuffer.removeSubrange(0...nlIndex)
                    guard !lineData.isEmpty,
                          let line = String(data: lineData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                          line.hasPrefix("{") else { continue }

                    guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                          let type = obj["type"] as? String else { continue }

                    if type == "stream_event",
                       let event = obj["event"] as? [String: Any],
                       let eventType = event["type"] as? String,
                       eventType == "content_block_delta",
                       let delta = event["delta"] as? [String: Any],
                       let deltaType = delta["type"] as? String,
                       deltaType == "text_delta",
                       let text = delta["text"] as? String {
                        accumulated += text
                        DispatchQueue.main.async {
                            if !handle.isCancelled {
                                onDelta(text)
                            }
                        }
                    } else if type == "result" {
                        let isErr = (obj["is_error"] as? Bool) ?? false
                        let resText = (obj["result"] as? String) ?? ""
                        if isErr {
                            apiErrorMessage = resText.isEmpty ? "Claude trả về lỗi không xác định." : resText
                        } else if !resText.isEmpty {
                            lastResultText = resText
                        }
                    } else if type == "assistant", accumulated.isEmpty,
                              let msg = obj["message"] as? [String: Any],
                              let blocks = msg["content"] as? [[String: Any]] {
                        let joined = blocks.compactMap { $0["text"] as? String }.joined()
                        if !joined.isEmpty {
                            lastResultText = joined
                        }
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
                stderrBuffer.append(chunk)
            }
        }

        do {
            try process.run()
            if let inputBytes = jsonLine.data(using: .utf8) {
                inPipe.fileHandleForWriting.write(inputBytes)
            }
            try? inPipe.fileHandleForWriting.close()
        } catch {
            DispatchQueue.main.async {
                onError("Không thể khởi chạy Claude CLI: \(error.localizedDescription)")
            }
            return
        }

        process.waitUntilExit()
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil

        // Drain any trailing bytes
        let remainingOut = outPipe.fileHandleForReading.readDataToEndOfFile()
        let remainingErr = errPipe.fileHandleForReading.readDataToEndOfFile()

        parseQueue.sync {
            if !remainingOut.isEmpty {
                outBuffer.append(remainingOut)
                if let str = String(data: outBuffer, encoding: .utf8) {
                    for rawLine in str.split(separator: "\n") {
                        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard line.hasPrefix("{"),
                              let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                              let type = obj["type"] as? String else { continue }
                        if type == "result" {
                            if (obj["is_error"] as? Bool) == true {
                                apiErrorMessage = (obj["result"] as? String) ?? apiErrorMessage
                            } else if let r = obj["result"] as? String, !r.isEmpty {
                                lastResultText = r
                            }
                        }
                    }
                }
            }
            if !remainingErr.isEmpty {
                stderrBuffer.append(remainingErr)
            }
        }

        if handle.isCancelled { return }

        let finalText = accumulated.isEmpty ? lastResultText : accumulated
        let stderrStr = String(data: stderrBuffer, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        DispatchQueue.main.async {
            if let err = apiErrorMessage, !err.isEmpty {
                onError(err)
            } else if !finalText.isEmpty {
                if accumulated.isEmpty {
                    onDelta(finalText)
                }
                onComplete(finalText)
            } else if process.terminationStatus != 0 {
                let msg = stderrStr.isEmpty
                    ? "Claude CLI thoát với mã lỗi \(process.terminationStatus). Kiểm tra token `ccx` trong Settings."
                    : stderrStr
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
        onDelta: @escaping @MainActor (String) -> Void,
        onComplete: @escaping @MainActor (String) -> Void,
        onError: @escaping @MainActor (String) -> Void
    ) {
        guard let codexPath = CLIEnvironment.resolveBinary("codex") else {
            DispatchQueue.main.async {
                onError("Không tìm thấy `codex` CLI trên máy.")
            }
            return
        }

        var tempImageURL: URL?
        if let imgData = request.imageData {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("cursorai-codex-\(UUID().uuidString).png")
            do {
                try imgData.write(to: url)
                tempImageURL = url
            } catch {
                DispatchQueue.main.async {
                    onError("Không thể lưu ảnh tạm cho Codex: \(error.localizedDescription)")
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

        var emittedText = ""
        var errorMessage: String?
        var outBuffer = Data()
        var stderrBuffer = Data()
        let parseQueue = DispatchQueue(label: "com.cursorai.codex.parse")

        func handleJSONLine(_ line: String) {
            guard line.hasPrefix("{"),
                  let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = obj["type"] as? String else { return }

            if (type == "item.completed" || type == "item.updated"),
               let item = obj["item"] as? [String: Any],
               (item["type"] as? String) == "agent_message",
               let text = item["text"] as? String {
                if text.hasPrefix(emittedText) {
                    let delta = String(text.dropFirst(emittedText.count))
                    emittedText = text
                    if !delta.isEmpty {
                        DispatchQueue.main.async {
                            if !handle.isCancelled { onDelta(delta) }
                        }
                    }
                } else if emittedText.isEmpty {
                    emittedText = text
                    DispatchQueue.main.async {
                        if !handle.isCancelled { onDelta(text) }
                    }
                }
            } else if type == "turn.failed",
                      let errObj = obj["error"] as? [String: Any],
                      let msg = errObj["message"] as? String {
                errorMessage = extractReadableCodexError(msg)
            } else if type == "error", let msg = obj["message"] as? String {
                errorMessage = extractReadableCodexError(msg)
            }
        }

        outPipe.fileHandleForReading.readabilityHandler = { fh in
            let chunk = fh.availableData
            if chunk.isEmpty {
                fh.readabilityHandler = nil
                return
            }
            parseQueue.async {
                outBuffer.append(chunk)
                while let nlIndex = outBuffer.firstIndex(of: 0x0A) {
                    let lineData = outBuffer.subdata(in: 0..<nlIndex)
                    outBuffer.removeSubrange(0...nlIndex)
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
                stderrBuffer.append(chunk)
            }
        }

        do {
            try process.run()
            if let data = promptText.data(using: .utf8) {
                inPipe.fileHandleForWriting.write(data)
            }
            try? inPipe.fileHandleForWriting.close()
        } catch {
            DispatchQueue.main.async {
                onError("Không thể khởi chạy Codex CLI: \(error.localizedDescription)")
            }
            return
        }

        process.waitUntilExit()
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil

        let remOut = outPipe.fileHandleForReading.readDataToEndOfFile()
        let remErr = errPipe.fileHandleForReading.readDataToEndOfFile()
        parseQueue.sync {
            if !remOut.isEmpty { outBuffer.append(remOut) }
            if let str = String(data: outBuffer, encoding: .utf8) {
                for rawLine in str.split(separator: "\n") {
                    handleJSONLine(rawLine.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            if !remErr.isEmpty { stderrBuffer.append(remErr) }
        }

        if handle.isCancelled { return }

        let stderrStr = String(data: stderrBuffer, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        DispatchQueue.main.async {
            if let errorMessage, emittedText.isEmpty {
                onError(errorMessage)
            } else if !emittedText.isEmpty {
                onComplete(emittedText)
            } else {
                onError(stderrStr.isEmpty ? "Codex không trả về kết quả (exit \(process.terminationStatus))." : stderrStr)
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
        onDelta: @escaping @MainActor (String) -> Void,
        onComplete: @escaping @MainActor (String) -> Void,
        onError: @escaping @MainActor (String) -> Void
    ) {
        guard let geminiPath = CLIEnvironment.resolveBinary("gemini") else {
            DispatchQueue.main.async {
                onError("Không tìm thấy `gemini` CLI trên máy.")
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
            try? imgData.write(to: imgURL)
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

        var accumulated = ""
        var outBuffer = Data()
        var stderrBuffer = Data()
        var plainLines: [String] = []
        let parseQueue = DispatchQueue(label: "com.cursorai.gemini.parse")

        func parseGeminiLine(_ line: String) {
            guard !line.isEmpty else { return }
            if line.hasPrefix("{"),
               let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
               let type = obj["type"] as? String {
                if type == "message", (obj["role"] as? String) == "assistant",
                   let content = obj["content"] as? String {
                    let isDelta = (obj["delta"] as? Bool) ?? true
                    if isDelta {
                        accumulated += content
                        DispatchQueue.main.async {
                            if !handle.isCancelled { onDelta(content) }
                        }
                    } else if content.hasPrefix(accumulated) {
                        let diff = String(content.dropFirst(accumulated.count))
                        accumulated = content
                        if !diff.isEmpty {
                            DispatchQueue.main.async {
                                if !handle.isCancelled { onDelta(diff) }
                            }
                        }
                    }
                } else if type == "result", let response = obj["response"] as? String, accumulated.isEmpty {
                    accumulated = response
                    DispatchQueue.main.async {
                        if !handle.isCancelled { onDelta(response) }
                    }
                }
            } else {
                plainLines.append(line)
            }
        }

        outPipe.fileHandleForReading.readabilityHandler = { fh in
            let chunk = fh.availableData
            if chunk.isEmpty {
                fh.readabilityHandler = nil
                return
            }
            parseQueue.async {
                outBuffer.append(chunk)
                while let nlIndex = outBuffer.firstIndex(of: 0x0A) {
                    let lineData = outBuffer.subdata(in: 0..<nlIndex)
                    outBuffer.removeSubrange(0...nlIndex)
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
                stderrBuffer.append(chunk)
            }
        }

        do {
            try process.run()
        } catch {
            DispatchQueue.main.async {
                onError("Không thể khởi chạy Gemini CLI: \(error.localizedDescription)")
            }
            return
        }

        process.waitUntilExit()
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil

        let remOut = outPipe.fileHandleForReading.readDataToEndOfFile()
        let remErr = errPipe.fileHandleForReading.readDataToEndOfFile()
        parseQueue.sync {
            if !remOut.isEmpty { outBuffer.append(remOut) }
            if let str = String(data: outBuffer, encoding: .utf8) {
                for rawLine in str.split(separator: "\n") {
                    parseGeminiLine(rawLine.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            if !remErr.isEmpty { stderrBuffer.append(remErr) }
        }

        if handle.isCancelled { return }

        let stderrStr = String(data: stderrBuffer, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        DispatchQueue.main.async {
            if !accumulated.isEmpty {
                onComplete(accumulated)
            } else {
                let errMsg = !plainLines.isEmpty ? plainLines.joined(separator: "\n") : stderrStr
                onError(errMsg.isEmpty ? "Gemini CLI không trả về kết quả (exit \(process.terminationStatus))." : errMsg)
            }
        }
    }
}
