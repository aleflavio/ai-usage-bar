import Foundation

enum OllamaUsageClient {
    static let defaultBaseURL = URL(string: "http://127.0.0.1:11434")!

    static var isBinaryInstalled: Bool {
        let fm = FileManager.default
        let candidates = [
            "/opt/homebrew/bin/ollama",
            "/usr/local/bin/ollama",
            "\(fm.homeDirectoryForCurrentUser.path)/.local/bin/ollama"
        ]
        return candidates.contains { fm.isExecutableFile(atPath: $0) }
    }

    static func fetchStatus(
        baseURL: URL = defaultBaseURL,
        timeoutSeconds: TimeInterval = 2.0,
        now: Date = Date()
    ) async -> OllamaUsageSnapshot {
        var snap = OllamaUsageSnapshot(isBinaryInstalled: isBinaryInstalled)

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutSeconds
        config.timeoutIntervalForResource = timeoutSeconds
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        // 1. /api/tags (modelos instalados — também confirma se o daemon está online)
        do {
            let (data, response) = try await session.data(from: baseURL.appendingPathComponent("api/tags"))
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                snap.errorMessage = "Ollama respondeu com status inválido."
                return snap
            }
            snap.isServerOnline = true
            snap.installedModels = parseTagsJSON(data)
            snap.fetchedAt = now
        } catch {
            // Daemon desligado é estado normal; não polui como erro grave.
            snap.isServerOnline = false
            return snap
        }

        // 2. /api/ps (modelos carregados na memória agora)
        if let (data, response) = try? await session.data(from: baseURL.appendingPathComponent("api/ps")),
           let http = response as? HTTPURLResponse, http.statusCode == 200 {
            snap.runningModels = parsePSJSON(data)
        }

        // 3. /metrics (Prometheus opcional)
        if let (data, response) = try? await session.data(from: baseURL.appendingPathComponent("metrics")),
           let http = response as? HTTPURLResponse, http.statusCode == 200,
           let text = String(data: data, encoding: .utf8) {
            let parsed = parsePrometheusMetrics(text)
            snap.promptTokensTotal = parsed.promptTokens
            snap.completionTokensTotal = parsed.completionTokens
            snap.requestsRunning = parsed.requestsRunning
        }

        return snap
    }

    static func parseTagsJSON(_ data: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = root["models"] as? [[String: Any]] else { return [] }
        return models.compactMap { $0["name"] as? String }
    }

    static func parsePSJSON(_ data: Data) -> [OllamaRunningModel] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = root["models"] as? [[String: Any]] else { return [] }
        return models.compactMap { item in
            guard let name = item["name"] as? String else { return nil }
            let size = int64Value(item["size"]) ?? 0
            let vram = int64Value(item["size_vram"]) ?? 0
            let expiresAt = (item["expires_at"] as? String).flatMap(UsageFormatting.parseISO8601)
            return OllamaRunningModel(name: name, sizeBytes: size, vramBytes: vram, expiresAt: expiresAt)
        }
    }

    static func parsePrometheusMetrics(_ text: String) -> (promptTokens: Int?, completionTokens: Int?, requestsRunning: Int?) {
        var promptSum = 0.0
        var hasPrompt = false
        var completionSum = 0.0
        var hasCompletion = false
        var runningSum = 0.0
        var hasRunning = false

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") { continue }

            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2, let value = Double(parts.last!) else { continue }
            let metric = String(parts[0])

            if metric == "ollama_prompt_tokens_total" || metric.hasPrefix("ollama_prompt_tokens_total{") {
                promptSum += value
                hasPrompt = true
            } else if metric == "ollama_completion_tokens_total" || metric.hasPrefix("ollama_completion_tokens_total{") {
                completionSum += value
                hasCompletion = true
            } else if metric == "ollama_requests_running" || metric.hasPrefix("ollama_requests_running{") {
                runningSum += value
                hasRunning = true
            }
        }

        return (
            hasPrompt ? Int(promptSum.rounded()) : nil,
            hasCompletion ? Int(completionSum.rounded()) : nil,
            hasRunning ? Int(runningSum.rounded()) : nil
        )
    }

    private static func int64Value(_ value: Any?) -> Int64? {
        if let i = value as? Int64 { return i }
        if let i = value as? Int { return Int64(i) }
        if let n = value as? NSNumber { return n.int64Value }
        return nil
    }
}
