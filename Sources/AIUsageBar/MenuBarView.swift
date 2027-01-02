import AppKit
import SwiftUI

struct MenuBarView: View {
    @ObservedObject var monitor: UsageMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            claudeCard

            antigravityCard

            if monitor.showCodexProvider {
                codexCard
            }

            if monitor.showOllamaProvider {
                ollamaCard
            }

            if monitor.showCopilotProvider {
                copilotCard
            }

            footer
        }
        .padding(14)
        .frame(width: 344)
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center) {
            HStack(spacing: 6) {
                Image(systemName: "gauge.with.dots.needle.33percent")
                    .foregroundStyle(.primary)
                Text("AI Usage")
                    .font(.headline)
            }

            Spacer()

            if let updated = monitor.lastUpdated {
                Text(updated.formatted(date: .omitted, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Menu {
                ForEach(ProviderID.allCases.filter(\.isOptional)) { provider in
                    Toggle(
                        providerLabel(for: provider),
                        isOn: Binding(
                            get: { monitor.isProviderEnabled(provider) },
                            set: { monitor.setProviderEnabled(provider, $0) }
                        )
                    )
                }
            } label: {
                Image(systemName: "plus.circle")
                    .font(.caption)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Ativar provedores opcionais (Codex CLI, Ollama, Copilot)")

            Button {
                monitor.refresh(forceQuota: true)
            } label: {
                if monitor.isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                }
            }
            .buttonStyle(.borderless)
            .help("Atualizar agora (inclui `agy /usage`)")
            .disabled(monitor.isRefreshing)
        }
    }

    // MARK: - Claude Card

    private var claudeCard: some View {
        let oauth = monitor.claudeOAuth
        let costLimit = monitor.activeClaudeCostLimit5h
        let fallbackFraction = monitor.claude.costUsedFraction(costLimitUSD: costLimit)
        let fallbackPct = Int((fallbackFraction * 100).rounded())
        let fallbackColor = severityColor(for: fallbackFraction)

        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Claude Code")
                        .font(.subheadline.weight(.semibold))
                    Text(claudeSubtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if oauth == nil {
                    Picker("", selection: Binding(
                        get: { monitor.claudePlan },
                        set: { monitor.claudePlan = $0 }
                    )) {
                        ForEach(ClaudePlan.allCases) { plan in
                            Text(plan.label).tag(plan)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.mini)
                    .frame(width: 82)
                } else if monitor.isClaudePromo2xActive {
                    Text("2x")
                        .font(.system(size: 9, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                        .foregroundStyle(Color.accentColor)
                        .help("Holiday 2026: uso conta metade até 03/01 21h (BRT) / 16h (PT).")
                }
            }

            if let oauth {
                if let w5 = oauth.fiveHour {
                    claudeOAuthRow(title: "Claude · 5 horas", window: w5)
                }
                if let w7 = oauth.sevenDay {
                    claudeOAuthRow(title: "Claude · Semanal", window: w7)
                }
                if !oauth.breakdownRows.isEmpty {
                    Text(oauth.breakdownRows.map { "\($0.displayName) \($0.percent)%" }.joined(separator: " · "))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            } else if let err = monitor.claude.errorMessage {
                Label(err, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                // Fallback local: janela de 5h por custo equivalente USD
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Janela 5h")
                            .font(.caption.weight(.medium))
                        if monitor.isClaudePromo2xActive {
                            Text("2x")
                                .font(.system(size: 9, weight: .semibold))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                                .foregroundStyle(Color.accentColor)
                                .help("Holiday 2026: uso conta metade até 03/01 21h (BRT) / 16h (PT).")
                        }
                        Spacer()
                        Text("\(fallbackPct)%")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(fallbackColor)
                            .monospacedDigit()
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text("\(UsageFormatting.usd(monitor.claude.activeBlockCostUSD)) / \(UsageFormatting.usd(costLimit))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }

                    UsageProgressBar(fraction: fallbackFraction, color: fallbackColor)

                    HStack {
                        if let reset = monitor.claude.activeBlockReset {
                            Text("Reset em \(UsageFormatting.countdown(until: reset))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Sem atividade nas últimas 5h")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        if monitor.claude.burnRatePerMinute > 0 {
                            Text("\(UsageFormatting.compactTokens(Int(monitor.claude.burnRatePerMinute))) tok/min")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }

                    if let exhausted = monitor.claude.projectedCostExhaustionDate(costLimitUSD: costLimit, now: Date()) {
                        Text("Projeção: atinge o limite em \(UsageFormatting.countdown(until: exhausted))")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }

                if monitor.claudePlan == .custom {
                    HStack {
                        Text("Limite custom 5h (USD):")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Stepper(
                            value: $monitor.claudeCustomCostLimit5h,
                            in: 5.0...300.0,
                            step: 5.0
                        ) {
                            Text(UsageFormatting.usd(monitor.claudeCustomCostLimit5h))
                                .font(.caption2.monospacedDigit())
                        }
                        .controlSize(.mini)
                    }
                }
            }

            if monitor.claude.errorMessage == nil {
                Divider()

                // Totais rápidos (dados locais)
                HStack(spacing: 12) {
                    metricCell(
                        title: "Hoje",
                        value: UsageFormatting.usd(monitor.claude.todayCostUSD),
                        sub: "\(UsageFormatting.compactTokens(monitor.claude.todayTokens.billableActive)) in+out"
                    )
                    metricCell(
                        title: "7 dias",
                        value: UsageFormatting.usd(monitor.claude.weekCostUSD),
                        sub: "\(UsageFormatting.compactTokens(monitor.claude.weekTokens.billableActive)) in+out"
                    )
                    metricCell(
                        title: "Msgs 5h",
                        value: "\(monitor.claude.activeBlockMessages)",
                        sub: "\(monitor.claude.todayMessages) hoje"
                    )
                }

                // Mini gráfico 7 dias
                if !monitor.claude.daily7d.isEmpty {
                    DailyBarsChart(buckets: monitor.claude.daily7d, tint: .accentColor)
                        .padding(.top, 2)
                }

                // Top modelos
                if !monitor.claude.models7d.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(monitor.claude.models7d.prefix(3)) { item in
                            HStack {
                                Text(item.displayName)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer()
                                Text(UsageFormatting.compactTokens(item.tokens.billableActive))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Text(UsageFormatting.usd(item.estimatedCostUSD))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 44, alignment: .trailing)
                            }
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.45)))
    }

    private var claudeSubtitle: String {
        if let oauth = monitor.claudeOAuth {
            return "Quota oficial · OAuth (\(oauth.fetchedAt.formatted(date: .omitted, time: .shortened)))"
        }
        if monitor.claudeOAuthError != nil {
            return "Estimativa local (OAuth indisponível)"
        }
        return "Estimativa local · ~/.claude/projects"
    }

    private func claudeOAuthRow(title: String, window: ClaudeOAuthWindow) -> some View {
        let color = severityColor(for: window.usedFraction)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                Spacer()
                Text("\(window.usedPercentInt)% usado")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                    .monospacedDigit()
                Text("·")
                    .foregroundStyle(.tertiary)
                Text("\(window.remainingPercentInt)% livre")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            UsageProgressBar(fraction: window.usedFraction, color: color)

            if let reset = window.resetsAt {
                Text("Reset em \(UsageFormatting.countdown(until: reset))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Antigravity Card

    private var antigravityCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Antigravity / Gemini")
                        .font(.subheadline.weight(.semibold))
                    Text(antigravitySubtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if let err = monitor.antigravity.quotaError, monitor.antigravity.buckets.isEmpty {
                Label(err, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                if let b5h = monitor.antigravity.geminiFiveHourBucket {
                    quotaRow(title: "Gemini · 5 horas", bucket: b5h)
                }
                if let bw = monitor.antigravity.geminiWeeklyBucket {
                    quotaRow(title: "Gemini · Semanal", bucket: bw)
                }

                // Modelos 3p (Claude/GPT dentro do Antigravity)
                let usedThirdParty = monitor.antigravity.thirdPartyBuckets.filter { $0.remainingFraction < 0.999 }
                if !usedThirdParty.isEmpty {
                    ForEach(usedThirdParty) { bucket in
                        quotaRow(title: "3P · \(bucket.window == "5h" ? "5 horas" : "Semanal")", bucket: bucket)
                    }
                } else if !monitor.antigravity.thirdPartyBuckets.isEmpty {
                    HStack {
                        Text("Claude / GPT (via Antigravity)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("100% livre")
                            .font(.caption2)
                            .foregroundStyle(.green)
                    }
                }
            }

            Divider()

            HStack(spacing: 12) {
                metricCell(
                    title: "Tokens 5h",
                    value: UsageFormatting.compactTokens(monitor.antigravity.fiveHourTokens.billableActive),
                    sub: "local"
                )
                metricCell(
                    title: "Hoje",
                    value: UsageFormatting.compactTokens(monitor.antigravity.todayTokens.billableActive),
                    sub: "local"
                )
                metricCell(
                    title: "7 dias",
                    value: UsageFormatting.compactTokens(monitor.antigravity.weekTokens.billableActive),
                    sub: "\(monitor.antigravity.transcriptFilesScanned) logs"
                )
            }

            if !monitor.antigravity.models7d.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(monitor.antigravity.models7d.prefix(3)) { item in
                        HStack {
                            Text(item.displayName)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            Text(UsageFormatting.compactTokens(item.tokens.billableActive))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.45)))
    }

    private var antigravitySubtitle: String {
        if let fetched = monitor.antigravity.quotaFetchedAt {
            return "Quota oficial · agy /usage (\(fetched.formatted(date: .omitted, time: .shortened)))"
        }
        return "Quota oficial · agy /usage"
    }

    private func quotaRow(title: String, bucket: AntigravityQuotaBucket) -> some View {
        let color = severityColor(for: bucket.usedFraction)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                Spacer()
                Text("\(bucket.usedPercent)% usado")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                    .monospacedDigit()
                Text("·")
                    .foregroundStyle(.tertiary)
                Text("\(bucket.remainingPercent)% livre")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            UsageProgressBar(fraction: bucket.usedFraction, color: color)

            if let reset = bucket.resetTime {
                Text("Reset em \(UsageFormatting.countdown(until: reset))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 8) {
            Picker("Barra", selection: Binding(
                get: { monitor.menuBarDisplayMode },
                set: { monitor.menuBarDisplayMode = $0 }
            )) {
                ForEach(MenuBarDisplayMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .labelsHidden()
            .controlSize(.mini)
            .frame(width: 96)

            Picker("Intervalo", selection: $monitor.refreshIntervalSeconds) {
                Text("30s").tag(30)
                Text("1m").tag(60)
                Text("5m").tag(300)
            }
            .labelsHidden()
            .controlSize(.mini)
            .frame(width: 60)
            .onChange(of: monitor.refreshIntervalSeconds) { _, _ in
                monitor.restartTimer()
            }

            Spacer()

            Button("Sair") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .foregroundStyle(.secondary)
            .keyboardShortcut("q")
        }
    }

    // MARK: - Optional Provider Cards

    private func providerLabel(for id: ProviderID) -> String {
        switch id {
        case .codex:
            return monitor.codex.isDetected ? "\(id.displayName) (detectado)" : id.displayName
        case .ollama:
            return monitor.ollama.isBinaryInstalled ? "\(id.displayName) (detectado)" : id.displayName
        case .copilot:
            return monitor.copilot.isCLIAvailable ? "\(id.displayName) (gh disponível)" : id.displayName
        default:
            return id.displayName
        }
    }

    private var codexCard: some View {
        let snap = monitor.codex
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Codex CLI")
                        .font(.subheadline.weight(.semibold))
                    Text(snap.isDetected ? "Logs locais · ~/.codex/sessions" : "Não detectado nesta máquina")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let ctx = snap.lastModelContextWindow {
                    Text("ctx \(UsageFormatting.compactTokens(ctx))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
            }

            if let primary = snap.primaryLimit {
                quotaBarRow(title: "Codex · \(primary.label)", fraction: primary.usedFraction, percent: primary.usedPercentInt, resetAt: primary.resetAt)
            }
            if let secondary = snap.secondaryLimit {
                quotaBarRow(title: "Codex · \(secondary.label)", fraction: secondary.usedFraction, percent: secondary.usedPercentInt, resetAt: secondary.resetAt)
            }

            if snap.filesScanned > 0 {
                HStack(spacing: 12) {
                    metricCell(title: "5 horas", value: UsageFormatting.compactTokens(snap.fiveHourTokens.billableActive), sub: "tokens")
                    metricCell(title: "Hoje", value: UsageFormatting.compactTokens(snap.todayTokens.billableActive), sub: "tokens")
                    metricCell(title: "7 dias", value: UsageFormatting.compactTokens(snap.weekTokens.billableActive), sub: "tokens")
                }
            } else {
                Text(snap.errorMessage ?? "Nenhuma sessão `.jsonl` encontrada nos últimos 8 dias.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.45)))
    }

    private var ollamaCard: some View {
        let snap = monitor.ollama
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Llama (Ollama)")
                        .font(.subheadline.weight(.semibold))
                    Text(snap.isServerOnline ? "Servidor local ativo · sem quota" : (snap.isBinaryInstalled ? "Instalado · servidor desligado" : "Não encontrado"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Circle()
                    .fill(snap.isServerOnline ? Color.green : Color.secondary.opacity(0.45))
                    .frame(width: 7, height: 7)
            }

            if snap.isServerOnline {
                if !snap.runningModels.isEmpty {
                    let loaded = snap.runningModels.map { String(format: "%@ (%.1f GB)", $0.name, $0.sizeGB) }.joined(separator: " · ")
                    Text("Em memória: \(loaded)")
                        .font(.caption2)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                } else {
                    Text("\(snap.installedModels.count) modelo(s) instalado(s) · nenhum carregado agora")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                if snap.promptTokensTotal != nil || snap.completionTokensTotal != nil || snap.requestsRunning != nil {
                    HStack(spacing: 12) {
                        metricCell(title: "Prompt", value: snap.promptTokensTotal.map(UsageFormatting.compactTokens) ?? "—", sub: "acumulado")
                        metricCell(title: "Saída", value: snap.completionTokensTotal.map(UsageFormatting.compactTokens) ?? "—", sub: "acumulado")
                        metricCell(title: "Ativas", value: snap.requestsRunning.map(String.init) ?? "—", sub: "req.")
                    }
                }
            } else if let err = snap.errorMessage {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.45)))
    }

    private var copilotCard: some View {
        let snap = monitor.copilot
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("GitHub Copilot")
                        .font(.subheadline.weight(.semibold))
                    Text(snap.plan.map { "Plano \($0) · gh api" } ?? "Quota mensal · gh api")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if !snap.quotas.isEmpty {
                ForEach(snap.quotas) { q in
                    if q.unlimited {
                        HStack {
                            Text(q.displayName)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("Ilimitado")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    } else {
                        quotaBarRow(title: q.displayName, fraction: q.usedFraction, percent: q.usedPercentInt, resetAt: q.resetAt)
                    }
                }
            } else {
                Text(snap.errorMessage ?? "Aguardando consulta via `gh api copilot_internal/user`.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.45)))
    }

    private func quotaBarRow(title: String, fraction: Double, percent: Int, resetAt: Date?) -> some View {
        let color = severityColor(for: fraction)
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(percent)%")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                    .monospacedDigit()
                if let resetAt {
                    Text("· \(UsageFormatting.countdown(until: resetAt))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
            }
            UsageProgressBar(fraction: fraction, color: color)
        }
    }

    // MARK: - Helpers

    private func metricCell(title: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
            Text(sub)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func severityColor(for fraction: Double) -> Color {
        if fraction >= 0.90 {
            return .red
        } else if fraction >= 0.70 {
            return .orange
        } else {
            return .green
        }
    }
}

private struct UsageProgressBar: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(.secondary.opacity(0.2))
                RoundedRectangle(cornerRadius: 3)
                    .fill(color)
                    .frame(width: max(0, min(geo.size.width, geo.size.width * fraction)))
            }
        }
        .frame(height: 6)
    }
}

private struct DailyBarsChart: View {
    let buckets: [DailyUsageBucket]
    let tint: Color

    var body: some View {
        let maxVal = max(buckets.map(\.activeTokens).max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(buckets) { bucket in
                VStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(bucket.activeTokens > 0 ? tint.opacity(0.75) : Color.secondary.opacity(0.18))
                        .frame(height: max(3, 24 * CGFloat(bucket.activeTokens) / CGFloat(maxVal)))
                    Text(bucket.label)
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .help("\(UsageFormatting.compactTokens(bucket.activeTokens)) tokens · \(UsageFormatting.usd(bucket.estimatedCostUSD))")
            }
        }
        .frame(height: 38)
    }
}
