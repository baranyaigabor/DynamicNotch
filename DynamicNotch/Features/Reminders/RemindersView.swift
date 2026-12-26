import SwiftUI

struct RemindersView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Survives closing and reopening the notch.
    @AppStorage("reminderDraft") private var draft = ""
    @FocusState private var isInputFocused: Bool

    private var reminders: ReminderService { services.reminders }
    private var parsed: ReminderParser.Result { ReminderParser.parse(draft) }
    private var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        if !reminders.isAuthorized {
            unauthorizedView
        } else {
            VStack(alignment: .leading, spacing: 6) {
                quickAddBar
                if let problem = reminders.problem, !problem.isEmpty {
                    problemBanner(problem)
                }
                listContent
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: reminders.problem)
        }
    }

    private var unauthorizedView: some View {
        VStack(spacing: 10) {
            VStack(spacing: 6) {
                Image(systemName: "checklist.unchecked")
                    .font(.system(size: 22))
                    .foregroundStyle(.tertiary)
                Text("See and add your reminders here")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Button("Allow Reminders Access") {
                Haptics.tap(services.settings)
                Task { await reminders.requestAccess() }
            }
            .buttonStyle(CapsuleButtonStyle(tint: .blue))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var quickAddBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "plus.circle.fill")
                .font(.system(size: 14))
                .foregroundStyle(trimmedDraft.isEmpty ? Color.secondary : .blue)
                .accessibilityHidden(true)

            TextField("Dentist tomorrow at 9", text: $draft)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($isInputFocused)
                .onSubmit(submit)
                .onKeyPress(.escape) {
                    if !draft.isEmpty {
                        draft = ""
                    } else {
                        isInputFocused = false
                    }
                    return .handled
                }
                .accessibilityLabel("New reminder")

            if let due = parsed.due {
                HStack(spacing: 3) {
                    Image(systemName: "calendar")
                        .font(.system(size: 9.5, weight: .semibold))
                    // What is left as the title, so a number taken for a time does not go unnoticed.
                    Text(parsed.title).lineLimit(1).truncationMode(.tail).frame(maxWidth: 170).fixedSize(horizontal: true, vertical: false)
                    Text("·")
                    Text(Self.formatParsed(due, hasTime: parsed.hasTime))
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .lineLimit(1)
                }
                .foregroundStyle(.blue)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(.blue.opacity(0.18), in: .capsule)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
                .accessibilityLabel("\(parsed.title), scheduled for \(Self.formatParsed(due, hasTime: parsed.hasTime))")
            }

            if !trimmedDraft.isEmpty {
                Button(action: submit) {
                    Image(systemName: "return")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(.blue, in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add reminder")
                .help("Add reminder (Return)")
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .frame(height: 30)
        .background(.white.opacity(isInputFocused ? 0.11 : 0.07), in: .rect(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.white.opacity(isInputFocused ? 0.24 : 0.08), lineWidth: 1)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: parsed.due != nil)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isInputFocused)
    }

    private func problemBanner(_ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.orange)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.orange.opacity(0.14), in: .rect(cornerRadius: 7, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var listContent: some View {
        if reminders.reminders.isEmpty {
            VStack(spacing: 5) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 20))
                    .foregroundStyle(.tertiary)
                Text("Nothing due today")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(reminders.reminders) { item in
                        if item.id != reminders.reminders.first?.id {
                            Divider().overlay(.white.opacity(0.07))
                        }
                        ReminderRow(item: item) {
                            Haptics.tap(services.settings)
                            reminders.setCompleted(!item.isCompleted, item.id)
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }

    private func submit() {
        let text = trimmedDraft
        guard !text.isEmpty else { return }
        if reminders.add(text) {
            Haptics.tap(services.settings)
            draft = ""
            isInputFocused = true
        }
    }

    private static func formatParsed(_ date: Date, hasTime: Bool) -> String {
        let calendar = Calendar.current
        let dayPart: String
        if calendar.isDateInToday(date) {
            dayPart = "Today"
        } else if calendar.isDateInTomorrow(date) {
            dayPart = "Tomorrow"
        } else {
            dayPart = date.formatted(.dateTime.month(.abbreviated).day())
        }
        guard hasTime else { return dayPart }
        return "\(dayPart) \(date.formatted(.dateTime.hour().minute()))"
    }
}

private struct ReminderRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: ReminderItem
    let onToggle: () -> Void
    @State private var isHovered = false
    @State private var bounce = false

    private var listColor: Color {
        item.color.map { Color(cgColor: $0) } ?? .blue
    }

    private var isOverdue: Bool {
        guard !item.isCompleted, let due = item.due else { return false }
        if item.hasTime { return due < .now }
        return due < Calendar.current.startOfDay(for: .now)
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                if !reduceMotion {
                    bounce = true
                    Task {
                        try? await Task.sleep(for: .milliseconds(220))
                        bounce = false
                    }
                }
                onToggle()
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(item.isCompleted ? listColor : listColor.opacity(0.85), lineWidth: 1.6)
                        .frame(width: 16, height: 16)
                    if item.isCompleted {
                        Circle()
                            .fill(listColor)
                            .frame(width: 16, height: 16)
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                        Image(systemName: "checkmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.white)
                            .transition(.scale(scale: 0.5).combined(with: .opacity))
                    }
                }
                .scaleEffect(bounce ? 1.18 : 1)
                .frame(width: 24, height: 24)
                .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.6), value: item.isCompleted)
            .animation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 0.55), value: bounce)
            .accessibilityLabel(item.isCompleted ? "Mark \(item.title) incomplete" : "Complete \(item.title)")

            Text(item.title)
                .font(.system(size: 12.5, weight: .medium))
                .strikethrough(item.isCompleted, color: .secondary)
                .foregroundStyle(item.isCompleted ? .secondary : .primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)

            Spacer(minLength: 6)

            if item.isCompleted, isHovered {
                Button(action: onToggle) {
                    Text("Undo")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(.white.opacity(0.1), in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
            } else {
                Text(item.list)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 86, alignment: .trailing)

                if let dueText {
                    Text(dueText)
                        .font(.system(size: 11, weight: isOverdue ? .semibold : .regular).monospacedDigit())
                        .foregroundStyle(isOverdue ? .red : .secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .layoutPriority(2)
                }
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 30)
        .background(.white.opacity(isHovered ? 0.06 : 0), in: .rect(cornerRadius: 8, style: .continuous))
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: item.isCompleted)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(item.isCompleted ? .isSelected : [])
        .accessibilityHint(item.isCompleted ? "Double-click to undo" : "Double-click to complete")
    }

    private var dueText: String? {
        guard let due = item.due else { return nil }
        let calendar = Calendar.current
        if calendar.isDateInToday(due) {
            return item.hasTime ? due.formatted(.dateTime.hour().minute()) : "Today"
        }
        if calendar.isDateInYesterday(due) {
            return item.hasTime ? "Yesterday \(due.formatted(.dateTime.hour().minute()))" : "Yesterday"
        }
        let date = due.formatted(.dateTime.month(.abbreviated).day())
        return item.hasTime ? "\(date) \(due.formatted(.dateTime.hour().minute()))" : date
    }
}
