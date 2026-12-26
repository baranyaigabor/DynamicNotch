import AppKit
import SwiftUI

/// In-place full answer viewer for an agent task.
struct AgentTaskDetailView: View {
    @Environment(AppServices.self) private var services
    let task: AgentTask
    let onBack: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerBar
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    Text(task.prompt)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)

                    Divider().overlay(.white.opacity(0.08))

                    if let result = task.result, !result.isEmpty {
                        Text(result)
                            .font(.system(size: 12))
                            .foregroundStyle(task.status == .failed || task.lastRunFailed == true ? .red.opacity(0.95) : .primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        placeholderBody
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.visible)
        }
        .onAppear {
            if task.isUnread { services.agents.markRead(task.id) }
        }
        .onKeyPress(.escape) {
            onBack()
            return .handled
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Button {
                Haptics.tap(services.settings)
                onBack()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10.5, weight: .bold))
                    Text("Back")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .frame(minHeight: 24)
                .background(.white.opacity(0.12), in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to tasks")

            HStack(spacing: 4) {
                Image(systemName: task.provider.symbol)
                    .font(.system(size: 10, weight: .semibold))
                Text(task.provider.title)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(.secondary)

            statusBadge

            if task.mayEdit, let folder = task.folder {
                Label(folder.lastPathComponent, systemImage: "pencil")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(red: 1.0, green: 0.72, blue: 0.18))
                    .lineLimit(1)
                    .help("May edit files in \(folder.path(percentEncoded: false))")
            }

            Spacer(minLength: 4)

            if task.status == .running {
                Button("Stop") {
                    Haptics.tap(services.settings)
                    services.agents.cancel(task.id)
                }
                .buttonStyle(CapsuleButtonStyle(tint: .orange))
            } else {
                Button("Run") {
                    Haptics.tap(services.settings)
                    services.agents.run(task.id)
                }
                .buttonStyle(CapsuleButtonStyle(tint: .white.opacity(0.16)))
            }

            if let result = task.result, !result.isEmpty {
                Button {
                    Haptics.tap(services.settings)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(result, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10, weight: .semibold))
                        Text(copied ? "Copied" : "Copy")
                    }
                }
                .buttonStyle(CapsuleButtonStyle(tint: copied ? .green : .white.opacity(0.16)))
                .accessibilityLabel(copied ? "Copied to clipboard" : "Copy answer")
            }
        }
    }

    private var statusBadge: some View {
        let tint: Color = switch task.status {
        case .running: .purple
        case .waiting: .blue
        case .done: .green
        case .failed: .red
        case .stopped: .secondary
        }
        return Text(task.status.label)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.16), in: .capsule)
    }

    @ViewBuilder private var placeholderBody: some View {
        switch task.status {
        case .running:
            HStack(spacing: 6) {
                Text("Working…")
                if let started = task.startedAt {
                    Text(started, style: .timer).monospacedDigit()
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        case .waiting:
            Text("Scheduled: \(task.schedule.shortLabel)")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        case .stopped:
            Text("Task was stopped before producing an answer.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        case .done, .failed:
            Text("No output was returned.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }
}
