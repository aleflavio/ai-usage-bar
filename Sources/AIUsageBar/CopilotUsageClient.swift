import Foundation

enum CopilotUsageClient {
    static var ghBinaryPath: String? {
        let fm = FileManager.default
        let candidates = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    static var isCLIAvailable: Bool {
        ghBinaryPath != nil
    }

    static func fetchUsage(timeoutSeconds: TimeInterval = 10, now: Date = Date()) -> CopilotUsageSnapshot {
        guard let ghPath = ghBinaryPath else {
            return CopilotUsageSnapshot(isCLIAvailable: false, errorMessage: "CLI `gh` não encontrado.")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ghPath)
        process.arguments = [
            "api",
            "copilot_internal/user",
            "-H", "Editor-Version: vscode/1.99.0",
            "-H", "Editor-Plugin-Version: copilot/1.250.0",
            "-H", "User-Agent: GithubCopilot/1.250.0"
        ]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return CopilotUsageSnapshot(isCLIAvailable: true, errorMessage: "Erro ao executar `gh`: \(error.localizedDescription)")
        }

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            return CopilotUsageSnapshot(isCLIAvailable: true, errorMessage: "Timeout em `gh api copilot_internal/user`.")
        }

        let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0 else {
            let errText = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let msg = (errText?.isEmpty == false) ? "Copilot indisponível (\(errText!))." : "Copilot indisponível via `gh api`."
            return CopilotUsageSnapshot(isCLIAvailable: true, errorMessage: msg)
        }

        return parseUserJSON(outData, fetchedAt: now)
    }

    static func parseUserJSON(_ data: Data, fetchedAt: Date = Date()) -> CopilotUsageSnapshot {
        var snap = CopilotUsageSnapshot(isCLIAvailable: true, fetchedAt: fetchedAt)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            snap.errorMessage = "Resposta JSON inválida do Copilot."
            return snap
        }

        snap.plan = (root["copilot_plan"] as? String)?.capitalized
        let resetAt = (root["quota_reset_date"] as? String).flatMap { raw in
            UsageFormatting.parseISO8601(raw) ?? parseYYYYMMDD(raw)
        }

        guard let snapshots = root["quota_snapshots"] as? [String: Any] else {
            snap.errorMessage = "Sem `quota_snapshots` na resposta do Copilot."
            return snap
        }

        let orderedKeys: [(String, String)] = [
            ("premium_interactions", "Premium requests"),
            ("chat", "Chat"),
            ("completions", "Completions")
        ]

        var rows: [CopilotQuotaWindow] = []
        for (key, label) in orderedKeys {
            guard let item = snapshots[key] as? [String: Any] else { continue }
            let unlimited = (item["unlimited"] as? Bool) ?? false
            let entitlement = intValue(item["entitlement"])
            let remaining = intValue(item["remaining"])
            let percentRemaining = doubleValue(item["percent_remaining"])

            let usedPercent: Double
            if unlimited {
                usedPercent = 0
            } else if let pr = percentRemaining {
                usedPercent = min(max(100.0 - pr, 0), 100.0)
            } else if let ent = entitlement, ent > 0, let rem = remaining {
                usedPercent = min(max(Double(ent - rem) / Double(ent) * 100.0, 0), 100.0)
            } else {
                usedPercent = 0
            }

            rows.append(CopilotQuotaWindow(
                id: key,
                displayName: label,
                usedPercent: usedPercent,
                entitlement: entitlement,
                remaining: remaining,
                unlimited: unlimited,
                resetAt: resetAt
            ))
        }

        snap.quotas = rows
        return snap
    }

    private static func parseYYYYMMDD(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: text)
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let d = value as? Double { return Int(d) }
        if let n = value as? NSNumber { return n.intValue }
        return nil
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber { return n.doubleValue }
        return nil
    }
}
