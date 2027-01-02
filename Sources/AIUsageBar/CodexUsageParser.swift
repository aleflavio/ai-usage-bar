import Foundation

enum CodexUsageParser {
    private static let lookbackSeconds: TimeInterval = 8 * 86_400

    static var defaultSessionsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex", isDirectory: true)
            .appendingPathComponent("sessions", isDirectory: true)
    }

    static var isInstalled: Bool {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
        if fm.fileExists(atPath: home.path) { return true }
        let candidates = ["/opt/homebrew/bin/codex", "/usr/local/bin/codex", "\(fm.homeDirectoryForCurrentUser.path)/.local/bin/codex"]
        return candidates.contains { fm.isExecutableFile(atPath: $0) }
    }

    static func parse(
        sessionsDirectory: URL = defaultSessionsDirectory,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> CodexUsageSnapshot {
        let fm = FileManager.default
        var snap = CodexUsageSnapshot(isDetected: fm.fileExists(atPath: sessionsDirectory.path) || isInstalled)

        guard fm.fileExists(atPath: sessionsDirectory.path) else {
            return snap
        }

        let cutoffMtime = now.addingTimeInterval(-lookbackSeconds)
        let fiveHourCutoff = now.addingTimeInterval(-5 * 3_600)
        let todayStart = calendar.startOfDay(for: now)
        let weekStart = calendar.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart

        guard let enumerator = fm.enumerator(
            at: sessionsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            snap.errorMessage = "Não foi possível enumerar ~/.codex/sessions."
            return snap
        }

        var latestRateTimestamp: Date?
        var filesScanned = 0

        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension == "jsonl" else { continue }
            guard let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            if let mtime = values.contentModificationDate, mtime < cutoffMtime {
                continue
            }

            filesScanned += 1
            guard let data = try? Data(contentsOf: fileURL),
                  let content = String(data: data, encoding: .utf8) else { continue }

            // `total_token_usage` costuma ser cumulativo por sessão; usamos deltas por arquivo.
            var prevInput = 0
            var prevOutput = 0
            var prevCached = 0

            for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
                guard let lineData = line.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { continue }

                guard (obj["type"] as? String) == "event_msg",
                      let payload = obj["payload"] as? [String: Any],
                      (payload["type"] as? String) == "token_count" else { continue }

                let timestampStr = (obj["timestamp"] as? String) ?? (payload["timestamp"] as? String)
                let ts = timestampStr.flatMap(UsageFormatting.parseISO8601)
                    ?? values.contentModificationDate
                    ?? now

                if let info = payload["info"] as? [String: Any] {
                    if let ctxWindow = intValue(info["model_context_window"]) {
                        snap.lastModelContextWindow = ctxWindow
                    }
                    if let total = info["total_token_usage"] as? [String: Any] {
                        let input = intValue(total["input_tokens"]) ?? 0
                        let output = intValue(total["output_tokens"]) ?? 0
                        let cached = intValue(total["cached_input_tokens"]) ?? 0

                        let deltaIn = max(0, input - prevInput)
                        let deltaOut = max(0, output - prevOutput)
                        let deltaCached = max(0, cached - prevCached)

                        prevInput = max(prevInput, input)
                        prevOutput = max(prevOutput, output)
                        prevCached = max(prevCached, cached)

                        let delta = TokenTotals(
                            input: deltaIn,
                            output: deltaOut,
                            cacheCreation: 0,
                            cacheRead: deltaCached
                        )

                        if ts >= fiveHourCutoff {
                            snap.fiveHourTokens.add(delta)
                        }
                        if ts >= todayStart {
                            snap.todayTokens.add(delta)
                        }
                        if ts >= weekStart {
                            snap.weekTokens.add(delta)
                        }
                    }
                }

                if let rateLimits = payload["rate_limits"] as? [String: Any] {
                    if latestRateTimestamp == nil || ts >= latestRateTimestamp! {
                        latestRateTimestamp = ts
                        if let primary = parseRateWindow(rateLimits["primary"], fallbackLabel: "Janela 5h") {
                            snap.primaryLimit = primary
                        }
                        if let secondary = parseRateWindow(rateLimits["secondary"], fallbackLabel: "Semanal") {
                            snap.secondaryLimit = secondary
                        }
                    }
                }
            }
        }

        snap.filesScanned = filesScanned
        return snap
    }

    private static func parseRateWindow(_ raw: Any?, fallbackLabel: String) -> CodexRateLimitWindow? {
        guard let dict = raw as? [String: Any],
              let usedPercent = doubleValue(dict["used_percent"]) else { return nil }

        let resetAt: Date?
        if let epoch = doubleValue(dict["resets_at"]) {
            resetAt = Date(timeIntervalSince1970: epoch)
        } else if let iso = dict["resets_at"] as? String {
            resetAt = UsageFormatting.parseISO8601(iso)
        } else {
            resetAt = nil
        }

        let label: String
        if let mins = intValue(dict["window_minutes"]) {
            if mins >= 10_080 {
                label = "Semanal"
            } else if mins >= 60 {
                label = "\(mins / 60) horas"
            } else {
                label = "\(mins)m"
            }
        } else {
            label = fallbackLabel
        }

        return CodexRateLimitWindow(label: label, usedPercent: usedPercent, resetAt: resetAt)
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
