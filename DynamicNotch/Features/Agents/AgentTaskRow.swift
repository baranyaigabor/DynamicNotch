import SwiftUI

struct AgentTaskRow: View {
    let task: AgentTask
    let onOpen: () -> Void
    let onRun: () -> Void
    let onCancel: () -> Void
    let onDelete: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            statusIndicator
                .frame(width: 18, alignment: .center)

            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(task.prompt)
                            .font(.system(size: 12, weight: task.isUnread ? .semibold : .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if task.isUnread {
                            Circle()
                                .fill(.blue)
                                .frame(width: 6, height: 6)
                                .fixedSize()
                                .accessibilityLabel("Unread")
                        }
                    }
                    HStack(spacing: 5) {
                        Text(task.provider.title)
                            .foregroundStyle(.secondary)
                        Text("·")
                            .foregroundStyle(.quaternary)
                        statusSubtitle
                    }
                    .font(.system(size: 10.5))
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(task.prompt), \(task.provider.title), \(task.status.label)\(task.isUnread ? ", unread" : "")")
            .accessibilityHint("Opens full answer")

            actionButtons
        }
        .padding(.horizontal, 6)
        .frame(height: 36)
        .background(.white.opacity(isHovered ? 0.08 : 0), in: .rect(cornerRadius: 9, style: .continuous))
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(task.prompt), \(task.provider.title), \(task.status.label)\(task.isUnread ? ", unread" : "")")
    }

    @ViewBuilder private var statusIndicator: some View {
        switch task.status {
        case .running:
            Image(symbol: AppSymbol.agent)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.purple)
        case .waiting:
            Image(systemName: task.lastRunFailed == true ? "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90" : task.repeats ? "repeat" : "clock")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(task.lastRunFailed == true ? .red : .blue)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.red)
        case .stopped:
            Image(systemName: "stop.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var statusSubtitle: some View {
        switch task.status {
        case .running:
            if let started = task.startedAt {
                HStack(spacing: 3) {
                    Text("Running")
                    Text(started, style: .timer)
                        .monospacedDigit()
                }
                .foregroundStyle(.purple)
            } else {
                Text("Running").foregroundStyle(.purple)
            }
        case .waiting:
            if task.isInLine {
                Text("In line").foregroundStyle(.secondary)
            } else if let next = task.nextRun {
                if task.lastRunFailed == true { Text("Last run failed,").foregroundStyle(.red.opacity(0.9)) }
                Text(Self.formatNextRun(next))
                    .foregroundStyle(.blue)
                    .monospacedDigit()
            } else {
                Text(task.schedule.shortLabel)
                    .foregroundStyle(.secondary)
            }
        case .done:
            if let finished = task.finishedAt {
                Text(Self.formatFinished(finished))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            } else {
                Text("Done").foregroundStyle(.tertiary)
            }
        case .failed:
            Text(task.result ?? "Failed")
                .foregroundStyle(.red.opacity(0.9))
                .truncationMode(.tail)
        case .stopped:
            Text("Stopped").foregroundStyle(.tertiary)
        }
    }

    private var actionButtons: some View {
        HStack(spacing: 2) {
            if task.status == .running {
                actionButton("stop.fill", "Stop task", tint: .orange, action: onCancel)
            } else {
                actionButton("play.fill", "Run now", tint: .secondary, action: onRun)
            }
            actionButton("trash", "Delete task", tint: .secondary, action: onDelete)
        }
        .opacity(isHovered || task.status == .running ? 1 : 0.45)
    }

    private func actionButton(_ symbol: String, _ label: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(IslandButtonStyle(cornerRadius: 7))
        .accessibilityLabel(label)
        .help(label)
    }

    private static func formatNextRun(_ date: Date) -> String {
        let calendar = Calendar.current
        let time = date.formatted(.dateTime.hour().minute())
        if calendar.isDateInToday(date) { return "Today \(time)" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow \(time)" }
        return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(time)"
    }

    private static func formatFinished(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return date.formatted(.dateTime.hour().minute()) }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

extension AgentTask {
    /// Due, but its tool is still busy with another task.
    var isInLine: Bool { status == .waiting && nextRun.map { $0 <= .now } == true }
}

extension AgentTask.Status {
    var label: String {
        switch self {
        case .waiting: "Scheduled"
        case .running: "Running"
        case .done: "Done"
        case .failed: "Failed"
        case .stopped: "Stopped"
        }
    }
}
