import Foundation
import SwiftUI

@MainActor
final class UsageMonitor: ObservableObject {
    @Published var claude: ClaudeUsageSnapshot = ClaudeUsageSnapshot()
    @Published var claudeOAuth: ClaudeOAuthSnapshot?
    @Published var claudeOAuthError: String?
    @Published var antigravity: AntigravityUsageSnapshot = AntigravityUsageSnapshot()
    @Published var codex: CodexUsageSnapshot = CodexUsageSnapshot()
    @Published var ollama: OllamaUsageSnapshot = OllamaUsageSnapshot()
    @Published var copilot: CopilotUsageSnapshot = CopilotUsageSnapshot()
    @Published var isRefreshing = false
    @Published var lastUpdated: Date?

    @AppStorage("claudePlan") var claudePlanRaw: String = ClaudePlan.pro.rawValue
    @AppStorage("claudeCustomCostLimit5h") var claudeCustomCostLimit5h: Double = 18.0
    @AppStorage("refreshIntervalSeconds") var refreshIntervalSeconds: Int = 60
    @AppStorage("menuBarDisplayMode") var menuBarDisplayModeRaw: String = MenuBarDisplayMode.percent.rawValue
    @AppStorage("showCodexProvider") var showCodexProvider: Bool = false
    @AppStorage("showOllamaProvider") var showOllamaProvider: Bool = false
    @AppStorage("showCopilotProvider") var showCopilotProvider: Bool = false

    private var timer: Timer?
    private let remoteMinInterval: TimeInterval = 300 // 5 min entre chamadas ao OAuth do Claude e `agy /usage`

    var claudePlan: ClaudePlan {
        get { ClaudePlan(rawValue: claudePlanRaw) ?? .pro }
        set {
            claudePlanRaw = newValue.rawValue
            objectWillChange.send()
        }
    }

    var menuBarDisplayMode: MenuBarDisplayMode {
        get { MenuBarDisplayMode(rawValue: menuBarDisplayModeRaw) ?? .percent }
        set {
            menuBarDisplayModeRaw = newValue.rawValue
            objectWillChange.send()
        }
    }

    var isClaudePromo2xActive: Bool {
        ClaudeUsagePromo.multiplier(for: claudePlan) > 1.0
    }

    var activeClaudeCostLimit5h: Double {
        let base = claudePlan == .custom ? max(claudeCustomCostLimit5h, 1.0) : claudePlan.costLimit5hUSD
        return base * ClaudeUsagePromo.multiplier(for: claudePlan)
    }

    var claudeFiveHourFraction: Double {
        if let oauth5h = claudeOAuth?.fiveHour {
            return oauth5h.usedFraction
        }
        return claude.costUsedFraction(costLimitUSD: activeClaudeCostLimit5h)
    }

    var claudeUsedPercent: Int {
        if let oauth5h = claudeOAuth?.fiveHour {
            return oauth5h.usedPercentInt
        }
        return Int((claude.costUsedFraction(costLimitUSD: activeClaudeCostLimit5h) * 100).rounded())
    }

    var geminiUsedPercent: Int? {
        antigravity.geminiFiveHourBucket?.usedPercent
    }

    var menuBarLabel: String {
        if menuBarDisplayMode == .iconOnly {
            return ""
        }
        var parts: [String] = ["C \(claudeUsedPercent)%"]
        if let g = geminiUsedPercent {
            parts.append("G \(g)%")
        } else {
            parts.append("G —")
        }
        if showCodexProvider, let x = codex.primaryLimit?.usedPercentInt {
            parts.append("X \(x)%")
        }
        if showCopilotProvider, let cp = copilot.primaryQuota?.usedPercentInt {
            parts.append("CP \(cp)%")
        }
        return parts.joined(separator: " · ")
    }

    var highestSeverityFraction: Double {
        let c = claudeFiveHourFraction
        let g = antigravity.geminiFiveHourBucket?.usedFraction ?? 0
        let x = showCodexProvider ? (codex.primaryLimit?.usedFraction ?? 0) : 0
        let cp = showCopilotProvider ? (copilot.primaryQuota?.usedFraction ?? 0) : 0
        return max(c, g, x, cp)
    }

    func isProviderEnabled(_ id: ProviderID) -> Bool {
        switch id {
        case .claude, .antigravity: return true
        case .codex: return showCodexProvider
        case .ollama: return showOllamaProvider
        case .copilot: return showCopilotProvider
        }
    }

    func setProviderEnabled(_ id: ProviderID, _ enabled: Bool) {
        switch id {
        case .claude, .antigravity: return
        case .codex: showCodexProvider = enabled
        case .ollama: showOllamaProvider = enabled
        case .copilot: showCopilotProvider = enabled
        }
        objectWillChange.send()
        if enabled {
            refresh(forceQuota: true)
        }
    }

    func start() {
        refresh(forceQuota: true)
        restartTimer()
    }

    func restartTimer() {
        timer?.invalidate()
        let interval = TimeInterval(max(refreshIntervalSeconds, 15))
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh(forceQuota: false)
            }
        }
    }

    func refresh(forceQuota: Bool = false) {
        guard !isRefreshing else { return }
        isRefreshing = true

        let shouldFetchGeminiQuota: Bool
        if forceQuota {
            shouldFetchGeminiQuota = true
        } else if let last = antigravity.quotaFetchedAt {
            shouldFetchGeminiQuota = Date().timeIntervalSince(last) >= remoteMinInterval
        } else {
            shouldFetchGeminiQuota = true
        }

        let shouldFetchClaudeOAuth: Bool
        if forceQuota {
            shouldFetchClaudeOAuth = true
        } else if let last = claudeOAuth?.fetchedAt {
            shouldFetchClaudeOAuth = Date().timeIntervalSince(last) >= remoteMinInterval
        } else {
            shouldFetchClaudeOAuth = true
        }

        let currentAntigravity = antigravity
        let currentClaudeOAuth = claudeOAuth
        let currentClaudeOAuthError = claudeOAuthError
        let currentCodex = codex
        let currentOllama = ollama
        let currentCopilot = copilot
        let fetchCodex = showCodexProvider
        let fetchOllama = showOllamaProvider
        let fetchCopilot = showCopilotProvider

        let shouldFetchCopilotQuota: Bool
        if !fetchCopilot {
            shouldFetchCopilotQuota = false
        } else if forceQuota {
            shouldFetchCopilotQuota = true
        } else if let last = currentCopilot.fetchedAt {
            shouldFetchCopilotQuota = Date().timeIntervalSince(last) >= remoteMinInterval
        } else {
            shouldFetchCopilotQuota = true
        }

        Task.detached(priority: .utility) { [weak self] in
            let now = Date()
            let claudeSnapshot = ClaudeUsageParser.parse(now: now)
            let localAG = AntigravityUsageParser.parseLocalTranscripts(now: now)

            var agSnapshot = currentAntigravity
            agSnapshot.fiveHourTokens = localAG.fiveHour
            agSnapshot.todayTokens = localAG.today
            agSnapshot.weekTokens = localAG.week
            agSnapshot.models7d = localAG.models7d
            agSnapshot.transcriptFilesScanned = localAG.files
            agSnapshot.transcriptError = localAG.error

            if shouldFetchGeminiQuota {
                let q = AntigravityUsageParser.fetchOfficialQuota(timeoutSeconds: 15)
                if !q.buckets.isEmpty || q.error != nil {
                    agSnapshot.quotaGroups = q.groups
                    agSnapshot.buckets = q.buckets
                    agSnapshot.quotaError = q.error
                    if q.error == nil {
                        agSnapshot.quotaFetchedAt = now
                    }
                }
            }

            var nextClaudeOAuth = currentClaudeOAuth
            var nextClaudeOAuthError = currentClaudeOAuthError
            if shouldFetchClaudeOAuth {
                let result = await ClaudeOAuthClient.fetchUsage(timeoutSeconds: 10)
                if let snap = result.snapshot {
                    nextClaudeOAuth = snap
                    nextClaudeOAuthError = nil
                } else {
                    nextClaudeOAuthError = result.error
                }
            }

            let nextCodex: CodexUsageSnapshot
            if fetchCodex {
                nextCodex = CodexUsageParser.parse(now: now)
            } else {
                var snap = currentCodex
                snap.isDetected = CodexUsageParser.isInstalled
                nextCodex = snap
            }

            let nextOllama: OllamaUsageSnapshot
            if fetchOllama {
                nextOllama = await OllamaUsageClient.fetchStatus(now: now)
            } else {
                var snap = currentOllama
                snap.isBinaryInstalled = OllamaUsageClient.isBinaryInstalled
                nextOllama = snap
            }

            let nextCopilot: CopilotUsageSnapshot
            if shouldFetchCopilotQuota {
                nextCopilot = CopilotUsageClient.fetchUsage(timeoutSeconds: 10, now: now)
            } else if fetchCopilot {
                nextCopilot = currentCopilot
            } else {
                var snap = currentCopilot
                snap.isCLIAvailable = CopilotUsageClient.isCLIAvailable
                nextCopilot = snap
            }

            let finalAG = agSnapshot
            let finalOAuth = nextClaudeOAuth
            let finalOAuthError = nextClaudeOAuthError
            await self?.applyRefresh(
                claude: claudeSnapshot,
                claudeOAuth: finalOAuth,
                claudeOAuthError: finalOAuthError,
                antigravity: finalAG,
                codex: nextCodex,
                ollama: nextOllama,
                copilot: nextCopilot,
                updatedAt: now
            )
        }
    }

    private func applyRefresh(
        claude: ClaudeUsageSnapshot,
        claudeOAuth: ClaudeOAuthSnapshot?,
        claudeOAuthError: String?,
        antigravity: AntigravityUsageSnapshot,
        codex: CodexUsageSnapshot,
        ollama: OllamaUsageSnapshot,
        copilot: CopilotUsageSnapshot,
        updatedAt: Date
    ) {
        self.claude = claude
        self.claudeOAuth = claudeOAuth
        self.claudeOAuthError = claudeOAuthError
        self.antigravity = antigravity
        self.codex = codex
        self.ollama = ollama
        self.copilot = copilot
        self.lastUpdated = updatedAt
        self.isRefreshing = false
    }

    deinit {
        timer?.invalidate()
    }
}
