import Foundation

struct AntigravityUsageParser {
    static func defaultGeminiRoot() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini", isDirectory: true)
    }

    static func locateAgyBinary() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    /// Executa `agy -p "/usage" --output-format json` com timeout curto.
    static func fetchOfficialQuota(timeoutSeconds: Int = 15) -> (buckets: [AntigravityQuotaBucket], groups: [String], error: String?) {
        guard let binary = locateAgyBinary() else {
            return ([], [], "Binário `agy` não encontrado.")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["-p", "/usage", "--output-format", "json", "--print-timeout", "\(timeoutSeconds)s"]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return ([], [], "Falha ao executar agy: \(error.localizedDescription)")
        }

        let deadline = Date().addingTimeInterval(TimeInterval(timeoutSeconds + 5))
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        if process.isRunning {
            process.terminate()
            return ([], [], "Timeout ao consultar `agy /usage`.")
        }

        let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0 else {
            let errText = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return ([], [], errText.isEmpty ? "agy saiu com código \(process.terminationStatus)." : errText)
        }

        return parseQuotaJSON(data)
    }

    static func parseQuotaJSON(_ data: Data) -> (buckets: [AntigravityQuotaBucket], groups: [String], error: String?) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ([], [], "Saída JSON inválida do `agy /usage`.")
        }

        guard let command = root["command"] as? [String: Any],
              let cmdData = command["data"] as? [String: Any],
              let groups = cmdData["groups"] as? [[String: Any]] else {
            return ([], [], "Campo `command.data.groups` ausente na saída do agy.")
        }

        var parsedBuckets: [AntigravityQuotaBucket] = []
        var groupNames: [String] = []

        for group in groups {
            let gName = (group["name"] as? String) ?? "Desconhecido"
            groupNames.append(gName)
            guard let buckets = group["buckets"] as? [[String: Any]] else { continue }
            for b in buckets {
                let id = (b["id"] as? String) ?? "\(gName)-\(parsedBuckets.count)"
                let name = (b["name"] as? String) ?? id
                let window = (b["window"] as? String) ?? ""
                let remaining = (b["remaining_fraction"] as? NSNumber)?.doubleValue ?? 1.0
                let resetStr = b["reset_time"] as? String
                let resetDate = resetStr.flatMap(UsageFormatting.parseISO8601)
                let desc = (b["description"] as? String) ?? ""
                parsedBuckets.append(
                    AntigravityQuotaBucket(
                        id: id,
                        groupName: gName,
                        name: name,
                        window: window,
                        remainingFraction: remaining,
                        resetTime: resetDate,
                        descriptionText: desc
                    )
                )
            }
        }

        return (parsedBuckets, groupNames, nil)
    }

    /// Lê apenas contadores numéricos de tokens nos `transcript.jsonl` locais de `~/.gemini/antigravity*/brain`.
    static func parseLocalTranscripts(
        geminiRoot: URL = defaultGeminiRoot(),
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> (fiveHour: TokenTotals, today: TokenTotals, week: TokenTotals, models7d: [ModelUsageItem], files: Int, error: String?) {
        let fm = FileManager.default
        let subdirs = ["antigravity-cli", "antigravity", "antigravity-ide"]
        let cutoff8d = now.addingTimeInterval(-8 * 86_400)
        let fiveHourCutoff = now.addingTimeInterval(-5 * 3_600)
        let todayStart = calendar.startOfDay(for: now)
        let weekStart = calendar.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart

        var fiveHour = TokenTotals()
        var today = TokenTotals()
        var week = TokenTotals()
        var modelTotals: [String: TokenTotals] = [:]
        var filesScanned = 0
        var foundAnyDir = false

        for sub in subdirs {
            let brainDir = geminiRoot.appendingPathComponent("\(sub)/brain", isDirectory: true)
            guard fm.fileExists(atPath: brainDir.path) else { continue }
            foundAnyDir = true

            guard let sessions = try? fm.contentsOfDirectory(
                at: brainDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for session in sessions {
                let transcript = session.appendingPathComponent(".system_generated/logs/transcript.jsonl")
                guard let values = try? transcript.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                      values.isRegularFile == true else { continue }
                if let mtime = values.contentModificationDate, mtime < cutoff8d {
                    continue
                }
                filesScanned += 1

                guard let content = try? String(contentsOf: transcript, encoding: .utf8) else { continue }
                for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
                    guard line.contains("\"input_tokens\"") || line.contains("\"output_tokens\"") else { continue }
                    guard let data = line.data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let tsString = obj["created_at"] as? String,
                          let timestamp = UsageFormatting.parseISO8601(tsString),
                          timestamp >= cutoff8d else { continue }

                    let tokens = TokenTotals(
                        input: intValue(obj["input_tokens"]),
                        output: intValue(obj["output_tokens"]),
                        cacheCreation: 0,
                        cacheRead: intValue(obj["cache_read_tokens"])
                    )
                    guard tokens.totalAll > 0 else { continue }

                    let model = (obj["model"] as? String) ?? "gemini"
                    if timestamp >= fiveHourCutoff {
                        fiveHour.add(tokens)
                    }
                    if timestamp >= todayStart {
                        today.add(tokens)
                    }
                    if timestamp >= weekStart {
                        week.add(tokens)
                        var entry = modelTotals[model] ?? TokenTotals()
                        entry.add(tokens)
                        modelTotals[model] = entry
                    }
                }
            }
        }

        if !foundAnyDir {
            return (fiveHour, today, week, [], 0, "Nenhuma pasta ~/.gemini/antigravity* encontrada.")
        }

        let models = modelTotals
            .map { ModelUsageItem(model: $0.key, tokens: $0.value, estimatedCostUSD: 0) }
            .sorted { $0.tokens.billableActive > $1.tokens.billableActive }

        return (fiveHour, today, week, models, filesScanned, nil)
    }

    private static func intValue(_ any: Any?) -> Int {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        return 0
    }
}
