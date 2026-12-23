import AppKit
import SimlockBarCore
import SwiftUI

/// Every change on this screen is saved immediately. Only the target editor has its own save button.
struct SettingsView: View {
    @ObservedObject var viewModel: MonitorViewModel
    @ObservedObject var updater: AppUpdater

    var body: some View {
        Form {
            if let warning = viewModel.configWarning {
                Section {
                    Label {
                        Text(warning)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
            }
            TargetsSection(viewModel: viewModel)
            GeneralSection(viewModel: viewModel)
            SessionTitleSection(viewModel: viewModel)
            if updater.isAvailable {
                UpdateSection(updater: updater)
            }
        }
        .formStyle(.grouped)
        .frame(width: 500)
        .frame(minHeight: 360, idealHeight: 760, maxHeight: .infinity)
    }
}

// MARK: - Targets

private enum TestPhase: Equatable {
    case running
    case finished(ConnectionTestResult)
}

private enum EditorRoute: Identifiable {
    case create
    case edit(TargetConfig)

    var id: String {
        switch self {
        case .create: return "create"
        case .edit(let target): return target.id
        }
    }

    var existing: TargetConfig? {
        if case .edit(let target) = self { return target }
        return nil
    }
}

private struct TargetsSection: View {
    @ObservedObject var viewModel: MonitorViewModel
    @State private var editor: EditorRoute?
    @State private var tests: [String: TestPhase] = [:]
    @State private var pendingDeletion: TargetConfig?

    private var targets: [TargetConfig] { viewModel.config.targets }

    var body: some View {
        Section {
            if targets.isEmpty {
                Text(L10n.string("settings.targets.empty"))
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(targets.enumerated()), id: \.element.id) { index, target in
                TargetRow(
                    target: target,
                    phase: tests[target.id] ?? viewModel.liveConnection(for: target).map(TestPhase.finished),
                    canMoveUp: index > 0,
                    canMoveDown: index < targets.count - 1,
                    onToggle: { enabled in
                        tests[target.id] = nil
                        viewModel.setTargetEnabled(id: target.id, enabled: enabled)
                    },
                    onTest: { runTest(for: target) },
                    onEdit: { editor = .edit(target) },
                    onMove: { viewModel.moveTarget(id: target.id, direction: $0) },
                    onDelete: { pendingDeletion = target }
                )
            }
        } header: {
            HStack {
                Text(L10n.string("settings.targets.header"))
                Spacer()
                Button {
                    editor = .create
                } label: {
                    Label(L10n.string("settings.targets.add"), systemImage: "plus")
                }
                .controlSize(.small)
            }
        } footer: {
            Text(L10n.string("settings.targets.footer"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
        }
        .sheet(item: $editor) { route in
            TargetEditorSheet(
                existing: route.existing,
                viewModel: viewModel,
                onSave: { target in
                    tests[target.id] = nil
                    viewModel.upsertTarget(target)
                    editor = nil
                },
                onCancel: { editor = nil }
            )
        }
        .confirmationDialog(
            L10n.format("settings.targets.delete_confirm.title", pendingDeletion?.name ?? ""),
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            presenting: pendingDeletion
        ) { target in
            Button(L10n.string("settings.targets.delete_confirm.confirm"), role: .destructive) {
                tests[target.id] = nil
                viewModel.deleteTarget(id: target.id)
            }
            Button(L10n.string("common.cancel"), role: .cancel) {}
        } message: { _ in
            Text(L10n.string("settings.targets.delete_confirm.message"))
        }
    }

    private func runTest(for target: TargetConfig) {
        tests[target.id] = .running
        Task {
            let result = await viewModel.testConnection(for: target)
            guard tests[target.id] == .running else { return }
            tests[target.id] = .finished(result)
        }
    }
}

private struct TargetRow: View {
    let target: TargetConfig
    let phase: TestPhase?
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onToggle: (Bool) -> Void
    let onTest: () -> Void
    let onEdit: () -> Void
    let onMove: (Int) -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: target.kind.symbolName)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(target.name)
                    if let shortName = target.shortName, !shortName.isEmpty {
                        Text(shortName)
                            .foregroundStyle(.secondary)
                            .help(L10n.string("settings.target.short_name.help"))
                    }
                }
                Text(target.connectionDescription)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let phase {
                    TestPhaseLabel(phase: phase)
                }
            }

            Spacer(minLength: 8)

            Menu {
                Button(L10n.string("settings.target.menu.edit"), action: onEdit)
                Button(L10n.string("settings.target.menu.test"), action: onTest)
                Divider()
                Button(L10n.string("settings.target.menu.move_up")) { onMove(-1) }
                    .disabled(!canMoveUp)
                Button(L10n.string("settings.target.menu.move_down")) { onMove(1) }
                    .disabled(!canMoveDown)
                Divider()
                Button(L10n.string("settings.target.menu.delete"), role: .destructive, action: onDelete)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L10n.string("settings.target.menu.help"))
            .accessibilityLabel(L10n.format("settings.target.menu.accessibility", target.name))

            Toggle(
                L10n.format("settings.target.monitor_toggle", target.name),
                isOn: Binding(get: { target.isEnabled }, set: onToggle)
            )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
        .padding(.vertical, 2)
    }
}

/// Only the icon carries the color, so the text stays readable in light mode.
private struct TestPhaseLabel: View {
    let phase: TestPhase

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            switch phase {
            case .running:
                Image(systemName: "ellipsis").foregroundStyle(.secondary)
                Text(L10n.string("settings.target.testing"))
            case .finished(.success(let message)):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(message).monospacedDigit()
            case .finished(.failure(let message)):
                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                Text(message).lineLimit(3).help(message)
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Target editor

struct TargetEditorSheet: View {
    let existing: TargetConfig?
    let viewModel: MonitorViewModel
    let onSave: (TargetConfig) -> Void
    let onCancel: () -> Void

    @State private var targetID: String
    @State private var name: String
    @State private var shortName: String
    @State private var kind: TargetKind

    @State private var socketPath: String
    @State private var url: String
    @State private var useTokenFile: Bool
    @State private var token: String
    @State private var tokenFile: String
    @State private var sshHost: String
    @State private var sshUseGateway: Bool
    @State private var sshResolveT3Titles: Bool

    @State private var test: TestPhase?

    init(
        existing: TargetConfig?,
        viewModel: MonitorViewModel,
        onSave: @escaping (TargetConfig) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.existing = existing
        self.viewModel = viewModel
        self.onSave = onSave
        self.onCancel = onCancel

        _targetID = State(initialValue: existing?.id ?? UUID().uuidString.lowercased())
        _name = State(initialValue: existing?.name ?? "")
        _shortName = State(initialValue: existing?.shortName ?? "")
        _kind = State(initialValue: existing?.kind ?? .http)
        _socketPath = State(initialValue: existing?.socketPath ?? "~/.simlock/daemon.sock")
        _url = State(initialValue: existing?.url ?? "http://")
        _useTokenFile = State(initialValue: (existing?.tokenFile?.isEmpty == false) && (existing?.token?.isEmpty != false))
        _token = State(initialValue: existing?.token ?? "")
        _tokenFile = State(initialValue: existing?.tokenFile ?? "")
        _sshHost = State(initialValue: existing?.sshHost ?? "")
        _sshUseGateway = State(initialValue: existing?.sshUseGateway ?? false)
        _sshResolveT3Titles = State(initialValue: existing?.sshResolveT3Titles ?? false)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(L10n.string(existing == nil ? "settings.targets.add" : "settings.editor.edit_title")) {
                    TextField(L10n.string("settings.editor.name"), text: $name, prompt: Text("MacBook Pro"))
                    TextField(
                        L10n.string("settings.editor.short_name"),
                        text: $shortName,
                        prompt: Text(L10n.string("settings.editor.short_name.prompt"))
                    )
                    Picker(L10n.string("settings.editor.kind"), selection: $kind) {
                        ForEach(TargetKind.allCasesOrdered, id: \.self) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                }

                Section {
                    connectionFields
                }
            }
            .formStyle(.grouped)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                if let test {
                    TestPhaseLabel(phase: test)
                }
                HStack {
                    Button(L10n.string("settings.target.menu.test"), action: runTest)
                        .disabled(test == .running || !canSave)
                    Spacer()
                    Button(L10n.string("common.cancel"), action: onCancel)
                        .keyboardShortcut(.cancelAction)
                    Button(L10n.string(existing == nil ? "settings.editor.add_button" : "settings.editor.save_button")) {
                        onSave(draft)
                    }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canSave)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 460, height: 400)
        .onChange(of: draft) { _ in test = nil }
    }

    @ViewBuilder
    private var connectionFields: some View {
        switch kind {
        case .localAuto, .localGateway, .localWorker:
            Text(kind.helpDescription)
                .foregroundStyle(.secondary)

        case .socket:
            fileField(L10n.string("settings.editor.socket_path"), text: $socketPath, prompt: "~/.simlock/daemon.sock")

        case .http:
            TextField(L10n.string("settings.editor.url"), text: $url, prompt: Text("http://100.x.x.x:4700"))
            Picker(L10n.string("settings.editor.auth"), selection: $useTokenFile) {
                Text(L10n.string("settings.editor.auth.token")).tag(false)
                Text(L10n.string("settings.editor.auth.token_file")).tag(true)
            }
            .pickerStyle(.segmented)
            if useTokenFile {
                fileField(
                    L10n.string("settings.editor.auth.token_file"),
                    text: $tokenFile,
                    prompt: "~/.config/simlock-menubar/mbp.token"
                )
            } else {
                SecureField(L10n.string("settings.editor.token"), text: $token, prompt: Text("slk_…"))
                    .help(L10n.string("settings.editor.token.help"))
            }

        case .ssh:
            TextField(L10n.string("settings.editor.ssh_host"), text: $sshHost, prompt: Text("user@100.x.x.x"))
            Toggle(L10n.string("settings.editor.ssh_use_gateway"), isOn: $sshUseGateway)
                .help(L10n.string("settings.editor.ssh_use_gateway.help"))
            Toggle(L10n.string("settings.editor.ssh_resolve_t3"), isOn: $sshResolveT3Titles)
                .help(L10n.string("settings.editor.ssh_resolve_t3.help"))
        }
    }

    private func fileField(_ title: String, text: Binding<String>, prompt: String) -> some View {
        HStack {
            TextField(title, text: text, prompt: Text(prompt))
            Button(L10n.string("settings.editor.choose_file")) {
                if let path = pickFile(title: L10n.format("settings.editor.choose_file_title", title)) {
                    text.wrappedValue = path
                }
            }
        }
    }

    private var canSave: Bool {
        guard !name.trimmed.isEmpty else { return false }
        switch kind {
        case .localAuto, .localGateway, .localWorker:
            return true
        case .socket:
            return !socketPath.trimmed.isEmpty
        case .http:
            return url.trimmed.isHTTPURL
        case .ssh:
            return !sshHost.trimmed.isEmpty
        }
    }

    private var draft: TargetConfig {
        TargetConfig(
            id: targetID,
            name: name.trimmed,
            shortName: shortName.trimmed.isEmpty ? nil : shortName.trimmed,
            kind: kind,
            enabled: existing?.isEnabled ?? true,
            socketPath: kind == .socket ? socketPath.trimmed : nil,
            url: kind == .http ? url.trimmed : nil,
            token: (kind == .http && !useTokenFile) ? token.trimmed : nil,
            tokenFile: (kind == .http && useTokenFile) ? tokenFile.trimmed : nil,
            sshHost: kind == .ssh ? sshHost.trimmed : nil,
            sshUseGateway: kind == .ssh ? sshUseGateway : nil,
            sshResolveT3Titles: kind == .ssh ? sshResolveT3Titles : nil
        )
    }

    private func runTest() {
        let tested = draft
        test = .running
        Task {
            let result = await viewModel.testConnection(for: tested)
            // An edit during the test makes its result describe settings that are no longer shown.
            guard tested == draft else { return }
            test = .finished(result)
        }
    }

    private func pickFile(title: String) -> String? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}

// MARK: - General

private struct GeneralSection: View {
    @ObservedObject var viewModel: MonitorViewModel

    private var intervals: [Double] {
        Set([2, 3, 5, 10, 30, viewModel.config.pollIntervalSeconds]).sorted()
    }

    var body: some View {
        Section(L10n.string("settings.general.header")) {
            Toggle(L10n.string("settings.general.launch_at_login"), isOn: Binding(
                get: { viewModel.launchAtLogin },
                set: { viewModel.setLaunchAtLogin($0) }
            ))
            if let error = viewModel.loginItemError {
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(.red)
            }

            Picker(L10n.string("settings.general.poll_interval"), selection: Binding(
                get: { viewModel.config.pollIntervalSeconds },
                set: { interval in viewModel.updateConfig { $0.pollIntervalSeconds = interval } }
            )) {
                ForEach(intervals, id: \.self) { interval in
                    Text(L10n.format("settings.general.poll_interval.seconds", interval.formatted())).tag(interval)
                }
            }

            CommittedTextField(
                title: L10n.string("settings.general.console_url"),
                prompt: "http://127.0.0.1:4700/",
                value: viewModel.config.consoleURL,
                validationError: { $0.isHTTPURL ? nil : L10n.string("settings.general.console_url.invalid") },
                onCommit: { url in viewModel.updateConfig { $0.consoleURL = url } }
            )
        }
    }
}

private struct SessionTitleSection: View {
    @ObservedObject var viewModel: MonitorViewModel
    @State private var isExpanded = false

    private var detectedSourcesSummary: String {
        let fm = FileManager.default
        var found: [String] = []
        if let t3 = viewModel.config.t3DatabasePath, !t3.isEmpty,
           fm.fileExists(atPath: PathExpander.expand(t3))
        {
            found.append("T3 Code")
        }
        if let claude = viewModel.config.claudeProjectsPath, !claude.isEmpty,
           fm.fileExists(atPath: PathExpander.expand(claude))
        {
            found.append("Claude")
        }
        if found.isEmpty {
            return L10n.string("settings.advanced.session_titles.default_summary")
        }
        return L10n.format("settings.advanced.session_titles.detected", found.joined(separator: " · "))
    }

    var body: some View {
        Section(L10n.string("settings.advanced.header")) {
            DisclosureGroup(isExpanded: $isExpanded) {
                CommittedTextField(
                    title: L10n.string("settings.advanced.t3_database"),
                    prompt: L10n.string("settings.advanced.leave_empty_prompt"),
                    value: viewModel.config.t3DatabasePath ?? "",
                    onCommit: { path in viewModel.updateConfig { $0.t3DatabasePath = path.isEmpty ? nil : path } }
                )
                CommittedTextField(
                    title: L10n.string("settings.advanced.claude_projects"),
                    prompt: L10n.string("settings.advanced.leave_empty_prompt"),
                    value: viewModel.config.claudeProjectsPath ?? "",
                    onCommit: { path in viewModel.updateConfig { $0.claudeProjectsPath = path.isEmpty ? nil : path } }
                )
                HStack {
                    Spacer()
                    Button(L10n.string("settings.advanced.reset_paths")) {
                        viewModel.updateConfig {
                            $0.t3DatabasePath = MonitorConfig.default.t3DatabasePath
                            $0.claudeProjectsPath = MonitorConfig.default.claudeProjectsPath
                        }
                    }
                    .controlSize(.small)
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.string("settings.advanced.session_titles"))
                    Text(detectedSourcesSummary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            LabeledContent(L10n.string("settings.advanced.config_file")) {
                Button(L10n.string("settings.advanced.show_in_finder"), action: viewModel.revealConfigInFinder)
                    .controlSize(.small)
            }
        }
    }
}

private struct UpdateSection: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        Section(L10n.string("settings.updates.header")) {
            Toggle(L10n.string("settings.updates.auto"), isOn: Binding(
                get: { updater.updatesAutomatically },
                set: { updater.setUpdatesAutomatically($0) }
            ))
            LabeledContent(L10n.format("settings.updates.version", updater.currentVersion)) {
                Button(L10n.string("settings.updates.check"), action: updater.checkForUpdates)
                    .controlSize(.small)
                    .disabled(!updater.canCheckForUpdates)
            }
        }
    }
}

/// Saves when editing ends, so a half-typed value never reaches the poller.
private struct CommittedTextField: View {
    let title: String
    let prompt: String
    let value: String
    let validationError: (String) -> String?
    let onCommit: (String) -> Void

    @State private var draft: String
    @State private var error: String?
    @FocusState private var isFocused: Bool

    init(
        title: String,
        prompt: String,
        value: String,
        validationError: @escaping (String) -> String? = { _ in nil },
        onCommit: @escaping (String) -> Void
    ) {
        self.title = title
        self.prompt = prompt
        self.value = value
        self.validationError = validationError
        self.onCommit = onCommit
        _draft = State(initialValue: value)
    }

    var body: some View {
        TextField(title, text: $draft, prompt: Text(prompt))
            .focused($isFocused)
            .onSubmit(commit)
            .onChange(of: isFocused) { focused in if !focused { commit() } }
            .onChange(of: draft) { _ in error = nil }
            .onChange(of: value) { draft = $0 }
            .onDisappear(perform: commit)
        if let error {
            Text(error)
                .font(.subheadline)
                .foregroundStyle(.red)
        }
    }

    private func commit() {
        let trimmed = draft.trimmed
        guard trimmed != value else { return }
        error = validationError(trimmed)
        if error == nil { onCommit(trimmed) }
    }
}

// MARK: - Helpers

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    var isHTTPURL: Bool {
        guard let url = URL(string: self), let host = url.host, !host.isEmpty else { return false }
        return url.scheme == "http" || url.scheme == "https"
    }
}

private extension TargetConfig {
    var connectionDescription: String {
        let detail: String?
        switch kind {
        case .localAuto:
            detail = nil
        case .localGateway:
            detail = "~/.simlock/gateway/daemon.sock"
        case .localWorker:
            detail = "~/.simlock/daemon.sock"
        case .socket:
            detail = socketPath
        case .http:
            detail = url
        case .ssh:
            detail = sshHost
        }
        return [kind.displayName, detail].compactMap { $0 }.joined(separator: " · ")
    }
}

private extension TargetKind {
    static let allCasesOrdered: [TargetKind] = [.localAuto, .http, .ssh, .localGateway, .localWorker, .socket]

    var displayName: String {
        switch self {
        case .localAuto: return L10n.string("target_kind.local_auto")
        case .localGateway: return L10n.string("target_kind.local_gateway")
        case .localWorker: return L10n.string("target_kind.local_worker")
        case .http: return L10n.string("target_kind.http")
        case .ssh: return L10n.string("target_kind.ssh")
        case .socket: return L10n.string("target_kind.socket")
        }
    }

    var symbolName: String {
        switch self {
        case .localAuto, .localGateway, .localWorker: return "laptopcomputer"
        case .http: return "network"
        case .ssh: return "terminal"
        case .socket: return "cable.connector"
        }
    }

    var helpDescription: String {
        switch self {
        case .localAuto:
            return L10n.string("target_kind.local_auto.help")
        case .localGateway:
            return L10n.string("target_kind.local_gateway.help")
        case .localWorker:
            return L10n.string("target_kind.local_worker.help")
        case .http, .ssh, .socket:
            return ""
        }
    }
}
