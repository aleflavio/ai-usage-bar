import Foundation

enum ProviderID: String, CaseIterable, Identifiable {
    case claude
    case antigravity
    case codex
    case ollama
    case copilot

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .antigravity: return "Antigravity / Gemini"
        case .codex: return "Codex CLI"
        case .ollama: return "Llama (Ollama)"
        case .copilot: return "GitHub Copilot"
        }
    }

    var shortCode: String {
        switch self {
        case .claude: return "C"
        case .antigravity: return "G"
        case .codex: return "X"
        case .ollama: return "L"
        case .copilot: return "CP"
        }
    }

    var isOptional: Bool {
        switch self {
        case .claude, .antigravity: return false
        case .codex, .ollama, .copilot: return true
        }
    }
}

enum ClaudePlan: String, CaseIterable, Identifiable {
    case pro
    case max5
    case max20
    case custom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .pro: return "Pro"
        case .max5: return "Max 5x"
        case .max20: return "Max 20x"
        case .custom: return "Custom"
        }
    }

    /// Limite estimado de custo equivalente (USD) por janela de 5h (ref. Claude-Code-Usage-Monitor).
    var costLimit5hUSD: Double {
        switch self {
        case .pro: return 18.0
        case .max5: return 35.0
        case .max20: return 140.0
        case .custom: return 35.0
        }
    }

    /// Limite estimado de tokens (input + output, sem cache) por janela de 5h.
    var defaultTokenLimit5h: Int {
        switch self {
        case .pro: return 19_000
        case .max5: return 88_000
        case .max20: return 220_000
        case .custom: return 50_000
        }
    }
}

enum ClaudeUsagePromo {
    // Holiday 2026 Usage Promotion: Dec 21, 2026 11:00 AM PT -> Jan 3, 2027 4:00 PM PT (Jan 4, 2027 00:00 UTC)
    static let startDate = UsageFormatting.parseISO8601("2026-12-21T19:00:00Z")!
    static let endDate = UsageFormatting.parseISO8601("2027-01-04T00:00:00Z")!

    static func isHoliday2026Active(at date: Date = Date()) -> Bool {
        date >= startDate && date < endDate
    }

    static func multiplier(for plan: ClaudePlan, at date: Date = Date()) -> Double {
        guard plan != .custom, isHoliday2026Active(at: date) else { return 1.0 }
        return 2.0
    }
}

enum MenuBarDisplayMode: String, CaseIterable, Identifiable {
    case percent
    case iconOnly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .percent: return "Percentuais"
        case .iconOnly: return "Só ícone"
        }
    }
}

struct TokenTotals: Equatable {
    var input: Int = 0
    var output: Int = 0
    var cacheCreation: Int = 0
    var cacheRead: Int = 0

    /// Tokens diretos de entrada + saída (exclui cache_creation e cache_read).
    var billableActive: Int { input + output }
    var totalAll: Int { input + output + cacheCreation + cacheRead }

    mutating func add(_ other: TokenTotals) {
        input += other.input
        output += other.output
        cacheCreation += other.cacheCreation
        cacheRead += other.cacheRead
    }
}

struct ModelUsageItem: Identifiable, Equatable {
    let model: String
    let tokens: TokenTotals
    let estimatedCostUSD: Double

    var id: String { model }
    var displayName: String {
        let lower = model.lowercased()
        if lower.hasPrefix("claude-") {
            return lower
                .replacingOccurrences(of: "claude-", with: "")
                .replacingOccurrences(of: "-", with: " ")
                .capitalized
        }
        return model
    }
}

struct DailyUsageBucket: Identifiable, Equatable {
    let dayStart: Date
    let label: String
    let activeTokens: Int
    let estimatedCostUSD: Double

    var id: Date { dayStart }
}

struct ClaudeUsageSnapshot: Equatable {
    var activeBlockStart: Date?
    var activeBlockReset: Date?
    var activeBlockTokens: TokenTotals = TokenTotals()
    var activeBlockCostUSD: Double = 0
    var activeBlockMessages: Int = 0
    var burnRatePerMinute: Double = 0

    var todayTokens: TokenTotals = TokenTotals()
    var todayCostUSD: Double = 0
    var todayMessages: Int = 0

    var weekTokens: TokenTotals = TokenTotals()
    var weekCostUSD: Double = 0
    var daily7d: [DailyUsageBucket] = []
    var models7d: [ModelUsageItem] = []

    var filesScanned: Int = 0
    var errorMessage: String?

    func usedFraction(limit: Int) -> Double {
        guard limit > 0 else { return 0 }
        return min(max(Double(activeBlockTokens.billableActive) / Double(limit), 0), 1.5)
    }

    func costUsedFraction(costLimitUSD: Double) -> Double {
        guard costLimitUSD > 0 else { return 0 }
        return min(max(activeBlockCostUSD / costLimitUSD, 0), 1.5)
    }

    func projectedExhaustionDate(limit: Int, now: Date) -> Date? {
        guard limit > 0, burnRatePerMinute > 0 else { return nil }
        let remaining = limit - activeBlockTokens.billableActive
        guard remaining > 0 else { return now }
        let minutesLeft = Double(remaining) / burnRatePerMinute
        let candidate = now.addingTimeInterval(minutesLeft * 60)
        if let reset = activeBlockReset, candidate >= reset {
            return nil
        }
        return candidate
    }

    func projectedCostExhaustionDate(costLimitUSD: Double, now: Date) -> Date? {
        guard costLimitUSD > 0, let first = activeBlockStart else { return nil }
        let elapsedMinutes = max(now.timeIntervalSince(first) / 60.0, 1.0)
        let costPerMinute = activeBlockCostUSD / elapsedMinutes
        guard costPerMinute > 0 else { return nil }
        let remaining = costLimitUSD - activeBlockCostUSD
        guard remaining > 0 else { return now }
        let minutesLeft = remaining / costPerMinute
        let candidate = now.addingTimeInterval(minutesLeft * 60)
        if let reset = activeBlockReset, candidate >= reset {
            return nil
        }
        return candidate
    }
}

struct AntigravityQuotaBucket: Identifiable, Equatable {
    let id: String
    let groupName: String
    let name: String
    let window: String
    let remainingFraction: Double
    let resetTime: Date?
    let descriptionText: String

    var usedFraction: Double {
        min(max(1.0 - remainingFraction, 0), 1.0)
    }

    var usedPercent: Int {
        Int((usedFraction * 100).rounded())
    }

    var remainingPercent: Int {
        Int((min(max(remainingFraction, 0), 1.0) * 100).rounded())
    }
}

struct AntigravityUsageSnapshot: Equatable {
    var quotaGroups: [String] = []
    var buckets: [AntigravityQuotaBucket] = []
    var quotaFetchedAt: Date?
    var quotaError: String?

    var fiveHourTokens: TokenTotals = TokenTotals()
    var todayTokens: TokenTotals = TokenTotals()
    var weekTokens: TokenTotals = TokenTotals()
    var models7d: [ModelUsageItem] = []
    var transcriptFilesScanned: Int = 0
    var transcriptError: String?

    var geminiFiveHourBucket: AntigravityQuotaBucket? {
        buckets.first { $0.id == "gemini-5h" }
            ?? buckets.first { $0.groupName.lowercased().contains("gemini") && $0.window == "5h" }
    }

    var geminiWeeklyBucket: AntigravityQuotaBucket? {
        buckets.first { $0.id == "gemini-weekly" }
            ?? buckets.first { $0.groupName.lowercased().contains("gemini") && $0.window == "weekly" }
    }

    var thirdPartyBuckets: [AntigravityQuotaBucket] {
        buckets.filter { !$0.groupName.lowercased().contains("gemini") }
    }
}

struct CodexRateLimitWindow: Equatable {
    let label: String
    let usedPercent: Double
    let resetAt: Date?

    var usedFraction: Double {
        min(max(usedPercent / 100.0, 0), 1.0)
    }

    var usedPercentInt: Int {
        Int(usedPercent.rounded())
    }
}

struct CodexUsageSnapshot: Equatable {
    var isDetected: Bool = false
    var fiveHourTokens: TokenTotals = TokenTotals()
    var todayTokens: TokenTotals = TokenTotals()
    var weekTokens: TokenTotals = TokenTotals()
    var primaryLimit: CodexRateLimitWindow?
    var secondaryLimit: CodexRateLimitWindow?
    var lastModelContextWindow: Int?
    var filesScanned: Int = 0
    var errorMessage: String?
}

struct OllamaRunningModel: Identifiable, Equatable {
    let name: String
    let sizeBytes: Int64
    let vramBytes: Int64
    let expiresAt: Date?

    var id: String { name }

    var sizeGB: Double {
        Double(max(vramBytes, sizeBytes)) / 1_073_741_824.0
    }
}

struct OllamaUsageSnapshot: Equatable {
    var isBinaryInstalled: Bool = false
    var isServerOnline: Bool = false
    var installedModels: [String] = []
    var runningModels: [OllamaRunningModel] = []
    var promptTokensTotal: Int?
    var completionTokensTotal: Int?
    var requestsRunning: Int?
    var fetchedAt: Date?
    var errorMessage: String?
}

struct CopilotQuotaWindow: Identifiable, Equatable {
    let id: String
    let displayName: String
    let usedPercent: Double
    let entitlement: Int?
    let remaining: Int?
    let unlimited: Bool
    let resetAt: Date?

    var usedFraction: Double {
        min(max(usedPercent / 100.0, 0), 1.0)
    }

    var usedPercentInt: Int {
        Int(usedPercent.rounded())
    }
}

struct CopilotUsageSnapshot: Equatable {
    var isCLIAvailable: Bool = false
    var plan: String?
    var quotas: [CopilotQuotaWindow] = []
    var fetchedAt: Date?
    var errorMessage: String?

    var primaryQuota: CopilotQuotaWindow? {
        quotas.first { $0.id == "premium_interactions" && !$0.unlimited }
            ?? quotas.first { !$0.unlimited }
    }
}

enum UsageFormatting {
    static func parseISO8601(_ string: String) -> Date? {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: string) { return d }

        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: string)
    }

    static func compactTokens(_ count: Int) -> String {
        let absVal = abs(count)
        if absVal >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000.0)
        } else if absVal >= 1_000 {
            return String(format: "%.1fk", Double(count) / 1_000.0)
        }
        return "\(count)"
    }

    static func usd(_ value: Double) -> String {
        if value < 0.01 && value > 0 {
            return "<$0.01"
        }
        return String(format: "$%.2f", value)
    }

    static func countdown(until target: Date?, now: Date = Date()) -> String {
        guard let target else { return "—" }
        let seconds = Int(target.timeIntervalSince(now))
        if seconds <= 0 { return "agora" }
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let minutes = (seconds % 3_600) / 60
        if days > 0 {
            return "\(days)d \(hours)h"
        } else if hours > 0 {
            return "\(hours)h \(minutes)m"
        } else {
            return "\(max(minutes, 1))m"
        }
    }

    static func weekdayShort(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.calendar = calendar
        formatter.dateFormat = "EEEEE"
        return formatter.string(abbreviation: date)
    }
}

private extension DateFormatter {
    func string(abbreviation date: Date) -> String {
        string(from: date).uppercased()
    }
}
