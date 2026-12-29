import Foundation
import SwiftUI

@MainActor
final class UsageMonitor: ObservableObject {
    @Published var claude: ClaudeUsageSnapshot = ClaudeUsageSnapshot()
    @Published var claudeOAuth: ClaudeOAuthSnapshot?
    @Published var claudeOAuthError: String?
    @Published var antigravity: AntigravityUsageSnapshot = AntigravityUsageSnapshot()
    @Published var isRefreshing = false
    @Published var lastUpdated: Date?

    @AppStorage("claudePlan") var claudePlanRaw: String = ClaudePlan.pro.rawValue
    @AppStorage("claudeCustomCostLimit5h") var claudeCustomCostLimit5h: Double = 18.0
    @AppStorage("refreshIntervalSeconds") var refreshIntervalSeconds: Int = 60
    @AppStorage("menuBarDisplayMode") var menuBarDisplayModeRaw: String = MenuBarDisplayMode.percent.rawValue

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
        let cPart = "C \(claudeUsedPercent)%"
        if let g = geminiUsedPercent {
            return "\(cPart) · G \(g)%"
        }
        return "\(cPart) · G —"
    }

    var highestSeverityFraction: Double {
        let c = claudeFiveHourFraction
        let g = antigravity.geminiFiveHourBucket?.usedFraction ?? 0
        return max(c, g)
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

            let finalAG = agSnapshot
            let finalOAuth = nextClaudeOAuth
            let finalOAuthError = nextClaudeOAuthError
            await self?.applyRefresh(
                claude: claudeSnapshot,
                claudeOAuth: finalOAuth,
                claudeOAuthError: finalOAuthError,
                antigravity: finalAG,
                updatedAt: now
            )
        }
    }

    private func applyRefresh(
        claude: ClaudeUsageSnapshot,
        claudeOAuth: ClaudeOAuthSnapshot?,
        claudeOAuthError: String?,
        antigravity: AntigravityUsageSnapshot,
        updatedAt: Date
    ) {
        self.claude = claude
        self.claudeOAuth = claudeOAuth
        self.claudeOAuthError = claudeOAuthError
        self.antigravity = antigravity
        self.lastUpdated = updatedAt
        self.isRefreshing = false
    }

    deinit {
        timer?.invalidate()
    }
}
