import Foundation

enum SelfTest {
    static func run() -> Bool {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("ai-usage-bar-selftest-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        do {
            try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        } catch {
            fputs("FAIL: não conseguiu criar diretório temporário: \(error)\n", stderr)
            return false
        }

        let now = UsageFormatting.parseISO8601("2026-12-29T20:00:00Z")!

        // 1. Teste parser Claude Code (dedup + janela 5h + burn rate + custo)
        let claudeProj = tempRoot.appendingPathComponent("claude/proj-a", isDirectory: true)
        try? fm.createDirectory(at: claudeProj, withIntermediateDirectories: true)

        let claudeLines = [
            // Mesma resposta em streaming (deve deduplicar mantendo a de maior output_tokens=300)
            #"{"timestamp":"2026-12-29T19:00:00.000Z","requestId":"req-1","message":{"id":"msg-1","model":"claude-sonnet-5-6","usage":{"input_tokens":1000,"output_tokens":100,"cache_creation_input_tokens":200,"cache_read_input_tokens":5000}}}"#,
            #"{"timestamp":"2026-12-29T19:00:05.000Z","requestId":"req-1","message":{"id":"msg-1","model":"claude-sonnet-5-6","usage":{"input_tokens":1000,"output_tokens":300,"cache_creation_input_tokens":200,"cache_read_input_tokens":5000}}}"#,
            // Segunda requisição dentro de 5h
            #"{"timestamp":"2026-12-29T19:30:00Z","requestId":"req-2","message":{"id":"msg-2","model":"claude-opus-5-5","usage":{"input_tokens":500,"output_tokens":500,"cache_creation_input_tokens":0,"cache_read_input_tokens":1000}}}"#,
            // Requisição fora de 5h (mas dentro de 7d)
            #"{"timestamp":"2026-12-28T10:00:00Z","requestId":"req-3","message":{"id":"msg-3","model":"claude-sonnet-5-6","usage":{"input_tokens":2000,"output_tokens":1000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}}"#
        ].joined(separator: "\n")

        let claudeFile = claudeProj.appendingPathComponent("session.jsonl")
        try? claudeLines.write(to: claudeFile, atomically: true, encoding: .utf8)

        let claudeSnap = ClaudeUsageParser.parse(projectsDirectory: tempRoot.appendingPathComponent("claude"), now: now)
        guard claudeSnap.activeBlockMessages == 2 else {
            return fail("esperava 2 msgs deduplicadas na janela 5h, obteve \(claudeSnap.activeBlockMessages)")
        }
        // req-1 (1000+300=1300 in+out) + req-2 (500+500=1000 in+out) = 2300
        guard claudeSnap.activeBlockTokens.billableActive == 2300 else {
            return fail("esperava 2300 tokens in+out em 5h, obteve \(claudeSnap.activeBlockTokens.billableActive)")
        }
        guard claudeSnap.activeBlockTokens.cacheCreation == 200 else {
            return fail("esperava 200 cache_creation em 5h, obteve \(claudeSnap.activeBlockTokens.cacheCreation)")
        }
        guard claudeSnap.activeBlockTokens.cacheRead == 6000 else {
            return fail("esperava 6000 cache_read em 5h, obteve \(claudeSnap.activeBlockTokens.cacheRead)")
        }
        guard claudeSnap.weekTokens.billableActive == 5300 else {
            return fail("esperava 5300 tokens in+out em 7d, obteve \(claudeSnap.weekTokens.billableActive)")
        }
        guard claudeSnap.costUsedFraction(costLimitUSD: 18.0) > 0 else {
            return fail("esperava costUsedFraction > 0")
        }

        // 1b. Teste multiplicador promocional Holiday 2026 (2x até 2027-01-04T00:00:00Z)
        let duringPromo = UsageFormatting.parseISO8601("2026-12-29T21:00:00Z")!
        let afterPromo = UsageFormatting.parseISO8601("2027-01-04T00:00:01Z")!
        guard ClaudeUsagePromo.multiplier(for: .pro, at: duringPromo) == 2.0 else {
            return fail("esperava 2x ativo em 2026-12-29 para Pro")
        }
        guard ClaudeUsagePromo.multiplier(for: .pro, at: afterPromo) == 1.0 else {
            return fail("esperava 1x após 2027-01-04T00:00:00Z")
        }
        guard ClaudeUsagePromo.multiplier(for: .custom, at: duringPromo) == 1.0 else {
            return fail("esperava 1x para plano Custom")
        }
        guard claudeSnap.burnRatePerMinute > 0 else {
            return fail("esperava burnRatePerMinute > 0")
        }

        // 1c. Teste parser JSON do OAuth do Claude
        let claudeOAuthJSON = #"""
        {
          "five_hour": {"utilization": 3.0, "utilization_precise": 2.1, "resets_at": "2026-12-30T01:00:00+00:00"},
          "seven_day": {"utilization": 4.0, "utilization_precise": 3.4, "resets_at": "2027-01-01T09:00:00+00:00"},
          "seven_day_breakdown": {
            "rows": [
              {"key": "claude_code", "display_name": "Claude Code", "percent": 58},
              {"key": "chat", "display_name": "Chats", "percent": 36},
              {"key": "other", "display_name": "Other", "percent": 0}
            ]
          }
        }
        """#.data(using: .utf8)!

        let oauthParsed = ClaudeOAuthClient.parseUsageJSON(claudeOAuthJSON, fetchedAt: now)
        guard oauthParsed.error == nil, let oauthSnap = oauthParsed.snapshot else {
            return fail("falhou ao fazer parse do JSON OAuth do Claude: \(oauthParsed.error ?? "nil")")
        }
        guard oauthSnap.fiveHour?.usedPercentInt == 2 else {
            return fail("esperava 2% (de 2.1 precise) em five_hour, obteve \(oauthSnap.fiveHour?.usedPercentInt ?? -1)")
        }
        guard oauthSnap.sevenDay?.usedPercentInt == 3 else {
            return fail("esperava 3% (de 3.4 precise) em seven_day, obteve \(oauthSnap.sevenDay?.usedPercentInt ?? -1)")
        }
        guard oauthSnap.breakdownRows.count == 2 else {
            return fail("esperava 2 linhas > 0% em breakdownRows, obteve \(oauthSnap.breakdownRows.count)")
        }

        // 2. Teste parser JSON de `agy /usage`
        let agyJSON = #"""
        {
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.96,"reset_time":"2026-12-30T02:20:16Z","description":"test"},
                    {"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":0.90,"reset_time":"2026-12-30T01:11:31Z","description":"test"}
                  ]
                },
                {
                  "name": "Claude and GPT models",
                  "buckets": [
                    {"id":"3p-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":1.0,"reset_time":null,"description":""}
                  ]
                }
              ]
            }
          }
        }
        """#.data(using: .utf8)!

        let quota = AntigravityUsageParser.parseQuotaJSON(agyJSON)
        guard quota.error == nil, quota.buckets.count == 3 else {
            return fail("falhou ao fazer parse do JSON de agy /usage: \(quota.error ?? "count=\(quota.buckets.count)")")
        }
        guard let g5 = quota.buckets.first(where: { $0.id == "gemini-5h" }), g5.usedPercent == 10 else {
            return fail("esperava 10% usado em gemini-5h")
        }

        // 3. Teste parser de transcripts locais do Antigravity
        let logDir = tempRoot.appendingPathComponent("gemini/antigravity-cli/brain/session-1/.system_generated/logs", isDirectory: true)
        try? fm.createDirectory(at: logDir, withIntermediateDirectories: true)
        let agLines = [
            #"{"created_at":"2026-12-29T19:45:00Z","model":"Gemini Helium","input_tokens":1200,"output_tokens":300,"cache_read_tokens":400}"#,
            #"{"created_at":"2026-12-28T12:00:00Z","model":"Gemini Neon","input_tokens":800,"output_tokens":200,"cache_read_tokens":0}"#
        ].joined(separator: "\n")
        try? agLines.write(to: logDir.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

        let localAG = AntigravityUsageParser.parseLocalTranscripts(geminiRoot: tempRoot.appendingPathComponent("gemini"), now: now)
        guard localAG.error == nil else {
            return fail("erro inesperado em parseLocalTranscripts: \(localAG.error!)")
        }
        guard localAG.fiveHour.billableActive == 1500 else {
            return fail("esperava 1500 tokens em 5h do Antigravity, obteve \(localAG.fiveHour.billableActive)")
        }
        guard localAG.week.billableActive == 2500 else {
            return fail("esperava 2500 tokens em 7d do Antigravity, obteve \(localAG.week.billableActive)")
        }
        guard localAG.models7d.count == 2 else {
            return fail("esperava 2 modelos em 7d do Antigravity, obteve \(localAG.models7d.count)")
        }

        print("SELFTEST OK")
        return true
    }

    private static func fail(_ message: String) -> Bool {
        fputs("FAIL: \(message)\n", stderr)
        return false
    }
}
