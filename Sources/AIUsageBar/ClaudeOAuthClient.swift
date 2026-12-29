import Foundation

struct ClaudeOAuthWindow: Equatable {
    let utilizationPercent: Double      // 0...100 (usa utilization_precise se presente)
    let resetsAt: Date?

    var usedFraction: Double {
        min(max(utilizationPercent / 100.0, 0), 1.0)
    }

    var usedPercentInt: Int {
        Int(utilizationPercent.rounded())
    }

    var remainingPercentInt: Int {
        max(0, 100 - usedPercentInt)
    }
}

struct ClaudeOAuthBreakdownRow: Identifiable, Equatable {
    let key: String
    let displayName: String
    let percent: Int

    var id: String { key }
}

struct ClaudeOAuthSnapshot: Equatable {
    let fiveHour: ClaudeOAuthWindow?
    let sevenDay: ClaudeOAuthWindow?
    let sevenDayOpus: ClaudeOAuthWindow?
    let sevenDaySonnet: ClaudeOAuthWindow?
    let breakdownRows: [ClaudeOAuthBreakdownRow]
    let fetchedAt: Date
}

enum ClaudeOAuthClient {
    private static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    private static let keychainService = "Claude Code-credentials"

    /// Lê o accessToken do Keychain em memória (nunca grava em disco nem loga o valor).
    private static func readAccessTokenFromKeychain() -> (token: String?, error: String?) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", keychainService, "-w"]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return (nil, "Não foi possível consultar o Keychain.")
        }

        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            return (nil, "Credencial do Claude Code não encontrada no Keychain.")
        }

        let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = obj["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String,
              !token.isEmpty else {
            return (nil, "Token OAuth ausente na entrada do Keychain.")
        }

        return (token, nil)
    }

    static func fetchUsage(timeoutSeconds: TimeInterval = 10) async -> (snapshot: ClaudeOAuthSnapshot?, error: String?) {
        let cred = readAccessTokenFromKeychain()
        guard let token = cred.token else {
            return (nil, cred.error)
        }

        var request = URLRequest(url: endpoint, timeoutInterval: timeoutSeconds)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return (nil, "Resposta inválida da API OAuth.")
            }
            guard http.statusCode == 200 else {
                return (nil, "API OAuth retornou HTTP \(http.statusCode).")
            }
            return parseUsageJSON(data, fetchedAt: Date())
        } catch {
            return (nil, "Falha ao consultar OAuth: \(error.localizedDescription)")
        }
    }

    static func parseUsageJSON(_ data: Data, fetchedAt: Date = Date()) -> (snapshot: ClaudeOAuthSnapshot?, error: String?) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, "JSON inválido da API OAuth.")
        }

        let fiveHour = parseWindow(root["five_hour"])
        let sevenDay = parseWindow(root["seven_day"])
        let sevenDayOpus = parseWindow(root["seven_day_opus"])
        let sevenDaySonnet = parseWindow(root["seven_day_sonnet"])

        var rows: [ClaudeOAuthBreakdownRow] = []
        if let breakdown = root["seven_day_breakdown"] as? [String: Any],
           let rawRows = breakdown["rows"] as? [[String: Any]] {
            for r in rawRows {
                let key = (r["key"] as? String) ?? ""
                let name = (r["display_name"] as? String) ?? key
                let pct = (r["percent"] as? NSNumber)?.intValue ?? 0
                if pct > 0 {
                    rows.append(ClaudeOAuthBreakdownRow(key: key, displayName: name, percent: pct))
                }
            }
        }

        if fiveHour == nil && sevenDay == nil {
            return (nil, "Campos `five_hour` e `seven_day` ausentes na resposta OAuth.")
        }

        return (
            ClaudeOAuthSnapshot(
                fiveHour: fiveHour,
                sevenDay: sevenDay,
                sevenDayOpus: sevenDayOpus,
                sevenDaySonnet: sevenDaySonnet,
                breakdownRows: rows,
                fetchedAt: fetchedAt
            ),
            nil
        )
    }

    private static func parseWindow(_ any: Any?) -> ClaudeOAuthWindow? {
        guard let dict = any as? [String: Any] else { return nil }
        let precise = (dict["utilization_precise"] as? NSNumber)?.doubleValue
        let util = (dict["utilization"] as? NSNumber)?.doubleValue
        guard let value = precise ?? util else { return nil }
        let resetDate = (dict["resets_at"] as? String).flatMap(UsageFormatting.parseISO8601)
        return ClaudeOAuthWindow(utilizationPercent: value, resetsAt: resetDate)
    }
}
