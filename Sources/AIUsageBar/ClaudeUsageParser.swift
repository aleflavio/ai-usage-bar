import Foundation

struct ClaudeUsageParser {
    private struct UsageEvent {
        let key: String
        let timestamp: Date
        let model: String
        let tokens: TokenTotals
        let costUSD: Double
    }

    /// Preços de referência por 1M de tokens (USD), usados apenas como estimativa local.
    private static func pricingPerMillion(for model: String) -> (input: Double, output: Double, cacheWrite: Double, cacheRead: Double) {
        let lower = model.lowercased()
        if lower.contains("opus") {
            return (15.0, 75.0, 18.75, 1.50)
        } else if lower.contains("haiku") {
            return (1.0, 5.0, 1.25, 0.10)
        } else {
            // Sonnet / fallback
            return (3.0, 15.0, 3.75, 0.30)
        }
    }

    static func estimateCostUSD(model: String, tokens: TokenTotals) -> Double {
        let p = pricingPerMillion(for: model)
        return (Double(tokens.input) * p.input
            + Double(tokens.output) * p.output
            + Double(tokens.cacheCreation) * p.cacheWrite
            + Double(tokens.cacheRead) * p.cacheRead) / 1_000_000.0
    }

    static func parse(
        projectsDirectory: URL = defaultProjectsDirectory(),
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> ClaudeUsageSnapshot {
        var snapshot = ClaudeUsageSnapshot()
        let fm = FileManager.default

        guard fm.fileExists(atPath: projectsDirectory.path) else {
            snapshot.errorMessage = "Pasta ~/.claude/projects não encontrada."
            return snapshot
        }

        let cutoff8d = now.addingTimeInterval(-8 * 86_400)
        guard let enumerator = fm.enumerator(
            at: projectsDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            snapshot.errorMessage = "Não foi possível ler ~/.claude/projects."
            return snapshot
        }

        var dedupedEvents: [String: UsageEvent] = [:]
        var filesScanned = 0

        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension == "jsonl" else { continue }
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  values.isRegularFile == true else { continue }
            if let mtime = values.contentModificationDate, mtime < cutoff8d {
                continue
            }
            filesScanned += 1
            parseFile(fileURL, cutoff: cutoff8d, into: &dedupedEvents)
        }

        snapshot.filesScanned = filesScanned
        let events = dedupedEvents.values.sorted { $0.timestamp < $1.timestamp }

        let fiveHourCutoff = now.addingTimeInterval(-5 * 3_600)
        let todayStart = calendar.startOfDay(for: now)
        let weekStart = calendar.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart

        var activeEvents: [UsageEvent] = []
        var modelTotals: [String: (tokens: TokenTotals, cost: Double)] = [:]
        var dailyMap: [Date: (tokens: Int, cost: Double)] = [:]

        for event in events {
            if event.timestamp >= fiveHourCutoff {
                activeEvents.append(event)
                snapshot.activeBlockTokens.add(event.tokens)
                snapshot.activeBlockCostUSD += event.costUSD
                snapshot.activeBlockMessages += 1
            }

            if event.timestamp >= todayStart {
                snapshot.todayTokens.add(event.tokens)
                snapshot.todayCostUSD += event.costUSD
                snapshot.todayMessages += 1
            }

            if event.timestamp >= weekStart {
                snapshot.weekTokens.add(event.tokens)
                snapshot.weekCostUSD += event.costUSD

                var entry = modelTotals[event.model] ?? (TokenTotals(), 0)
                entry.tokens.add(event.tokens)
                entry.cost += event.costUSD
                modelTotals[event.model] = entry

                let day = calendar.startOfDay(for: event.timestamp)
                var dayEntry = dailyMap[day] ?? (0, 0)
                dayEntry.tokens += event.tokens.billableActive
                dayEntry.cost += event.costUSD
                dailyMap[day] = dayEntry
            }
        }

        if let first = activeEvents.first {
            // Arredonda o início da janela para a hora cheia, próximo do comportamento de bloco do Claude Code.
            let comps = calendar.dateComponents([.year, .month, .day, .hour], from: first.timestamp)
            let blockStart = calendar.date(from: comps) ?? first.timestamp
            snapshot.activeBlockStart = blockStart
            snapshot.activeBlockReset = blockStart.addingTimeInterval(5 * 3_600)

            let elapsedMinutes = max(now.timeIntervalSince(first.timestamp) / 60.0, 1.0)
            snapshot.burnRatePerMinute = Double(snapshot.activeBlockTokens.billableActive) / elapsedMinutes
        }

        var buckets: [DailyUsageBucket] = []
        for offset in 0..<7 {
            if let day = calendar.date(byAdding: .day, value: offset, to: weekStart) {
                let d = dailyMap[day] ?? (0, 0)
                buckets.append(
                    DailyUsageBucket(
                        dayStart: day,
                        label: UsageFormatting.weekdayShort(day, calendar: calendar),
                        activeTokens: d.tokens,
                        estimatedCostUSD: d.cost
                    )
                )
            }
        }
        snapshot.daily7d = buckets

        snapshot.models7d = modelTotals
            .map { ModelUsageItem(model: $0.key, tokens: $0.value.tokens, estimatedCostUSD: $0.value.cost) }
            .sorted { $0.tokens.billableActive > $1.tokens.billableActive }

        return snapshot
    }

    static func defaultProjectsDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects", isDirectory: true)
    }

    private static func parseFile(_ url: URL, cutoff: Date, into deduped: inout [String: UsageEvent]) {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return }

        for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
            // Filtro rápido antes de chamar JSONSerialization em cada linha.
            guard line.contains("\"usage\"") else { continue }
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let message = obj["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any],
                  let tsString = obj["timestamp"] as? String,
                  let timestamp = UsageFormatting.parseISO8601(tsString),
                  timestamp >= cutoff else {
                continue
            }

            let tokens = TokenTotals(
                input: intValue(usage["input_tokens"]),
                output: intValue(usage["output_tokens"]),
                cacheCreation: intValue(usage["cache_creation_input_tokens"]),
                cacheRead: intValue(usage["cache_read_input_tokens"])
            )
            guard tokens.totalAll > 0 else { continue }

            let model = (message["model"] as? String) ?? "claude-unknown"
            let requestId = obj["requestId"] as? String
            let messageId = message["id"] as? String
            let uuid = obj["uuid"] as? String

            let dedupKey: String
            if let r = requestId, let m = messageId {
                dedupKey = "\(r):\(m)"
            } else if let m = messageId {
                dedupKey = m
            } else if let r = requestId {
                dedupKey = r
            } else if let u = uuid {
                dedupKey = u
            } else {
                dedupKey = "\(tsString):\(model):\(tokens.totalAll)"
            }

            let event = UsageEvent(
                key: dedupKey,
                timestamp: timestamp,
                model: model,
                tokens: tokens,
                costUSD: estimateCostUSD(model: model, tokens: tokens)
            )

            if let existing = deduped[dedupKey] {
                if event.tokens.totalAll >= existing.tokens.totalAll {
                    deduped[dedupKey] = event
                }
            } else {
                deduped[dedupKey] = event
            }
        }
    }

    private static func intValue(_ any: Any?) -> Int {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        return 0
    }
}
