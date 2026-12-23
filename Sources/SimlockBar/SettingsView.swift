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
                Text("등록한 기기가 없습니다.")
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
                Text("기기")
                Spacer()
                Button {
                    editor = .create
                } label: {
                    Label("기기 추가", systemImage: "plus")
                }
                .controlSize(.small)
            }
        } footer: {
            Text("‘로컬 자동’ 기기 하나로 이 Mac의 Gateway에 연결된 모든 워커를 표시합니다.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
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
            "‘\(pendingDeletion?.name ?? "")’ 기기를 삭제할까요?",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            presenting: pendingDeletion
        ) { target in
            Button("삭제", role: .destructive) {
                tests[target.id] = nil
                viewModel.deleteTarget(id: target.id)
            }
            Button("취소", role: .cancel) {}
        } message: { _ in
            Text("SimlockBar에 저장한 연결 정보만 지웁니다. 기기의 Simlock은 그대로 둡니다.")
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
                            .help("메뉴 막대에 표시하는 이름")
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
                Button("편집…", action: onEdit)
                Button("연결 테스트", action: onTest)
                Divider()
                Button("위로 이동") { onMove(-1) }
                    .disabled(!canMoveUp)
                Button("아래로 이동") { onMove(1) }
                    .disabled(!canMoveDown)
                Divider()
                Button("삭제…", role: .destructive, action: onDelete)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("편집, 연결 테스트, 순서 변경, 삭제")
            .accessibilityLabel("\(target.name) 작업")

            Toggle("\(target.name) 모니터링", isOn: Binding(get: { target.isEnabled }, set: onToggle))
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
                Text("연결 확인 중…")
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
                Section(existing == nil ? "기기 추가" : "기기 편집") {
                    TextField("이름", text: $name, prompt: Text("MacBook Pro"))
                    TextField("메뉴 막대 이름", text: $shortName, prompt: Text("비워 두면 자동으로 줄임"))
                    Picker("연결 방식", selection: $kind) {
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
                    Button("연결 테스트", action: runTest)
                        .disabled(test == .running || !canSave)
                    Spacer()
                    Button("취소", action: onCancel)
                        .keyboardShortcut(.cancelAction)
                    Button(existing == nil ? "추가" : "저장") { onSave(draft) }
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
            fileField("소켓 경로", text: $socketPath, prompt: "~/.simlock/daemon.sock")

        case .http:
            TextField("주소", text: $url, prompt: Text("http://100.x.x.x:4700"))
            Picker("인증", selection: $useTokenFile) {
                Text("토큰 입력").tag(false)
                Text("토큰 파일").tag(true)
            }
            .pickerStyle(.segmented)
            if useTokenFile {
                fileField("토큰 파일", text: $tokenFile, prompt: "~/.config/simlock-menubar/mbp.token")
            } else {
                SecureField("토큰", text: $token, prompt: Text("slk_…"))
                    .help("해당 기기에서 simlock token으로 발급합니다.")
            }

        case .ssh:
            TextField("호스트", text: $sshHost, prompt: Text("user@100.x.x.x"))
            Toggle("Gateway에 연결된 워커 모두 표시", isOn: $sshUseGateway)
                .help("원격에서 simlock status를 --gateway 옵션으로 실행합니다.")
            Toggle("원격 T3 스레드 제목 조회 (선택)", isOn: $sshResolveT3Titles)
                .help("원격 Mac에 T3 Code가 설치된 경우 세션 ID로 스레드 제목을 함께 가져옵니다. DB가 없으면 자동으로 건너뜁니다.")
        }
    }

    private func fileField(_ title: String, text: Binding<String>, prompt: String) -> some View {
        HStack {
            TextField(title, text: text, prompt: Text(prompt))
            Button("선택…") {
                if let path = pickFile(title: "\(title) 선택") {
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
        Section("일반") {
            Toggle("로그인할 때 자동으로 실행", isOn: Binding(
                get: { viewModel.launchAtLogin },
                set: { viewModel.setLaunchAtLogin($0) }
            ))
            if let error = viewModel.loginItemError {
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(.red)
            }

            Picker("새로고침 주기", selection: Binding(
                get: { viewModel.config.pollIntervalSeconds },
                set: { interval in viewModel.updateConfig { $0.pollIntervalSeconds = interval } }
            )) {
                ForEach(intervals, id: \.self) { interval in
                    Text("\(interval.formatted())초").tag(interval)
                }
            }

            CommittedTextField(
                title: "Simlock 콘솔 주소",
                prompt: "http://127.0.0.1:4700/",
                value: viewModel.config.consoleURL,
                validationError: { $0.isHTTPURL ? nil : "http:// 또는 https://로 시작하는 주소를 입력하세요." },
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
            return "기본으로 Simlock --label을 표시합니다."
        }
        return "로컬 감지됨: \(found.joined(separator: " · "))"
    }

    var body: some View {
        Section("고급") {
            DisclosureGroup(isExpanded: $isExpanded) {
                CommittedTextField(
                    title: "T3 Code 데이터베이스",
                    prompt: "비워 두면 찾지 않음",
                    value: viewModel.config.t3DatabasePath ?? "",
                    onCommit: { path in viewModel.updateConfig { $0.t3DatabasePath = path.isEmpty ? nil : path } }
                )
                CommittedTextField(
                    title: "Claude 세션 폴더",
                    prompt: "비워 두면 찾지 않음",
                    value: viewModel.config.claudeProjectsPath ?? "",
                    onCommit: { path in viewModel.updateConfig { $0.claudeProjectsPath = path.isEmpty ? nil : path } }
                )
                HStack {
                    Spacer()
                    Button("기본 경로로 되돌리기") {
                        viewModel.updateConfig {
                            $0.t3DatabasePath = MonitorConfig.default.t3DatabasePath
                            $0.claudeProjectsPath = MonitorConfig.default.claudeProjectsPath
                        }
                    }
                    .controlSize(.small)
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("외부 세션 제목 연동 (선택)")
                    Text(detectedSourcesSummary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            LabeledContent("설정 파일") {
                Button("Finder에서 보기", action: viewModel.revealConfigInFinder)
                    .controlSize(.small)
            }
        }
    }
}

private struct UpdateSection: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        Section("업데이트") {
            Toggle("자동으로 업데이트", isOn: Binding(
                get: { updater.updatesAutomatically },
                set: { updater.setUpdatesAutomatically($0) }
            ))
            LabeledContent("버전 \(updater.currentVersion)") {
                Button("업데이트 확인…", action: updater.checkForUpdates)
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
        case .localAuto: return "로컬 자동"
        case .localGateway: return "로컬 Gateway"
        case .localWorker: return "로컬 Worker"
        case .http: return "원격 HTTP"
        case .ssh: return "원격 SSH"
        case .socket: return "Unix 소켓"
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
            return "이 Mac의 Gateway에 연결된 모든 워커를 표시합니다. 연결된 워커가 없으면 로컬 Worker를 표시합니다."
        case .localGateway:
            return "이 Mac의 Gateway 소켓(~/.simlock/gateway/daemon.sock)에 연결합니다."
        case .localWorker:
            return "이 Mac의 Worker 소켓(~/.simlock/daemon.sock)에 연결합니다."
        case .http, .ssh, .socket:
            return ""
        }
    }
}
