import SwiftUI

@main
struct AIUsageBarApp: App {
    @StateObject private var monitor = UsageMonitor()

    init() {
        if CommandLine.arguments.contains("--selftest") {
            let ok = SelfTest.run()
            exit(ok ? 0 : 1)
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(monitor: monitor)
                .onAppear {
                    if monitor.lastUpdated == nil {
                        monitor.start()
                    }
                }
        } label: {
            MenuBarLabelView(monitor: monitor)
                .onAppear {
                    if monitor.lastUpdated == nil {
                        monitor.start()
                    }
                }
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarLabelView: View {
    @ObservedObject var monitor: UsageMonitor

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: iconName)
            if !monitor.menuBarLabel.isEmpty {
                Text(monitor.menuBarLabel)
                    .monospacedDigit()
            }
        }
    }

    private var iconName: String {
        let severity = monitor.highestSeverityFraction
        if severity >= 0.90 {
            return "gauge.with.dots.needle.100percent"
        } else if severity >= 0.70 {
            return "gauge.with.dots.needle.67percent"
        } else {
            return "gauge.with.dots.needle.33percent"
        }
    }
}
