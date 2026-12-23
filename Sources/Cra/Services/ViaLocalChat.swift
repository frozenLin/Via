import Darwin
import Foundation
import Security
#if canImport(FoundationModels)
import FoundationModels
#endif

@MainActor
enum ViaLocalChat {
    static func answer(_ prompt: String) async throws -> String {
        try Task.checkCancellation()
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 3072 else { throw ChatFailure.invalid }
        let instructions = "Answer briefly in the user's language. You cannot browse or access files, tabs or accounts."
        do {
            let result: String
            #if canImport(FoundationModels)
            if #available(macOS 26.0, *), SystemLanguageModel.default.availability == .available {
                let session = LanguageModelSession(model: .default, instructions: instructions)
                let reply = try await session.respond(to: text, options: GenerationOptions(maximumResponseTokens: 512))
                result = reply.content
            } else {
                result = try await LocalOllama.answer(text, instructions: instructions)
            }
            #else
            result = try await LocalOllama.answer(text, instructions: instructions)
            #endif
            try Task.checkCancellation()
            let reply = result.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !reply.isEmpty else { throw ChatFailure.failed }
            return reply
        } catch {
            try Task.checkCancellation()
            throw error as? ChatFailure ?? .failed
        }
    }
}

private enum ChatFailure: LocalizedError {
    case invalid, unavailable, failed

    var errorDescription: String? {
        switch self {
        case .invalid: "请输入问题，长度请控制在 3072 字节以内。"
        case .unavailable: "本机模型不可用。请检查 Apple 智能，或确认已安装 Ollama 和 qwen3-vl:4b-instruct。"
        case .failed: "本机模型未能完成回答，请缩短问题或稍后重试。"
        }
    }
}

/// Each request owns one offline model snapshot and one loopback listener. No shared daemon.
private enum LocalOllama {
    static let executable = URL(fileURLWithPath: "/Applications/Ollama.app/Contents/Resources/ollama")
    static let model = "qwen3-vl:4b-instruct"

    static func answer(_ text: String, instructions: String) async throws -> String {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("via-chat-" + UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        do { try prepare(in: root) } catch { throw ChatFailure.unavailable }
        try Task.checkCancellation()

        let guardian = Process(), lifetime = Pipe(), ready = Pipe()
        guardian.executableURL = URL(fileURLWithPath: "/bin/sh")
        guardian.currentDirectoryURL = root
        guardian.arguments = ["-c", supervisor, "via-local", executable.path]
        guardian.environment = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": root.path, "TMPDIR": root.path,
            "OLLAMA_HOST": "127.0.0.1:0", "OLLAMA_MODELS": root.appendingPathComponent("models").path,
            "OLLAMA_NO_CLOUD": "1", "OLLAMA_NOPRUNE": "1", "OLLAMA_KEEP_ALIVE": "0", "OLLAMA_NUM_PARALLEL": "1"
        ]
        guardian.standardInput = lifetime
        guardian.standardOutput = ready
        guardian.standardError = FileHandle.nullDevice
        try guardian.run()
        defer {
            try? lifetime.fileHandleForWriting.close()
            guardian.waitUntilExit()
        }
        for try await line in ready.fileHandleForReading.bytes.lines {
            try Task.checkCancellation()
            guard let port = UInt16(line), port != 0, guardian.isRunning,
                  let url = URL(string: "http://127.0.0.1:\(port)/api/chat") else { throw ChatFailure.failed }
            return try await request(url, text, instructions)
        }
        throw ChatFailure.failed
    }

    // Never give a temporary server write access to the user's model store. APFS clones
    // keep the installed weights shared until changed. Fail closed on non-cloning volumes.
    private static func prepare(in root: URL) throws {
        var code: SecStaticCode?, requirement: SecRequirement?
        let rule = #"anchor apple generic and identifier "ai.ollama.ollama" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.O] = "Infra Technologies, Inc""#
        guard SecStaticCodeCreateWithPath(executable as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess else { throw ChatFailure.unavailable }

        let files = FileManager.default
        let store = files.homeDirectoryForCurrentUser.appendingPathComponent(".ollama/models")
        let snapshot = root.appendingPathComponent("models")
        func clone(_ name: String) throws -> URL {
            let source = store.appendingPathComponent(name), dest = snapshot.appendingPathComponent(name)
            try files.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard clonefile(source.path, dest.path, UInt32(CLONE_NOFOLLOW)) == 0,
                  try dest.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw ChatFailure.unavailable
            }
            return dest
        }
        func metadata(_ url: URL) throws -> [String: Any] {
            guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 65536,
                  let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
                  !json.keys.contains(where: { $0.lowercased().hasPrefix("remote") }) else { throw ChatFailure.unavailable }
            return json
        }
        func blob(_ item: [String: Any]) throws -> URL {
            guard let digest = item["digest"] as? String, digest.count == 71, digest.hasPrefix("sha256:"),
                  digest.dropFirst(7).allSatisfy({ $0.isASCII && $0.isHexDigit }) else { throw ChatFailure.unavailable }
            return try clone("blobs/sha256-" + digest.dropFirst(7))
        }
        let path = model.replacingOccurrences(of: ":", with: "/")
        let json = try metadata(clone("manifests/registry.ollama.ai/library/" + path))
        guard json["format"] as? String == "gguf", let config = json["config"] as? [String: Any],
              try metadata(blob(config))["model_format"] as? String == "gguf",
              let layers = json["layers"] as? [[String: Any]], layers.count <= 32,
              layers.contains(where: { $0["mediaType"] as? String == "application/vnd.ollama.image.model" })
        else { throw ChatFailure.unavailable }
        for layer in layers { _ = try blob(layer) }
    }

    // Only the fixed executable path is passed to the shell. EOF on the parent's
    // pipe also tears down the child if Via quits during generation.
    private static let supervisor = """
    "$1" serve </dev/null >/dev/null 2>&1 &
    child=$!
    running() { jobs -pr | grep -qx "$child"; }
    stop() {
        if running; then kill -TERM "$child"; fi
        i=0
        while running && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i+1)); done
        if running; then kill -KILL "$child"; fi
        wait "$child"
    }
    trap stop EXIT
    i=0
    while running && [ "$i" -lt 60 ]; do
        port=$(lsof -nP -a -p "$child" -iTCP -sTCP:LISTEN -Fn | sed -n 's/^n127[.]0[.]0[.]1://p')
        if [ -n "$port" ]; then
            echo "$port"
            read -r line
            exit
        fi
        sleep 0.1
        i=$((i+1))
    done
    """

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static func request(_ url: URL, _ text: String, _ instructions: String) async throws -> String {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.connectionProxyDictionary = ["HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0,
                                            "ProxyAutoConfigEnable": 0, "ProxyAutoDiscoveryEnable": 0]
        config.timeoutIntervalForResource = 75
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "stream": false, "think": false, "keep_alive": 0,
            "messages": [["role": "system", "content": instructions], ["role": "user", "content": text]],
            "options": ["num_predict": 512, "num_ctx": 4096]
        ])
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url, http.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["done"] as? Bool == true, let message = json["message"] as? [String: Any],
              let answer = message["content"] as? String else { throw ChatFailure.failed }
        return answer
    }
}
