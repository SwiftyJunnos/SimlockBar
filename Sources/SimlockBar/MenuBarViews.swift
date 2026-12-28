import AppKit
import SimlockBarCore
import SwiftUI

struct MenuBarLabelView: View {
    @ObservedObject var viewModel: MonitorViewModel

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: viewModel.menuBarSymbolName)
            Text(viewModel.menuBarTitle)
                .monospacedDigit()
        }
    }
}

private enum PopoverMetrics {
    static let width: CGFloat = 340
    static let maxContentHeight: CGFloat = 520
    static let margin: CGFloat = 14
    /// Rows extend past the text margin so that their hover background does not shift the text.
    static let rowInset: CGFloat = 8
}

struct PopoverContentView: View {
    @ObservedObject var viewModel: MonitorViewModel
    @ObservedObject var updater: AppUpdater
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            if let warning = viewModel.configWarning {
                configWarningView(warning)
                Divider()
            }

            // Short content sets the window height. Long content scrolls without collapsing MenuBarExtra.
            CappedScrollView(maxHeight: PopoverMetrics.maxContentHeight) {
                contentView
            }

            if let update = updater.pendingUpdate {
                Divider()
                updateView(update)
            }

            Divider()
            footerView
        }
        .frame(width: PopoverMetrics.width)
        .onAppear { viewModel.setPopoverVisible(true) }
        .onDisappear { viewModel.setPopoverVisible(false) }
    }

    @ViewBuilder
    private var contentView: some View {
        if let snapshot = viewModel.snapshot {
            if snapshot.targets.isEmpty {
                emptyTargetsView
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(snapshot.targets.enumerated()), id: \.element.id) { index, target in
                        if index > 0 { sectionDivider }
                        targetSections(target)
                    }
                }
            }
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
                .accessibilityLabel(L10n.string("popover.loading.accessibility"))
        }
    }

    @ViewBuilder
    private func targetSections(_ target: TargetStatus) -> some View {
        switch target.result {
        case .online(let machines, let gatewayQueue, _):
            if machines.isEmpty {
                UnavailableSection(
                    title: target.name,
                    status: L10n.string("popover.no_workers.status"),
                    detail: L10n.string("popover.no_workers.detail")
                )
            }

            ForEach(Array(machines.enumerated()), id: \.element.id) { index, machine in
                if index > 0 { sectionDivider }
                MachineSection(
                    machine: machine,
                    now: viewModel.now,
                    copiedItemID: viewModel.copiedItemID,
                    onCopy: viewModel.copyToClipboard
                )
            }

            if !gatewayQueue.isEmpty {
                sectionDivider
                QueueList(
                    title: L10n.format("popover.gateway_queue.title", Int64(gatewayQueue.count)),
                    queue: gatewayQueue,
                    now: viewModel.now,
                    copiedItemID: viewModel.copiedItemID,
                    onCopy: viewModel.copyToClipboard
                )
                .padding(PopoverMetrics.margin)
            }

        case .offline(let message, let reason):
            UnavailableSection(
                title: target.name,
                status: L10n.string("popover.offline.status"),
                detail: message,
                recovery: reason == .daemonNotRunning
                    ? viewModel.localDaemonEnvironment(for: target).map { env in
                        LocalDaemonRecoveryContext(
                            targetID: target.id,
                            environment: env,
                            actionState: viewModel.localDaemonActionState(for: target),
                            copiedItemID: viewModel.copiedItemID,
                            onStart: { viewModel.runLocalDaemonAction(.start, for: target) },
                            onInstall: { viewModel.runLocalDaemonAction(.install, for: target) },
                            onCopyCommand: viewModel.copyToClipboard
                        )
                    }
                    : nil
            )
        }
    }

    private var sectionDivider: some View {
        Divider().padding(.horizontal, PopoverMetrics.margin)
    }

    private var emptyTargetsView: some View {
        VStack(spacing: 4) {
            Text(L10n.string("popover.empty.title"))
                .font(.headline)
            Text(L10n.string("popover.empty.subtitle"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button(L10n.string("popover.empty.open_settings"), action: openSettingsWindow)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    private func updateView(_ update: AppUpdater.PendingUpdate) -> some View {
        HStack {
            Label {
                Text(L10n.format("popover.update.new_version", update.version))
            } icon: {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(.blue)
            }
            Spacer()
            switch update {
            case .readyToInstall:
                Button(L10n.string("popover.update.install_and_restart"), action: updater.installPendingUpdate)
            case .needsConfirmation:
                Button(L10n.string("popover.update.button"), action: updater.installPendingUpdate)
            }
        }
        .font(.subheadline)
        .controlSize(.small)
        .padding(.horizontal, PopoverMetrics.margin)
        .padding(.vertical, 8)
    }

    private func configWarningView(_ text: String) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, PopoverMetrics.margin)
        .padding(.vertical, 8)
    }

    private var footerView: some View {
        HStack(spacing: 2) {
            footerButton(L10n.string("popover.footer.open_console"), action: viewModel.openConsole)
                .help(viewModel.config.consoleURL)
            footerButton(L10n.string("popover.footer.settings"), action: openSettingsWindow)

            Spacer(minLength: 8)

            if let staleNotice = viewModel.staleNotice {
                Text(staleNotice)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Button(action: viewModel.refreshNow) {
                ZStack {
                    Image(systemName: "arrow.clockwise")
                        .opacity(viewModel.isRefreshing ? 0 : 1)
                    if viewModel.isRefreshing {
                        ProgressView().controlSize(.mini)
                    }
                }
                .frame(width: 26, height: 24)
                .hoverHighlight()
            }
            .buttonStyle(.plain)
            .help(L10n.format("popover.footer.refresh.help", Int64(viewModel.config.pollIntervalSeconds)))
            .accessibilityLabel(L10n.string("popover.footer.refresh.accessibility"))

            footerButton(L10n.string("popover.footer.quit"), action: viewModel.quit)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, PopoverMetrics.margin - PopoverMetrics.rowInset)
        .padding(.vertical, 6)
    }

    private func footerButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .padding(.horizontal, PopoverMetrics.rowInset)
                .frame(height: 24)
                .hoverHighlight()
        }
        .buttonStyle(.plain)
    }

    private func openSettingsWindow() {
        openWindow(id: SimlockBarApp.settingsWindowID)
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - Machine

private struct MachineSection: View {
    let machine: MachineNode
    let now: Date
    let copiedItemID: String?
    let onCopy: (_ text: String, _ itemID: String) -> Void

    private var isConnected: Bool { machine.connection == .connected }
    private var capacity: CapacitySummary { machine.capacity }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                headerRow
                if isConnected {
                    if capacity.maxRunning > 0 {
                        SlotBar(used: capacity.running, total: capacity.maxRunning)
                    }
                    hostRow
                }
            }

            if !machine.leases.isEmpty {
                VStack(spacing: 0) {
                    ForEach(machine.leases) { lease in
                        LeaseRow(
                            lease: lease,
                            now: now,
                            isCopied: copiedItemID == lease.id,
                            onCopy: onCopy
                        )
                    }
                }
            } else if isConnected && capacity.running > 0 {
                Text(L10n.string("popover.machine.admin_token_required"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if !machine.queue.isEmpty {
                QueueList(
                    title: L10n.format("popover.machine.queue_title", Int64(machine.queue.count)),
                    queue: machine.queue,
                    now: now,
                    copiedItemID: copiedItemID,
                    onCopy: onCopy
                )
            }
        }
        .padding(PopoverMetrics.margin)
    }

    private var headerRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(machine.name)
                .font(.headline)
                .lineLimit(1)
            Spacer(minLength: 0)
            switch machine.connection {
            case .connected:
                Text(L10n.format("popover.machine.leased_summary", Int64(capacity.running), Int64(capacity.maxRunning)))
                    .monospacedDigit()
                    .fixedSize()
            case .disconnected:
                StatusLabel(text: L10n.string("popover.machine.disconnected"), systemImage: "xmark.circle.fill", tint: .red)
            case .incompatible:
                StatusLabel(text: L10n.string("popover.machine.incompatible"), systemImage: "xmark.circle.fill", tint: .red)
            }
        }
    }

    private var hostRow: some View {
        HStack(spacing: 10) {
            if let platformText {
                Text(platformText)
                    .help(platformLimitText)
            }
            if machine.drained {
                StatusLabel(text: L10n.string("popover.machine.drained"), systemImage: "pause.circle.fill", tint: .orange)
                    .help(L10n.string("popover.machine.drained.help"))
            }

            Spacer(minLength: 0)

            if let cpu = machine.load?.cpuPercent {
                Text("CPU \(Int(cpu.rounded()))%")
            }
            if let load = machine.load, let available = load.availableMemoryGiB {
                let text = L10n.format("popover.machine.free_memory", available)
                if load.hasPressureWarning {
                    StatusLabel(text: text, systemImage: "exclamationmark.triangle.fill", tint: .orange)
                        .help(L10n.string("popover.machine.memory_warning.help"))
                } else {
                    Text(text)
                }
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .lineLimit(1)
    }

    private var platformQuotas: [(name: String, quota: PlatformQuota)] {
        [("iOS", capacity.ios), ("Android", capacity.android)].compactMap { name, quota in
            quota.map { (name, $0) }
        }
    }

    private var platformText: String? {
        platformQuotas.isEmpty
            ? nil
            : platformQuotas.map { "\($0.name) \($0.quota.running)" }.joined(separator: " · ")
    }

    private var platformLimitText: String {
        let items = platformQuotas
            .map { L10n.format("popover.machine.platform_limit_item", $0.name, Int64($0.quota.maxRunning)) }
            .joined(separator: ", ")
        return L10n.format("popover.machine.platform_limits", items)
    }
}

/// One segment for each device that Simlock can run at the same time.
private struct SlotBar: View {
    let used: Int
    let total: Int

    private static let maxSegments = 12

    var body: some View {
        Group {
            if total <= Self.maxSegments {
                HStack(spacing: 3) {
                    ForEach(0..<total, id: \.self) { index in
                        segment(isFilled: index < used)
                    }
                }
            } else {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        segment(isFilled: false)
                        segment(isFilled: true)
                            .frame(width: proxy.size.width * min(1, CGFloat(used) / CGFloat(total)))
                    }
                }
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }

    private func segment(isFilled: Bool) -> some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(isFilled ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(0.12)))
    }
}

private struct LocalDaemonRecoveryContext {
    let targetID: String
    let environment: LocalDaemonEnvironmentStatus
    let actionState: LocalDaemonActionState
    let copiedItemID: String?
    let onStart: () -> Void
    let onInstall: () -> Void
    let onCopyCommand: (_ text: String, _ itemID: String) -> Void
}

private struct UnavailableSection: View {
    let title: String
    let status: String
    let detail: String
    var recovery: LocalDaemonRecoveryContext?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    StatusLabel(text: status, systemImage: "xmark.circle.fill", tint: .red)
                }
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .help(detail)
            }

            if let recovery {
                LocalDaemonRecoveryBar(context: recovery)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(PopoverMetrics.margin)
    }
}

private struct LocalDaemonRecoveryBar: View {
    let context: LocalDaemonRecoveryContext

    private var startCommand: String {
        context.environment.displayCommand(for: .start)
    }

    private var installCommand: String {
        context.environment.displayCommand(for: .install)
    }

    private var copyItemID: String {
        "daemon-cmd-\(context.targetID)"
    }

    private var isCommandCopied: Bool {
        context.copiedItemID == copyItemID
    }

    private var isRunning: Bool {
        if case .running = context.actionState { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if context.environment.isCLIAvailable {
                HStack(spacing: 8) {
                    Button(action: context.onStart) {
                        if case .running(.start) = context.actionState {
                            HStack(spacing: 5) {
                                ProgressView().controlSize(.mini)
                                Text(L10n.string("popover.offline.starting_daemon"))
                            }
                        } else {
                            Text(L10n.string("popover.offline.start_daemon"))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isRunning)
                    .help(L10n.format("popover.offline.start_daemon.help", startCommand))

                    if !context.environment.servicesInstalled {
                        Button(action: context.onInstall) {
                            if case .running(.install) = context.actionState {
                                HStack(spacing: 5) {
                                    ProgressView().controlSize(.mini)
                                    Text(L10n.string("popover.offline.installing_service"))
                                }
                            } else {
                                Text(L10n.string("popover.offline.install_service"))
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(isRunning)
                        .help(L10n.format("popover.offline.install_service.help", installCommand))
                    }

                    Spacer(minLength: 4)

                    Button(action: { context.onCopyCommand(startCommand, copyItemID) }) {
                        Image(systemName: isCommandCopied ? "checkmark" : "doc.on.doc")
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 22)
                            .hoverHighlight()
                    }
                    .buttonStyle(.plain)
                    .help(L10n.format("popover.offline.copy_command.help", startCommand))
                    .accessibilityLabel(L10n.string("popover.offline.copy_command.accessibility"))
                }
                .controlSize(.small)

                if case .failed(let errorMessage) = context.actionState {
                    Label {
                        Text(errorMessage)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .help(errorMessage)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.string("popover.offline.command_hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button(action: { context.onCopyCommand(startCommand, copyItemID) }) {
                        HStack(spacing: 6) {
                            Text(startCommand)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            if isCommandCopied {
                                Text(L10n.string("popover.row.copied"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Image(systemName: "doc.on.doc")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                        )
                        .hoverHighlight()
                    }
                    .buttonStyle(.plain)
                    .help(L10n.format("popover.offline.copy_command.help", startCommand))
                    .accessibilityLabel(L10n.string("popover.offline.copy_command.accessibility"))
                }
            }
        }
    }
}

/// Only the icon carries the color, so the text stays readable in light mode.
private struct StatusLabel: View {
    let text: String
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .imageScale(.small)
            Text(text)
                .foregroundStyle(.primary)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Sessions

private struct LeaseRow: View {
    let lease: LeaseInfo
    let now: Date
    let isCopied: Bool
    let onCopy: (_ text: String, _ itemID: String) -> Void

    var body: some View {
        SessionRow(
            title: lease.session.displayTitle,
            subtitle: "\(lease.deviceModel) · \(lease.secondaryLabel ?? osText ?? lease.platform)",
            duration: DurationFormatter.formatElapsed(from: lease.grantedAt, to: now),
            notice: lease.expiryNotice(at: now),
            isCopied: isCopied,
            help: helpText,
            action: { onCopy("\(lease.session.displayTitle) (\(lease.id))", lease.id) }
        ) {
            Image(systemName: lease.platform == "android" ? "smartphone" : "iphone")
                .foregroundStyle(Color.accentColor)
        }
    }

    private var osText: String? {
        guard let os = lease.osVersion, !os.isEmpty else { return nil }
        return lease.platform == "ios" ? "iOS \(os)" : "API \(os)"
    }

    private var helpText: String {
        let device = [lease.deviceModel, osText, lease.mode].compactMap { $0 }.joined(separator: " · ")
        var lines = [device]
        if let label = lease.secondaryLabel { lines.append(label) }
        lines.append(L10n.format("popover.lease.started_at", Self.clock.string(from: lease.grantedAt)))
        if let deadline = lease.ttlDeadline {
            lines.append(L10n.format("popover.lease.expires_at", Self.clock.string(from: deadline)))
        }
        lines.append(L10n.string("popover.lease.copy_help"))
        return lines.joined(separator: "\n")
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

private struct QueueList: View {
    let title: String
    let queue: [QueueInfo]
    let now: Date
    let copiedItemID: String?
    let onCopy: (_ text: String, _ itemID: String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            StatusLabel(text: title, systemImage: "hourglass", tint: .orange)
                .font(.subheadline.weight(.semibold))

            VStack(spacing: 0) {
                ForEach(Array(queue.enumerated()), id: \.element.id) { index, item in
                    SessionRow(
                        title: item.session.displayTitle,
                        subtitle: [item.requestedModel, item.localizedReason]
                            .compactMap { $0 }
                            .joined(separator: " · "),
                        duration: DurationFormatter.formatElapsed(from: item.createdAt, to: now),
                        notice: nil,
                        isCopied: copiedItemID == item.id,
                        help: L10n.string("popover.queue.copy_help"),
                        action: { onCopy("\(item.session.displayTitle) (\(item.id))", item.id) }
                    ) {
                        Text("\(item.position ?? index + 1)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(
                                L10n.format("popover.queue.position.accessibility", Int64(item.position ?? index + 1))
                            )
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SessionRow<Leading: View>: View {
    let title: String
    let subtitle: String
    let duration: String
    let notice: String?
    let isCopied: Bool
    let help: String
    let action: () -> Void
    @ViewBuilder let leading: Leading

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                leading
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(title)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Text(isCopied ? L10n.string("popover.row.copied") : duration)
                            .foregroundStyle(isCopied ? .secondary : .primary)
                            .fixedSize()
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(subtitle)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if let notice {
                            Text(notice)
                                .fixedSize()
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                .monospacedDigit()
            }
            .padding(.horizontal, PopoverMetrics.rowInset)
            .padding(.vertical, 5)
            .hoverHighlight()
        }
        .buttonStyle(.plain)
        .help(help)
        .padding(.horizontal, -PopoverMetrics.rowInset)
    }
}

private struct MeasuredContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Sizes vertically to its content up to `maxHeight`, then scrolls.
/// Unlike `ViewThatFits { content; ScrollView { content } }`, this reports the capped content height
/// as its minimum height so `MenuBarExtra(.window)` cannot collapse the popover to footer-only height,
/// and avoids wrapping short content in a `ScrollView` (preventing permanent scrollbar gutters).
private struct CappedScrollView<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: () -> Content
    @State private var needsScroll = false

    var body: some View {
        CappedScrollLayout(maxHeight: maxHeight) {
            content()
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: MeasuredContentHeightKey.self, value: proxy.size.height)
                    }
                )
                .hidden()
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            if needsScroll {
                ScrollView(.vertical) {
                    content()
                }
            } else {
                content()
            }
        }
        .clipped()
        .onPreferenceChange(MeasuredContentHeightKey.self) { height in
            let shouldScroll = height > maxHeight + 0.5
            if shouldScroll != needsScroll {
                needsScroll = shouldScroll
            }
        }
    }
}

private struct CappedScrollLayout: Layout {
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let measurer = subviews.first else { return .zero }
        let width: CGFloat
        if let proposedWidth = proposal.width, proposedWidth > 0 {
            width = proposedWidth
        } else {
            width = measurer.sizeThatFits(.unspecified).width
        }
        let natural = measurer.sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: width, height: min(natural.height, maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count >= 2 else { return }
        // Place measurer at full width and unconstrained height so GeometryReader reports true content height.
        subviews[0].place(
            at: bounds.origin,
            proposal: ProposedViewSize(width: bounds.width, height: nil)
        )
        subviews[1].place(
            at: bounds.origin,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}
