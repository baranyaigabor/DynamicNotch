import AppKit
import SwiftUI

/// Survives closing and reopening the notch while the user composes a task.
@MainActor @Observable
final class AgentComposerDraft {
    static let shared = AgentComposerDraft()

    var prompt = ""
    var provider: AgentProvider?
    var schedule: AgentTask.Schedule = .now
    var folder: URL?
    var mayEdit = false

    func resetAfterSend() {
        prompt = ""
        schedule = .now
        // Permission to change files is given per task, never carried over.
        mayEdit = false
    }
}

struct AgentsView: View {
    @Binding var ownsSwipes: Bool
    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft = AgentComposerDraft.shared
    #if DEBUG
    /// Snapshots cannot click, so they open the tab with this panel.
    static var showsSchedule = false
    @State private var panel: Panel = showsSchedule ? .schedule : .main
    #else
    @State private var panel: Panel = .main
    #endif
    @FocusState private var isPromptFocused: Bool

    private enum Panel: Equatable {
        case main
        case schedule
        case detail(AgentTask.ID)
    }

    private var agentService: AgentTaskService { services.agents }
    private var trimmedPrompt: String { draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var isSelectedProviderReady: Bool {
        guard let provider = draft.provider else { return false }
        return agentService.availability[provider] == .ready
    }

    /// The task is sent from the tool's own app, so nothing else can be chosen here.
    private var opensApp: Bool { draft.provider?.opensApp == true }
    private var installed: [AgentProvider] {
        AgentProvider.allCases.filter { agentService.availability[$0].map { $0 != .missing } ?? false }
    }

    private var needsFolder: Bool {
        draft.mayEdit
    }

    /// Chosen a while ago and overtaken by the clock since.
    private var isPast: Bool {
        if case .once(let date) = draft.schedule { date <= .now } else { false }
    }

    /// The home folder holds keys, mail and passwords. No small task needs all of it.
    private var isFolderTooBroad: Bool {
        guard let folder = draft.folder?.standardizedFileURL.resolvingSymlinksInPath().path else { return false }
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        return home == folder || home.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
    }

    private var canSend: Bool {
        guard !trimmedPrompt.isEmpty, isSelectedProviderReady else { return false }
        if opensApp { return true }
        if needsFolder, draft.folder == nil { return false }
        return !isPast && !isFolderTooBroad
    }

    var body: some View {
        ZStack {
            switch panel {
            case .main:
                mainContent
                    .transition(IslandTransition())
            case .schedule:
                AgentScheduleView(schedule: $draft.schedule) {
                    withAnimation(transitionAnimation) { panel = .main }
                }
                .transition(IslandTransition())
            case .detail(let id):
                if let task = agentService.tasks.first(where: { $0.id == id }) {
                    AgentTaskDetailView(task: task) {
                        withAnimation(transitionAnimation) { panel = .main }
                    }
                    .transition(IslandTransition())
                } else {
                    mainContent
                        .onAppear { panel = .main }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(transitionAnimation, value: panel)
        .onChange(of: panel, initial: true) { ownsSwipes = panel == .schedule }
        .onDisappear { ownsSwipes = false }
        .task {
            // Every time: the user may have signed in or installed a tool since.
            await agentService.refreshAvailability()
        }
    }

    private var transitionAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.15) : NotchStateMachine.animation
    }

    private var mainContent: some View {
        HStack(spacing: 14) {
            composerColumn
                .frame(width: 288)
            Divider().overlay(.white.opacity(0.1))
            taskListColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Composer

    private var composerColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            promptBar.padding(.bottom, 10)
            providerGrid
            Spacer(minLength: 0)
            statusHint.padding(.bottom, 6)
            // Keeps its place when the options do not apply.
            optionsRow.opacity(opensApp ? 0 : 1).disabled(opensApp).accessibilityHidden(opensApp)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var promptBar: some View {
        HStack(spacing: 6) {
            TextField("What should be done?", text: $draft.prompt)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($isPromptFocused)
                .onSubmit { if canSend { send() } }
                .onKeyPress(.escape) {
                    if !draft.prompt.isEmpty {
                        draft.prompt = ""
                    } else {
                        isPromptFocused = false
                    }
                    return .handled
                }
                .accessibilityLabel("Task prompt")

            Button(action: send) {
                Image(systemName: opensApp ? "arrow.up.forward.app" : "arrow.up")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(canSend ? .black : .secondary)
                    .frame(width: 24, height: 24)
                    .background(canSend ? Color.white : .white.opacity(0.12), in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel("Send task")
            .help(sendHelpText)
        }
        .padding(.leading, 9)
        .padding(.trailing, 4)
        .frame(height: 32)
        .background(.white.opacity(isPromptFocused ? 0.11 : 0.07), in: .rect(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.white.opacity(isPromptFocused ? 0.24 : 0.09), lineWidth: 1)
        }
    }

    private var providerGrid: some View {
        let columns = [GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5)]
        return LazyVGrid(columns: columns, spacing: 5) {
            ForEach(installed) { provider in
                providerChip(provider)
            }
        }
    }

    private func providerChip(_ provider: AgentProvider) -> some View {
        let status = agentService.availability[provider] ?? .checking
        let ready = status == .ready
        let selected = draft.provider == provider

        return Button {
            Haptics.tap(services.settings)
            draft.provider = selected ? nil : provider
        } label: {
            HStack(spacing: 6) {
                Image(systemName: provider.symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(selected ? .white : (ready ? Color.secondary : Color.white.opacity(0.45)))
                    .frame(width: 14, alignment: .center)

                if ready {
                    Text(provider.title)
                        .font(.system(size: 11, weight: selected ? .semibold : .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(provider.title)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(status.shortLabel)
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 2)

                // These are sent from their own app.
                if ready, !selected, provider.opensApp {
                    Image(systemName: "arrow.up.forward").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
                }
                if ready, selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 31, maxHeight: 31)
            .background(selected ? .white.opacity(0.18) : .white.opacity(ready ? 0.06 : 0.03),
                        in: .rect(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(.white.opacity(selected ? 0.42 : (ready ? 0.09 : 0.05)), lineWidth: 1)
            }
            .opacity(ready ? 1 : 0.68)
            .contentShape(.rect(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!ready)
        .accessibilityLabel(provider.title)
        .accessibilityValue(selected ? "Selected" : status.accessibilityLabel)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(ready ? provider.title : "\(provider.title): \(status.accessibilityLabel)")
    }

    private var optionsRow: some View {
        HStack(spacing: 5) {
            // Schedule button
            Button {
                Haptics.tap(services.settings)
                isPromptFocused = false
                withAnimation(transitionAnimation) { panel = .schedule }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: isPast ? "clock.badge.exclamationmark" : (draft.schedule == .now ? "clock" : "calendar.badge.clock"))
                        .font(.system(size: 10, weight: .semibold))
                    Text(draft.schedule.shortLabel)
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(isPast ? Color.orange : (draft.schedule == .now ? Color.secondary : Color.white))
                .padding(.horizontal, 7)
                .frame(minHeight: 24, maxHeight: 24)
                .background(isPast ? .orange.opacity(0.22) : (draft.schedule == .now ? .white.opacity(0.07) : .blue.opacity(0.28)), in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Schedule: \(draft.schedule.shortLabel)")
            .help("Choose when to run")

            // Folder picker button
            HStack(spacing: 0) {
                Button {
                    Haptics.tap(services.settings)
                    pickFolder()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: draft.folder == nil ? "folder" : "folder.fill")
                            .font(.system(size: 10, weight: .semibold))
                        Text(draft.folder?.lastPathComponent ?? "Folder")
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .fixedSize(horizontal: draft.folder == nil, vertical: false)
                    }
                    .foregroundStyle(folderForeground)
                    .padding(.leading, 7)
                    .padding(.trailing, draft.folder == nil ? 7 : 4)
                    .frame(minHeight: 24, maxHeight: 24)
                }
                .buttonStyle(.plain)

                if draft.folder != nil {
                    Button {
                        Haptics.tap(services.settings)
                        draft.folder = nil
                        draft.mayEdit = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 24)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear folder")
                }
            }
            .background(folderBackground, in: .capsule)
            .accessibilityLabel(draft.folder.map { "Folder: \($0.lastPathComponent)" } ?? "Choose folder")
            .help(draft.folder?.path(percentEncoded: false) ?? "Choose working folder")

            Button {
                Haptics.tap(services.settings)
                if draft.mayEdit {
                    draft.mayEdit = false
                } else if draft.folder != nil {
                    draft.mayEdit = true
                } else {
                    pickFolder { draft.mayEdit = true }
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: draft.mayEdit ? "pencil.circle.fill" : "pencil")
                        .font(.system(size: 10, weight: .semibold))
                    Text("May edit")
                        .font(.system(size: 10.5, weight: draft.mayEdit ? .bold : .medium))
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(draft.mayEdit ? .black : .secondary)
                .padding(.horizontal, 7)
                .frame(minHeight: 24, maxHeight: 24)
                .background(draft.mayEdit ? Color(red: 1.0, green: 0.72, blue: 0.18) : .white.opacity(0.07), in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("May edit files")
            .accessibilityValue(draft.mayEdit ? "On" : "Off")
            .help(draft.mayEdit ? "Agent may edit files in the chosen folder" : "Allow editing files (requires a folder)")

            Spacer(minLength: 0)
        }
    }

    private var folderForeground: Color {
        if draft.folder != nil { return .white }
        return .secondary
    }

    private var folderBackground: Color {
        if draft.folder != nil { return .white.opacity(0.14) }
        return .white.opacity(0.07)
    }

    /// Fixed height so switching providers or toggling edit mode never causes layout jumps.
    private var statusHint: some View {
        Group {
            if installed.isEmpty, !agentService.availability.isEmpty {
                Text("Install Claude Code, Codex, Antigravity or T3 Code first").foregroundStyle(.secondary)
            } else if opensApp, let provider = draft.provider {
                Label("Opens in \(provider.title). You press send there", systemImage: "arrow.up.forward.app")
                    .foregroundStyle(.secondary)
                    .help("For repeating tasks use the schedules in \(provider.title) itself.")
            } else if isFolderTooBroad {
                Label("Too much access. Choose a folder inside your home", systemImage: "folder.badge.questionmark").foregroundStyle(.orange)
            } else if isPast {
                Label("That time has passed, choose a new one", systemImage: "clock.badge.exclamationmark").foregroundStyle(.orange)
            } else if draft.mayEdit, let folder = draft.folder {
                Label("May edit files in \(folder.lastPathComponent)", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color(red: 1.0, green: 0.72, blue: 0.18))
            } else if draft.provider != nil {
                // One or the other, so a web page cannot talk the agent into sending files away.
                Label(draft.folder.map { "Reads \($0.lastPathComponent), no internet" } ?? "Can search the web, not your files",
                      systemImage: draft.folder == nil ? "globe" : "folder")
                    .foregroundStyle(.secondary)
            } else if draft.provider == nil, !trimmedPrompt.isEmpty {
                Text("Choose an agent above to send")
                    .foregroundStyle(.secondary)
            } else {
                Text(" ")
            }
        }
        .font(.system(size: 10, weight: .medium))
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(height: 12, alignment: .leading)
    }

    private var sendHelpText: String {
        if trimmedPrompt.isEmpty { return "Enter a task first" }
        guard let provider = draft.provider else { return "Choose an agent first" }
        if agentService.availability[provider] != .ready { return "\(provider.title) is unavailable" }
        if needsFolder && draft.folder == nil { return "Choose a folder first" }
        if isFolderTooBroad { return "Choose a smaller folder" }
        if isPast { return "Choose a time that is still to come" }
        return "Send to \(provider.title)"
    }

    private func pickFolder(then: @escaping @MainActor () -> Void = {}) {
        let panel = NSOpenPanel(), screen = PopupScreen.clicked
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        if let existing = draft.folder { panel.directoryURL = existing }
        PopupScreen.open(panel, on: screen) { urls in
            if let url = urls.first { draft.folder = url; then() }
            // The notch closes while the pointer is in the file dialog, so bring the draft back afterwards.
            services.reveal(on: screen)
        }
    }

    private func send() {
        guard canSend, let provider = draft.provider else { return }
        Haptics.tap(services.settings)
        if provider.opensApp {
            if AgentLink.open(provider, prompt: trimmedPrompt) { draft.resetAfterSend() } else { Task { await agentService.refreshAvailability() } }
            return
        }
        let task = AgentTask(
            prompt: trimmedPrompt,
            provider: provider,
            schedule: draft.schedule,
            folder: draft.folder,
            mayEdit: draft.mayEdit
        )
        // A refused task keeps its draft, the hint says why.
        if agentService.add(task) { draft.resetAfterSend() }
    }

    // MARK: Task List

    private var taskListColumn: some View {
        VStack(spacing: 4) {
            if let problem = agentService.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(problem)
            }
            taskList
        }
    }

    @ViewBuilder private var taskList: some View {
        if agentService.tasks.isEmpty {
            VStack(spacing: 6) {
                Image(symbol: AppSymbol.agent)
                    .font(.system(size: 20))
                    .foregroundStyle(.tertiary)
                Text("No tasks yet")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Text("Choose an agent on the left to run a task now or on a schedule.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 220)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(agentService.tasks) { task in
                        if task.id != agentService.tasks.first?.id {
                            Divider().overlay(.white.opacity(0.07))
                        }
                        AgentTaskRow(
                            task: task,
                            onOpen: {
                                Haptics.tap(services.settings)
                                isPromptFocused = false
                                withAnimation(transitionAnimation) { panel = .detail(task.id) }
                            },
                            onRun: {
                                Haptics.tap(services.settings)
                                agentService.run(task.id)
                            },
                            onCancel: {
                                Haptics.tap(services.settings)
                                agentService.cancel(task.id)
                            },
                            onDelete: {
                                Haptics.tap(services.settings)
                                agentService.remove(task.id)
                            }
                        )
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }
}

// MARK: Shared display helpers

extension AgentProvider {
    /// Neutral SF Symbols — provider brand logos are not permitted.
    var symbol: String {
        switch self {
        case .claude: "terminal"
        case .codex: "chevron.left.forwardslash.chevron.right"
        case .antigravity: "circle.hexagongrid"
        case .t3code: "square.grid.2x2"
        }
    }
}

extension AgentAvailability {
    var shortLabel: String {
        switch self {
        case .checking: "…"
        case .ready: "Ready"
        case .missing: "Missing"
        case .needsCLI: "Needs its CLI"
        case .unofficial: "Not the official tool"
        case .signedOut: "Signed out"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .checking: "Checking availability"
        case .ready: "Available"
        case .missing: "Not installed"
        case .needsCLI: "The command line tool is not installed"
        case .unofficial: "Not the official program"
        case .signedOut: "Signed out"
        }
    }
}

extension AgentTask.Schedule {
    var shortLabel: String {
        switch self {
        case .now:
            return "Now"
        case .once(let date):
            let calendar = Calendar.current
            let time = date.formatted(.dateTime.hour().minute())
            if calendar.isDateInToday(date) { return "Today \(time)" }
            if calendar.isDateInTomorrow(date) { return "Tmrw \(time)" }
            return "\(date.formatted(.dateTime.month(.abbreviated).day())) \(time)"
        case .daily(let h, let m):
            return "Daily \(Self.formatTime(hour: h, minute: m))"
        case .days(let days, let h, let m):
            return "\(Self.names(of: days)) \(Self.formatTime(hour: h, minute: m))"
        }
    }

    /// "M–F", "Tue, Wed, Sun" or, where that gets too long, "5 days".
    private static func names(of days: Set<Int>) -> String {
        if days == workweek { return "M–F" }
        let calendar = Calendar.current
        let names = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }.filter(days.contains).map { calendar.shortWeekdaySymbols[$0 - 1] }
        return names.count > 3 ? "\(names.count) days" : names.joined(separator: ", ")
    }

    private static func formatTime(hour: Int, minute: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: .now) ?? .now
        return date.formatted(.dateTime.hour().minute())
    }
}
