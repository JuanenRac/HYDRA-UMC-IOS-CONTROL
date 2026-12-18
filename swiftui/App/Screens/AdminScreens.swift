// HYDRA-UMC-IOS-CONTROL - the pages of the account and of the administration, opened from More: second sign-in step, options of the server, audit record, who connects,
// ecosystem, assistant, check of the connection, log of the session and Bluetooth. Each reads on request; nothing here moves a robot.
// Copyright (C) 2026 JuanenRac (Electro Hobby 3D). GPL-3.0-or-later.
import SwiftUI
import UIKit
import HydraCore

enum AdminSheet: String, Identifiable {
    case totp, options, safety, audit, connections, ecosystem, assistant, diagnostics, log, ble
    var id: String { rawValue }
}

/// The rows of More that open those pages.
struct AdminMenu: View {
    @EnvironmentObject var model: AppModel
    @State private var sheet: AdminSheet?

    var body: some View {
        VStack(spacing: 12) {
            MenuRow(symbol: "key", title: model.tr("totpTitle"), subtitle: model.tr("totpIntro")) { sheet = .totp }
                .accessibilityIdentifier("more-totp")
            MenuRow(symbol: "bubble.left.and.bubble.right", title: model.tr("voiceAssistantTitle")) { sheet = .assistant }
                .accessibilityIdentifier("more-assistant")
            MenuRow(symbol: "waveform.path.ecg", title: model.tr("diagTitle"), subtitle: model.tr("diagIntro")) { sheet = .diagnostics }
                .accessibilityIdentifier("more-diagnostics")
            MenuRow(symbol: "square.grid.2x2", title: model.tr("commonEcosystem")) { sheet = .ecosystem }
                .accessibilityIdentifier("more-ecosystem")
            MenuRow(symbol: "person.2", title: model.tr("connectionsTitle")) { sheet = .connections }
                .accessibilityIdentifier("more-connections")
            MenuRow(symbol: "list.bullet.rectangle", title: model.tr("auditTitle")) { sheet = .audit }
                .accessibilityIdentifier("more-audit")
            MenuRow(symbol: "slider.horizontal.3", title: model.tr("serverOptionsTitle")) { sheet = .options }
                .accessibilityIdentifier("more-server-options")
            MenuRow(symbol: "shield.lefthalf.filled", title: model.tr("safetyLimitsTitle")) { sheet = .safety }
                .accessibilityIdentifier("more-safety-limits")
            MenuRow(symbol: "text.alignleft", title: model.tr("telemetryTabLogs")) { sheet = .log }
                .accessibilityIdentifier("more-log")
            MenuRow(symbol: "antenna.radiowaves.left.and.right", title: model.tr("bleTitle")) { sheet = .ble }
                .accessibilityIdentifier("more-ble")
        }
        .sheet(item: $sheet) { which in
            switch which {
            case .totp: TotpSheet()
            case .options: ServerOptionsSheet()
            case .safety: SafetyLimitsSheet()
            case .audit: AuditSheet()
            case .connections: ConnectionsSheet()
            case .ecosystem: EcosystemSheet()
            case .assistant: AssistantSheet()
            case .diagnostics: DiagnosticsSheet()
            case .log: LogSheet()
            case .ble: BleSheet()
            }
        }
    }
}

/// What a page that reads says while it waits and when it cannot read.
private struct ReadingState: View {
    @EnvironmentObject var model: AppModel
    let loading: Bool
    let failure: String?
    let retry: () -> Void

    var body: some View {
        if loading {
            HStack(spacing: 10) {
                ProgressView()
                Text(model.tr("commonLoading")).font(.system(size: 13)).foregroundColor(Theme.muted)
            }
        }
        if let failure {
            Panel(tint: Theme.amber) {
                Text(model.tr(failure)).font(.system(size: 13))
                Button(model.tr("commonRetry"), action: retry).buttonStyle(PrimaryButtonStyle(secondary: true))
            }
        }
    }
}

/// A read that was refused for the session: the app goes back to the sign-in, as anywhere else.
@MainActor
private func problemOf(_ error: Error, _ model: AppModel) -> ReadingProblem {
    let problem = ReadingProblem.of(error)
    if problem == .session { model.controller.apiSessionEnded() }
    return problem
}

// MARK: - Second step of the sign-in

struct TotpSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var status: TotpStatus?
    @State private var failure: TotpFailure?
    @State private var loading = true
    @State private var busy = false
    @State private var password = ""
    @State private var code = ""
    @State private var enrolment: TotpEnrolment?
    @State private var showKey = false
    @State private var copied = false
    @State private var recovery: [String]?
    @State private var showCodes = false
    @State private var done: String?

    private func tr(_ key: String, _ values: [String: String] = [:]) -> String { model.tr(key, values) }

    private func clearSecrets() {
        enrolment = nil
        recovery = nil
        showKey = false
        showCodes = false
        password = ""
        code = ""
    }

    private func load() async {
        guard let client = model.controller.adminClient else { return }
        loading = true
        failure = nil
        do { status = try await client.totpStatus() } catch { failure = TotpRules.failure(of: error) }
        loading = false
    }

    /// One call; a refusal becomes a sentence and the fields stay as they were.
    private func run(needsCode: Bool = false, _ call: @escaping (HydraClient) async throws -> Void) {
        guard let client = model.controller.adminClient, !busy else { return }
        busy = true
        failure = nil
        done = nil
        Task {
            do { try await call(client) } catch { failure = TotpRules.failure(of: error, needsCodeIfPasswordRefused: needsCode) }
            busy = false
        }
    }

    private func begin() {
        let typed = password
        run { client in
            enrolment = try await client.totpBegin(password: typed)
            password = ""
        }
    }

    private func confirm() {
        let typed = code
        run { client in
            recovery = try await client.totpConfirm(code: typed)
            enrolment = nil
            showKey = false
            code = ""
            done = "totpDoneOn"
            status = try? await client.totpStatus()
        }
    }

    private func turnOff() {
        let (secret, typed) = (password, code)
        run(needsCode: true) { client in
            try await client.totpDisable(password: secret, code: typed)
            clearSecrets()
            done = "totpDoneOff"
            status = try? await client.totpStatus()
        }
    }

    private func newCodes() {
        let (secret, typed) = (password, code)
        run(needsCode: true) { client in
            recovery = try await client.totpNewRecoveryCodes(password: secret, code: typed)
            password = ""
            code = ""
            done = "totpDoneNewCodes"
            status = try? await client.totpStatus()
        }
    }

    private func copyKey(_ secret: String) {
        UIPasteboard.general.setItems([["public.utf8-plain-text": secret]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
        copied = true
    }

    var body: some View {
        SheetFrame(tr("totpTitle")) {
            Text(tr("totpIntro")).font(.system(size: 13)).foregroundColor(Theme.muted)
            if loading { ReadingState(loading: true, failure: nil, retry: {}) }
            if let failure {
                Panel(tint: Theme.amber) {
                    Text(tr(failure.textKey, failure.values)).font(.system(size: 13)).accessibilityIdentifier("totp-error")
                    if status == nil { Button(tr("totpRetry")) { Task { await load() } }.buttonStyle(PrimaryButtonStyle(secondary: true)) }
                }
            }
            if let done { Panel(tint: Theme.ok) { Text(tr(done)).font(.system(size: 13, weight: .semibold)) } }
            if let recovery { recoveryPanel(recovery) }
            if let status, recovery == nil {
                if let enrolment { enrolPanel(enrolment) } else if status.enabled { onPanel(status) } else { offPanel() }
            }
        }
        .task { await load() }
        .onDisappear { clearSecrets() }
        // what is secret is hidden again when the app leaves the front
        .onChange(of: scenePhase) { phase in
            if phase != .active {
                showKey = false
                showCodes = false
            }
        }
    }

    private func offPanel() -> some View {
        Panel {
            Text(tr("totpStatusOff")).font(.system(size: 14, weight: .semibold))
            SecretField(tr("totpPasswordLabel"), text: $password).textContentType(.password).hydraField()
            Button(tr("totpStart"), action: begin).buttonStyle(PrimaryButtonStyle()).disabled(password.isEmpty || busy)
        }
    }

    private func enrolPanel(_ made: TotpEnrolment) -> some View {
        Panel {
            Text(tr("totpKeyTitle")).font(.system(size: 14, weight: .semibold))
            Text(tr("totpScanHint")).font(.system(size: 12)).foregroundColor(Theme.muted)
            Text(showKey ? TotpRules.groupedKey(made.secret) : TotpRules.maskedKey(made.secret))
                .font(.system(size: 15, design: .monospaced))
                .accessibilityLabel(showKey ? TotpRules.groupedKey(made.secret) : tr("totpKeyHiddenDesc"))
            HStack {
                Button(showKey ? tr("totpKeyHide") : tr("totpKeyShow")) { showKey.toggle() }.buttonStyle(PrimaryButtonStyle(secondary: true))
                Button(copied ? tr("totpKeyCopied") : tr("totpCopyKey")) { copyKey(made.secret) }.buttonStyle(PrimaryButtonStyle(secondary: true))
            }
            TextField(tr("totpCodeLabel"), text: $code).keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled().hydraField()
            Button(tr("totpConfirm"), action: confirm).buttonStyle(PrimaryButtonStyle()).disabled(code.isEmpty || busy)
            Button(tr("totpCancel")) {
                enrolment = nil
                code = ""
                showKey = false
            }
            .buttonStyle(PrimaryButtonStyle(secondary: true))
        }
    }

    private func onPanel(_ current: TotpStatus) -> some View {
        Panel {
            Text(tr("totpStatusOn", ["count": String(current.recoveryLeft)])).font(.system(size: 14, weight: .semibold))
            if TotpRules.recoveryIsLow(current.recoveryLeft) {
                Text(tr("totpLowWarning", ["count": String(current.recoveryLeft)])).font(.system(size: 13)).foregroundColor(Theme.amber)
            }
            SecretField(tr("totpPasswordLabel"), text: $password).textContentType(.password).hydraField()
            TextField(tr("totpTurnOffCodeLabel"), text: $code).textInputAutocapitalization(.never).autocorrectionDisabled().hydraField()
            Button(tr("totpNewCodes"), action: newCodes).buttonStyle(PrimaryButtonStyle()).disabled(password.isEmpty || code.isEmpty || busy)
            Text(tr("totpNewCodesHint")).font(.system(size: 12)).foregroundColor(Theme.muted)
            Button(tr("totpTurnOff"), action: turnOff).buttonStyle(PrimaryButtonStyle(secondary: true)).disabled(password.isEmpty || code.isEmpty || busy)
        }
    }

    private func recoveryPanel(_ codes: [String]) -> some View {
        Panel(tint: Theme.amber) {
            Text(tr("totpRecoveryTitle")).font(.system(size: 14, weight: .semibold))
            Text(tr("totpRecoveryHint")).font(.system(size: 12)).foregroundColor(Theme.muted)
            if showCodes {
                ForEach(codes, id: \.self) { Text($0).font(.system(size: 15, design: .monospaced)).textSelection(.enabled) }
            } else {
                Text(tr("totpRecoveryHiddenDesc")).font(.system(size: 13))
            }
            Button(showCodes ? tr("totpRecoveryHide") : tr("totpRecoveryShow")) { showCodes.toggle() }.buttonStyle(PrimaryButtonStyle(secondary: true))
            Button(tr("totpRecoverySaved")) {
                recovery = nil
                showCodes = false
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }
}

// MARK: - Options of the server

struct ServerOptionsSheet: View {
    @EnvironmentObject var model: AppModel
    @State private var current: ServerSecurityOptions?
    @State private var values = ServerSecurityValues()
    @State private var failure: String?
    @State private var loading = true
    @State private var saving = false
    @State private var saved = false
    @State private var asking: [ProtectionLowering] = []
    @State private var password = ""
    @State private var code = ""
    @State private var refused: SignInRefusal?
    @State private var proving = false

    private func load() async {
        guard let client = model.controller.adminClient else { return }
        loading = true
        failure = nil
        saved = false
        do {
            let read = try await client.serverConfig()
            current = read
            values = read.toValues()
        } catch {
            failure = problemOf(error, model).textKey("serverOptions", hasForbidden: true)
        }
        loading = false
    }

    private func save() {
        guard let current else { return }
        let lowering = ServerSecurity.lowerings(current: current, next: values)
        refused = nil
        password = ""
        code = ""
        proving = false
        if lowering.isEmpty { send(nil) } else { asking = lowering }
    }

    /// The password and the code of a new sign-in, asked after the confirmation; the password goes through the field with the eye.
    private func signInProofPanel(_ needs: SignInNeeds) -> some View {
        let proof = SignInProof(username: model.controller.sessionUser, password: password, code: code)
        return Panel {
            Text(model.tr("serverOptionsSignInHint")).font(.system(size: 12)).foregroundColor(Theme.muted)
            if needs.password { SecretField(model.tr("commonPassword"), text: $password).textContentType(.password).hydraField() }
            if needs.code { TextField(model.tr("totpCodeLabel"), text: $code).textInputAutocapitalization(.never).autocorrectionDisabled().hydraField() }
            Button(model.tr("serverOptionsConfirmYes")) {
                proving = false
                password = ""
                code = ""
                send(proof)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(saving || !proof.complete(needs))
            Button(model.tr("commonCancel")) {
                proving = false
                password = ""
                code = ""
            }
            .buttonStyle(PrimaryButtonStyle(secondary: true))
        }
    }

    /// The proof of a recent sign-in, only when the flash switch is being turned on and the server asks for one.
    private var asksSignIn: Bool { asking.contains(.manifestFlashOn) && (current?.signInNeeds.any ?? true) }

    private func send(_ proof: SignInProof?) {
        guard let client = model.controller.adminClient, let current, let patch = ServerSecurity.patch(current: current, next: values) else { return }
        saving = true
        failure = nil
        Task {
            do {
                let now = try await client.saveServerConfig(patch, needs: current.signInNeeds, proof: proof)
                self.current = now
                values = now.toValues()
                saved = true
            } catch let error as SignInRefused {
                refused = error.refusal
            } catch {
                failure = problemOf(error, model).textKey("serverOptions", hasForbidden: true)
            }
            saving = false
        }
    }

    private func source(_ option: ServerOption) -> String? {
        switch option.source {
        case .env: return model.tr("serverOptionsSourceEnv")
        case .config: return model.tr("serverOptionsSourceConfig")
        case .standard: return nil
        }
    }

    var body: some View {
        SheetFrame(model.tr("serverOptionsTitle")) {
            Text(model.tr("serverOptionsIntro")).font(.system(size: 13)).foregroundColor(Theme.muted)
            ReadingState(loading: loading, failure: failure) { Task { await load() } }
            if let current {
                if current.isEmpty {
                    Text(model.tr("serverOptionsNone")).font(.system(size: 13)).foregroundColor(Theme.muted)
                } else {
                    Panel {
                        ForEach(ServerSecurity.fields.indices, id: \.self) { index in
                            let field = ServerSecurity.fields[index]
                            if let option = current[keyPath: field.option] {
                                Toggle(isOn: Binding(get: { values[keyPath: field.value] }, set: { values[keyPath: field.value] = $0 })) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(model.tr(field.labelKey)).font(.system(size: 14, weight: .semibold))
                                        if let help = field.helpKey { Text(model.tr(help)).font(.system(size: 12)).foregroundColor(Theme.muted) }
                                        if let note = source(option) { Text(note).font(.system(size: 11)).foregroundColor(Theme.amber) }
                                    }
                                }
                                .disabled(option.locked || saving)
                            }
                        }
                    }
                    Button(model.tr("serverOptionsSave"), action: save)
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(saving || ServerSecurity.patch(current: current, next: values) == nil)
                    if proving { signInProofPanel(current.signInNeeds) }
                    if let refused { Text(model.tr(refused.textKey)).font(.system(size: 13)).foregroundColor(Theme.amber) }
                    if saved { Text(model.tr("serverOptionsSaved")).font(.system(size: 13)).foregroundColor(Theme.ok) }
                }
            }
        }
        .task { await load() }
        .alert(model.tr("serverOptionsConfirmTitle"), isPresented: Binding(get: { !asking.isEmpty }, set: { if !$0 { asking = [] } })) {
            Button(model.tr("serverOptionsConfirmYes"), role: .destructive) {
                let needsProof = asksSignIn
                asking = []
                if needsProof { proving = true } else { send(nil) }
            }
            Button(model.tr("commonCancel"), role: .cancel) { asking = [] }
        } message: {
            Text(asking.map { model.tr($0.textKey) }.joined(separator: "\n\n"))
        }
    }
}

// MARK: - Safety limits of the server

struct SafetyLimitsSheet: View {
    @EnvironmentObject var model: AppModel
    @State private var current: SafetyLimitsState?
    @State private var form: SafetyForm?
    @State private var failure: String?
    @State private var problem: (SafetyProblem, String)?
    @State private var loading = true
    @State private var saving = false
    @State private var saved = false
    @State private var nothingChanged = false
    @State private var newModel = ""
    @State private var asking: [SafetyLowering] = []
    @State private var pending: [String: Any]?

    private func load() async {
        guard let client = model.controller.adminClient else { return }
        loading = true
        failure = nil
        saved = false
        do {
            let read = try await client.safetyLimits()
            current = read
            form = SafetyLimitsAdmin.formOf(read.limits)
        } catch {
            failure = failureKey(error)
        }
        loading = false
    }

    private func failureKey(_ error: Error) -> String {
        if (error as? ApiError)?.status == 400 { return "safetyLimitsFailureRefused" }
        return problemOf(error, model).textKey("safetyLimits", hasForbidden: true)
    }

    private func edit(_ change: (inout SafetyForm) -> Void) {
        guard var next = form else { return }
        change(&next)
        form = next
        problem = nil
        nothingChanged = false
        saved = false
    }

    private func save() {
        guard let current, let form else { return }
        let built = SafetyLimitsAdmin.patchFor(current, form)
        guard let patch = built.patch else {
            problem = (built.problem ?? .number, built.field ?? "")
            return
        }
        if patch.isEmpty {
            nothingChanged = true
            return
        }
        let lowering = SafetyLimitsAdmin.lowerings(SafetyLimitsAdmin.formOf(current.limits), form)
        if SafetyConfirmation.needed(lowering) {
            pending = patch
            asking = lowering
        } else {
            send(patch)
        }
    }

    private func send(_ patch: [String: Any]) {
        guard let client = model.controller.adminClient else { return }
        saving = true
        failure = nil
        Task {
            do {
                let now = try await client.saveSafetyLimits(patch)
                current = now
                form = SafetyLimitsAdmin.formOf(now.limits)
                saved = true
                model.controller.logTelemetry("safety limits changed: " + SafetyLimitsAdmin.sectionsOf(patch))
            } catch {
                failure = failureKey(error)
            }
            saving = false
        }
    }

    private func text(_ title: String, _ keyPath: WritableKeyPath<SafetyForm, String>) -> some View {
        TextField(title, text: Binding(get: { form?[keyPath: keyPath] ?? "" }, set: { value in edit { $0[keyPath: keyPath] = value } }))
            .keyboardType(.decimalPad)
            .hydraField()
    }

    private func toggle(_ title: String, _ help: String?, _ keyPath: WritableKeyPath<SafetyForm, Bool>) -> some View {
        Toggle(isOn: Binding(get: { form?[keyPath: keyPath] ?? false }, set: { value in edit { $0[keyPath: keyPath] = value } })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                if let help { Text(help).font(.system(size: 12)).foregroundColor(Theme.muted) }
            }
        }
    }

    private func presetName(_ name: String) -> String { model.tr("safetyLimitsPreset" + name.capitalized) }

    private func typeName(_ name: String) -> String {
        switch name {
        case "jog": return model.tr("safetyLimitsTypeJog")
        case "home": return model.tr("safetyLimitsTypeHome")
        case "stop_ramp": return model.tr("safetyLimitsTypeStopRamp")
        default: return model.tr("safetyLimitsTypeJoint")
        }
    }

    private func presetPicker(_ title: String, _ keyPath: WritableKeyPath<MotionForm, String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 13, weight: .semibold))
            Picker(title, selection: Binding(get: { form?.motion[keyPath: keyPath] ?? "slow" }, set: { value in edit { $0.motion[keyPath: keyPath] = value } })) {
                ForEach(motionPresets, id: \.self) { Text(presetName($0)).tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }

    var body: some View {
        SheetFrame(model.tr("safetyLimitsTitle")) {
            Text(model.tr("safetyLimitsIntro")).font(.system(size: 13)).foregroundColor(Theme.muted)
            ReadingState(loading: loading, failure: failure) { Task { await load() } }
            if current != nil, let shown = form {
                Panel {
                    Text(model.tr("safetyLimitsSectionJog")).font(.system(size: 15, weight: .bold))
                    toggle(model.tr("safetyLimitsArmRequired"), model.tr("safetyLimitsArmRequiredHelp"), \.armRequired)
                    text(model.tr("safetyLimitsArmTtl"), \.armTtlSeconds)
                    text(model.tr("safetyLimitsDefaultAmount"), \.defaultMaxAmount)
                    text(model.tr("safetyLimitsDefaultAbsolute"), \.defaultMaxAbsolute)
                    text(model.tr("safetyLimitsDefaultBed"), \.defaultBedMaxC)
                    toggle(model.tr("safetyLimitsRequireController"), model.tr("safetyLimitsRequireControllerHelp"), \.requireControllerId)
                    text(model.tr("safetyLimitsAuditInterval"), \.auditMotionSeconds)
                    Text(model.tr("safetyLimitsAuditIntervalHelp")).font(.system(size: 12)).foregroundColor(Theme.muted)
                }
                Panel {
                    Text(model.tr("safetyLimitsSectionModels")).font(.system(size: 15, weight: .bold))
                    Text(model.tr("safetyLimitsModelsHelp")).font(.system(size: 12)).foregroundColor(Theme.muted)
                    ForEach(shown.rows.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(shown.rows[index].model).font(.system(size: 14, weight: .semibold))
                            TextField(model.tr("safetyLimitsRowAmount"), text: Binding(get: { form?.rows[index].maxAmount ?? "" }, set: { value in edit { $0.rows[index].maxAmount = value } }))
                                .keyboardType(.decimalPad).hydraField()
                            TextField(model.tr("safetyLimitsRowAbsolute"), text: Binding(get: { form?.rows[index].maxAbsolute ?? "" }, set: { value in edit { $0.rows[index].maxAbsolute = value } }))
                                .keyboardType(.decimalPad).hydraField()
                            TextField(model.tr("safetyLimitsRowBed"), text: Binding(get: { form?.rows[index].bedMaxC ?? "" }, set: { value in edit { $0.rows[index].bedMaxC = value } }))
                                .keyboardType(.decimalPad).hydraField()
                        }
                    }
                    TextField(model.tr("safetyLimitsNewModel"), text: $newModel).textInputAutocapitalization(.never).autocorrectionDisabled().hydraField()
                    Button(model.tr("safetyLimitsAddModel")) {
                        let key = SafetyLimitsAdmin.modelKey(newModel)
                        if !key.isEmpty, !shown.rows.contains(where: { SafetyLimitsAdmin.modelKey($0.model) == key }) {
                            edit { $0.rows.append(SafetyModelRow(model: key)) }
                            newModel = ""
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle(secondary: true))
                    .disabled(SafetyLimitsAdmin.modelKey(newModel).isEmpty)
                }
                Panel {
                    Text(model.tr("safetyLimitsMotionTitle")).font(.system(size: 15, weight: .bold))
                    Text(model.tr("safetyLimitsMotionHelp", ["ceiling": String(Int(motionTcpHardMmS))])).font(.system(size: 12)).foregroundColor(Theme.muted)
                    Toggle(isOn: Binding(get: { form?.motion.enabled ?? false }, set: { value in edit { $0.motion.enabled = value } })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.tr("safetyLimitsMotionEnabled")).font(.system(size: 14, weight: .semibold))
                            Text(model.tr("safetyLimitsMotionEnabledHelp")).font(.system(size: 12)).foregroundColor(Theme.muted)
                        }
                    }
                    presetPicker(model.tr("safetyLimitsMotionMaxPreset"), \.maxPreset)
                    presetPicker(model.tr("safetyLimitsMotionDefaultPreset"), \.defaultPreset)
                    Text(model.tr("safetyLimitsMotionTypes")).font(.system(size: 13, weight: .semibold))
                    ForEach(motionTypes, id: \.self) { type in
                        Toggle(typeName(type), isOn: Binding(get: { form?.motion.allowedTypes.contains(type) ?? false }, set: { on in
                            edit { if on { _ = $0.motion.allowedTypes.insert(type) } else { _ = $0.motion.allowedTypes.remove(type) } }
                        }))
                    }
                    Text(model.tr("safetyLimitsMotionTypesHelp")).font(.system(size: 12)).foregroundColor(Theme.muted)
                    ForEach(motionPresets, id: \.self) { name in
                        TextField(model.tr("safetyLimitsMotionTcp", ["preset": presetName(name)]), text: Binding(get: { form?.motion.tcp[name] ?? "" }, set: { value in edit { $0.motion.tcp[name] = value } }))
                            .keyboardType(.decimalPad).hydraField()
                    }
                    Text(model.tr("safetyLimitsMotionEvidence")).font(.system(size: 12)).foregroundColor(Theme.muted)
                }
                if let problem {
                    Text(model.tr(problem.0.textKey, ["field": problem.1])).font(.system(size: 13)).foregroundColor(Theme.alert)
                }
                if nothingChanged { Text(model.tr("safetyLimitsNothingChanged")).font(.system(size: 13)).foregroundColor(Theme.muted) }
                Button(model.tr("safetyLimitsSave"), action: save)
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(saving)
                Button(model.tr("safetyLimitsRestoreDefaults")) { if let current { form = SafetyLimitsAdmin.formOf(current.defaults); problem = nil; nothingChanged = false } }
                    .buttonStyle(PrimaryButtonStyle(secondary: true))
                    .disabled(saving)
                if saved { Text(model.tr("safetyLimitsSaved")).font(.system(size: 13)).foregroundColor(Theme.ok) }
            }
        }
        .task { await load() }
        .sheet(isPresented: Binding(get: { !asking.isEmpty }, set: { if !$0 { asking = []; pending = nil } })) {
            SafetyConfirmSheet(lowerings: asking) {
                let patch = pending
                asking = []
                pending = nil
                if let patch { send(patch) }
            } cancel: {
                asking = []
                pending = nil
            }
            .environmentObject(model)
        }
    }
}

/// The reinforced confirmation of a change that lowers a protection: a typed word, then the unlock of the phone.
struct SafetyConfirmSheet: View {
    @EnvironmentObject var model: AppModel
    let lowerings: [SafetyLowering]
    let confirm: () -> Void
    let cancel: () -> Void
    @State private var typed = ""
    @State private var lockFailed = false
    private let lock = PhoneLock()

    var body: some View {
        let word = model.tr("safetyLimitsConfirmWord")
        VStack(alignment: .leading, spacing: 12) {
            Text(model.tr("safetyLimitsConfirmTitle")).font(.system(size: 18, weight: .bold))
            Text(model.tr("safetyLimitsConfirmIntro")).font(.system(size: 13))
            ForEach(lowerings, id: \.self) { Text("- " + model.tr($0.textKey)).font(.system(size: 13)) }
            TextField(model.tr("safetyLimitsConfirmType", ["word": word]), text: $typed).textInputAutocapitalization(.never).autocorrectionDisabled().hydraField()
            if lock.isAvailable { Text(model.tr("safetyLimitsConfirmLockNext")).font(.system(size: 12)).foregroundColor(Theme.muted) }
            if lockFailed { Text(model.tr("biometricAuthFailed")).font(.system(size: 12)).foregroundColor(Theme.alert) }
            Button(model.tr("safetyLimitsConfirmYes")) {
                Task {
                    let steps = SafetyConfirmation.steps(lowerings, deviceLockAvailable: lock.isAvailable)
                    if steps.contains(.deviceLock) {
                        if await lock.authenticate(reason: model.tr("safetyLimitsLockSubtitle")) { confirm() } else { lockFailed = true }
                    } else {
                        confirm()
                    }
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!SafetyConfirmation.wordMatches(typed, word))
            Button(model.tr("commonCancel"), action: cancel).buttonStyle(PrimaryButtonStyle(secondary: true))
        }
        .padding(16)
        .background(Theme.background.ignoresSafeArea())
    }
}

// MARK: - Audit record

struct AuditSheet: View {
    @EnvironmentObject var model: AppModel
    @State private var read: AuditRead?
    @State private var chain: ChainCheck?
    @State private var failure: String?
    @State private var loading = true
    @State private var limit = 100
    @State private var type = ""

    private func load(verify: Bool) async {
        guard let client = model.controller.adminClient else { return }
        loading = true
        failure = nil
        do {
            let answer = try await client.audit(query: AuditRecord.query(limit: limit, type: type.isEmpty ? nil : type, verify: verify))
            read = answer
            chain = verify ? AuditRecord.checkChain(answer.lines) : nil
        } catch {
            failure = problemOf(error, model).textKey("audit", hasForbidden: true)
        }
        loading = false
    }

    private func text(_ line: AuditLine) -> String {
        [line.ts, AuditRecord.typeKey(line.type).map { model.tr($0) } ?? line.type, AuditRecord.outcomeKey(line.outcome).map { model.tr($0) } ?? line.outcome,
         line.username ?? "", line.robotId.map { model.tr("auditRobotLabel", ["robot": String($0)]) } ?? ""].filter { !$0.isEmpty }.joined(separator: " \u{00b7} ")
    }

    var body: some View {
        SheetFrame(model.tr("auditTitle")) {
            Text(model.tr("auditIntro")).font(.system(size: 13)).foregroundColor(Theme.muted)
            HStack {
                Picker("", selection: $limit) {
                    ForEach(AuditRecord.limits, id: \.self) { Text(model.tr("auditLinesCount", ["count": String($0)])).tag($0) }
                }
                .pickerStyle(.menu)
                Picker("", selection: $type) {
                    Text(model.tr("noticesFilterAll")).tag("")
                    ForEach(AuditRecord.types, id: \.self) { Text(AuditRecord.typeKey($0).map { model.tr($0) } ?? $0).tag($0) }
                }
                .pickerStyle(.menu)
                Spacer(minLength: 0)
            }
            .onChange(of: limit) { _ in Task { await load(verify: false) } }
            .onChange(of: type) { _ in Task { await load(verify: false) } }
            ReadingState(loading: loading, failure: failure) { Task { await load(verify: false) } }
            if let read {
                if read.lockedOff || !read.enabled {
                    Panel(tint: Theme.amber) { Text(model.tr(read.lockedOff ? "auditLockedOff" : "auditSwitchedOff")).font(.system(size: 13)) }
                } else if read.lines.isEmpty {
                    Text(model.tr("auditEmpty")).font(.system(size: 13)).foregroundColor(Theme.muted)
                } else {
                    HStack {
                        Button(model.tr("auditVerify")) { Task { await load(verify: true) } }.buttonStyle(PrimaryButtonStyle())
                        ShareLink(item: AuditRecord.shareText(read.lines)) { Text(model.tr("auditShare")).font(.system(size: 14, weight: .bold)).frame(maxWidth: .infinity, minHeight: 46) }
                            .buttonStyle(.bordered)
                    }
                    verdict(read)
                    Panel {
                        ForEach(Array(read.lines.reversed()), id: \.seq) { line in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("#\(line.seq)  " + text(line)).font(.system(size: 12, weight: .semibold))
                                if !line.detail.isEmpty { Text(line.detail).font(.system(size: 11)).foregroundColor(Theme.muted) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
        .task { await load(verify: false) }
    }

    @ViewBuilder
    private func verdict(_ read: AuditRead) -> some View {
        if let server = read.verification {
            Text(server.ok ? model.tr("auditServerOk", ["count": String(server.entries)])
                 : model.tr("auditServerBroken", ["seq": server.brokenAtSeq.map(String.init) ?? "?", "reason": server.reason ?? "?"]))
                .font(.system(size: 13)).foregroundColor(server.ok ? Theme.ok : Theme.alert)
        }
        if let chain {
            if chain.ok {
                Text(model.tr("auditLocalOk", ["count": String(chain.checked), "links": String(chain.links), "gaps": String(chain.gaps)])).font(.system(size: 13)).foregroundColor(Theme.ok)
            } else {
                Text(model.tr(chain.reason == "link" ? "auditLocalBrokenLink" : "auditLocalBrokenChanged", ["seq": chain.brokenAtSeq.map(String.init) ?? "?"]))
                    .font(.system(size: 13)).foregroundColor(Theme.alert)
            }
        }
    }
}

// MARK: - Who connects

struct ConnectionsSheet: View {
    @EnvironmentObject var model: AppModel
    @State private var clients: [ConnectionClient]?
    @State private var events: [ConnectionEvent]?
    @State private var failure: String?
    @State private var loading = true

    private func load() async {
        guard let client = model.controller.adminClient else { return }
        loading = true
        failure = nil
        do {
            clients = try await client.connectionClients()
            events = try await client.connectionEvents()
        } catch {
            failure = problemOf(error, model).textKey("connections", hasForbidden: false)
        }
        loading = false
    }

    private func ago(_ date: Date) -> String {
        let value = ConnectionHistory.ago(date, now: Date())
        return model.tr(value.key, ["count": String(value.count)])
    }

    private func kind(_ kind: String) -> String { ConnectionHistory.kindKey(kind).map { model.tr($0) } ?? kind }

    var body: some View {
        SheetFrame(model.tr("connectionsTitle")) {
            Text(model.tr("connectionsIntro")).font(.system(size: 13)).foregroundColor(Theme.muted)
            ReadingState(loading: loading, failure: failure) { Task { await load() } }
            if let clients {
                Text(model.tr("connectionsClients")).font(.system(size: 15, weight: .bold))
                if clients.isEmpty { Text(model.tr("connectionsNoneClients")).font(.system(size: 13)).foregroundColor(Theme.muted) }
                ForEach(clients, id: \.id) { entry in
                    Panel {
                        Text([kind(entry.kind), entry.appVersion.map { "v\($0)" }].compactMap { $0 }.joined(separator: " ")).font(.system(size: 14, weight: .semibold))
                        Text(entry.user ?? model.tr("connectionsNoUser")).font(.system(size: 12)).foregroundColor(Theme.muted)
                        Text(ago(entry.lastSeen)).font(.system(size: 12)).foregroundColor(Theme.muted)
                        Text(model.tr("connectionsSessions", ["count": String(entry.activeSessions)])).font(.system(size: 12))
                        Text(model.tr("connectionsLogins", ["ok": String(entry.loginsOk), "refused": String(entry.loginsFailed)])).font(.system(size: 12))
                        if let origin = entry.origin { Text(model.tr(origin == "local" ? "connectionsOriginLocal" : "connectionsOriginRemote")).font(.system(size: 12)).foregroundColor(Theme.muted) }
                        if entry.twoFactor == true { Text(model.tr("connectionsTwoFactor")).font(.system(size: 12)).foregroundColor(Theme.ok) }
                        if let ip = entry.ip { Text(ip).font(.system(size: 12)).foregroundColor(Theme.muted) }
                    }
                }
            }
            if let events {
                Text(model.tr("connectionsEvents")).font(.system(size: 15, weight: .bold))
                if events.isEmpty { Text(model.tr("connectionsNoneEvents")).font(.system(size: 13)).foregroundColor(Theme.muted) }
                ForEach(events, id: \.id) { entry in
                    HStack(alignment: .top, spacing: 8) {
                        StatusDot(color: entry.isFailure ? Theme.amber : Theme.ok).padding(.top, 4)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.tr(ConnectionHistory.actionKey(entry.action))).font(.system(size: 13, weight: .semibold))
                            Text([kind(entry.kind), entry.user ?? "", ago(entry.at)].filter { !$0.isEmpty }.joined(separator: " \u{00b7} ")).font(.system(size: 12)).foregroundColor(Theme.muted)
                        }
                    }
                }
            }
        }
        .task { await load() }
    }
}

// MARK: - Ecosystem

struct EcosystemSheet: View {
    @EnvironmentObject var model: AppModel
    @State private var status: EcosystemStatus?
    @State private var failure: String?
    @State private var loading = true
    @State private var lastRead: Date?

    private func load() async {
        guard let client = model.controller.adminClient, !loading || status == nil else { return }
        if let lastRead, Date().timeIntervalSince(lastRead) < EcosystemStatus.refreshMinSeconds { return }
        lastRead = Date()
        loading = true
        failure = nil
        do { status = try await client.ecosystemStatus() } catch {
            status = nil
            failure = problemOf(error, model).textKey("serverOptions", hasForbidden: true)
        }
        loading = false
    }

    private func maturity(_ value: String?) -> (String, Color) {
        switch value {
        case "established": return (model.tr("maturityEstablished"), Theme.ok)
        case "functional": return (model.tr("maturityFunctional"), Theme.amber)
        default: return (value ?? "\u{2014}", Theme.muted)
        }
    }

    var body: some View {
        SheetFrame(model.tr("commonEcosystem")) {
            Button(model.tr("commonRefresh")) { Task { await load() } }.buttonStyle(PrimaryButtonStyle(secondary: true)).disabled(loading)
            ReadingState(loading: loading, failure: failure) { Task { await load() } }
            if let status {
                if !status.available {
                    Text(model.tr("ecosystemUnavailable")).font(.system(size: 13)).foregroundColor(Theme.muted)
                } else {
                    ForEach(status.byFamily, id: \.family) { group in
                        Text(group.family).font(.system(size: 13, weight: .black)).foregroundColor(Theme.muted)
                        ForEach(group.projects, id: \.name) { project in
                            Panel {
                                HStack {
                                    Text(project.name).font(.system(size: 14, weight: .semibold))
                                    if let port = project.servicePort {
                                        StatusDot(color: project.live == true ? Theme.ok : Theme.alert)
                                        Text(":\(port)").font(.system(size: 11)).foregroundColor(Theme.muted)
                                    }
                                    Spacer(minLength: 0)
                                    let badge = maturity(project.maturity)
                                    Text(badge.0.uppercased()).font(.system(size: 10, weight: .bold)).foregroundColor(badge.1)
                                }
                                if !project.detail.isEmpty { Text(project.detail).font(.system(size: 12)).foregroundColor(Theme.muted) }
                            }
                        }
                    }
                }
            }
        }
        .task { await load() }
    }
}

// MARK: - Assistant

struct AssistantSheet: View {
    @EnvironmentObject var model: AppModel
    @State private var text = ""
    @State private var reply: AssistantReply?
    @State private var busy = false
    @State private var failed = false
    @State private var listening = false
    @State private var note: String?

    private func send() {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, let client = model.controller.adminClient, !busy else { return }
        busy = true
        failed = false
        let locale = Translator.resolve(chosen: model.controller.chosenLanguage, preferred: Locale.preferredLanguages)
        Task {
            do {
                reply = try await client.voiceTurn(typed, locale: locale, requestId: "ios-\(Int(Date().timeIntervalSince1970 * 1000))")
                text = ""
            } catch {
                failed = true
                reply = nil
                _ = problemOf(error, model)
            }
            busy = false
        }
    }

    private func dictate() {
        if listening {
            model.dictation.stop()
            return
        }
        listening = true
        note = nil
        let language = Translator.resolve(chosen: model.controller.chosenLanguage, preferred: Locale.preferredLanguages)
        Task {
            let outcome = await model.dictation.listen(language: language, allowOnline: model.controller.dictationOnline)
            listening = false
            switch outcome {
            case .text(let heard):
                text = heard
                note = "dictationReview"
            case .denied: note = "dictationDenied"
            case .unavailable: note = "dictationUnavailable"
            case .needsOnline: note = "dictationNeedsOnline"
            case .empty: note = "dictationEmpty"
            case .failed: note = "dictationFailed"
            }
        }
    }

    var body: some View {
        SheetFrame(model.tr("voiceAssistantTitle")) {
            Text(model.tr("voiceAssistantHint")).font(.system(size: 13)).foregroundColor(Theme.muted)
            HStack(spacing: 8) {
                TextField(model.tr("voiceAssistantInputLabel"), text: $text, axis: .vertical)
                    .lineLimit(1...3)
                    .disabled(busy)
                    .hydraField()
                    .accessibilityIdentifier("assistant-input")
                if model.controller.dictationEnabled {
                    Button { dictate() } label: {
                        Image(systemName: listening ? "stop.circle" : "mic").font(.system(size: 22)).frame(width: 46, height: 46)
                    }
                    .disabled(busy)
                    .accessibilityLabel(model.tr(listening ? "dictationStop" : "dictationMic"))
                    .accessibilityIdentifier("assistant-dictate")
                }
            }
            if listening { Text(model.tr("dictationListening")).font(.system(size: 13)).foregroundColor(Theme.muted) }
            if let note { Text(model.tr(note)).font(.system(size: 12)).foregroundColor(Theme.muted) }
            Button(model.tr("commonSend")) { send() }.buttonStyle(PrimaryButtonStyle()).disabled(busy || text.trimmingCharacters(in: .whitespaces).isEmpty)
            if busy { ProgressView() }
            if failed { Text(model.tr("errNoAnswer")).font(.system(size: 13)).foregroundColor(Theme.alert) }
            if let reply {
                Panel {
                    Text(reply.text).font(.system(size: 14))
                    if reply.requiresConfirmation {
                        Text(model.tr("voiceAssistantRequiresConfirmation")).font(.system(size: 12)).foregroundColor(Theme.amber)
                    }
                }
            }
        }
        .onDisappear { model.dictation.stop() }
    }
}

// MARK: - Check of the connection

struct DiagnosticsSheet: View {
    @EnvironmentObject var model: AppModel
    @State private var found: ConnectionDiagnosis?
    @State private var running = false
    @State private var copied = false

    private func run() {
        guard !running else { return }
        running = true
        copied = false
        Task {
            found = await model.controller.diagnoseConnection()
            running = false
        }
    }

    private var report: String { found?.report { model.tr($0, $1) } ?? "" }

    var body: some View {
        SheetFrame(model.tr("diagTitle")) {
            Text(model.tr("diagIntro")).font(.system(size: 13)).foregroundColor(Theme.muted)
            if !model.controller.signedIn { Text(model.tr("diagNoServer")).font(.system(size: 13)).foregroundColor(Theme.amber) }
            Button(model.tr("diagRun"), action: run).buttonStyle(PrimaryButtonStyle()).disabled(running || !model.controller.signedIn)
            if running {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(model.tr("diagMeasuring")).font(.system(size: 13)).foregroundColor(Theme.muted)
                }
            }
            if found != nil {
                Panel {
                    Text(report).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                }
                Button(copied ? model.tr("diagCopied") : model.tr("diagCopy")) {
                    UIPasteboard.general.setItems([["public.utf8-plain-text": report]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                    copied = true
                }
                .buttonStyle(PrimaryButtonStyle(secondary: true))
            }
        }
        .task { if model.controller.signedIn { run() } }
    }
}

// MARK: - Log of the session

struct LogSheet: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        SheetFrame(model.tr("telemetryTabLogs")) {
            let lines = model.controller.telemetry
            if lines.isEmpty {
                Text(model.tr("telemetryEmpty")).font(.system(size: 13)).foregroundColor(Theme.muted)
            } else {
                Panel {
                    ForEach(Array(lines.reversed().enumerated()), id: \.offset) { _, line in
                        Text("\(model.time(line.at))  \(line.text)").font(.system(size: 12, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Button(model.tr("telemetryClearTooltip")) { model.controller.clearTelemetry() }.buttonStyle(PrimaryButtonStyle(secondary: true))
            }
        }
    }
}

// MARK: - Bluetooth

struct BleSheet: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var phone = PhoneBle()
    @State private var client: HydraBleClient?
    @State private var status = BleStatus.disconnected
    @State private var error: BleError?
    @State private var robots: [RobotInfo] = []
    @State private var connectedTo: String?

    private func connect(_ id: String) {
        client?.disconnect()
        let made = HydraBleClient(connector: phone, deviceId: id)
        made.onStatus = { status = $0 }
        made.onError = { error = $0 }
        made.onSettings = { text in
            if let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] { robots = CellState(json).robots }
        }
        client = made
        error = nil
        connectedTo = id
        made.connect()
    }

    private func disconnect() {
        client?.disconnect()
        client = nil
        robots = []
        connectedTo = nil
    }

    private func failure(_ value: BleError) -> String {
        let text = model.tr(value.kind.textKey)
        return value.status.map { model.tr("bleErrorWithStatus", ["text": text, "code": String($0)]) } ?? text
    }

    var body: some View {
        SheetFrame(model.tr("bleTitle")) {
            Text(model.tr("bleIntro")).font(.system(size: 13)).foregroundColor(Theme.muted)
            if let problem = phone.problem ?? error { Panel(tint: Theme.amber) { Text(failure(problem)).font(.system(size: 13)) } }
            if status == .connected || status == .connecting {
                HStack(spacing: 10) {
                    if status == .connecting { ProgressView() }
                    Text(model.tr(status == .connected ? "statusOnline" : "statusConnecting", ["server": phone.found.first { $0.id == connectedTo }?.name ?? ""])).font(.system(size: 13))
                }
                Button(model.tr("bleDisconnect"), action: disconnect).buttonStyle(PrimaryButtonStyle(secondary: true))
                ForEach(robots) { robot in
                    Panel {
                        Text(robot.name).font(.system(size: 14, weight: .semibold))
                        Text(model.tr(robot.online ? "statusOnline" : "statusUnreachable", ["server": ""])).font(.system(size: 12)).foregroundColor(Theme.muted)
                    }
                }
            } else {
                if phone.scanning { ProgressView() }
                ForEach(phone.found) { device in
                    MenuRow(symbol: "antenna.radiowaves.left.and.right", title: device.name, subtitle: "\(device.rssi) dBm") { connect(device.id) }
                }
                Button(model.tr("commonRetry")) { phone.startScan() }.buttonStyle(PrimaryButtonStyle(secondary: true))
            }
        }
        .onAppear { phone.startScan() }
        .onDisappear {
            phone.stopScan()
            disconnect()
        }
    }
}

// MARK: - Switches of the account

/// The strict lock of the saved session and the dictation of the assistant. Both start off.
struct AccountSettings: View {
    @EnvironmentObject var model: AppModel

    private var controller: HydraController { model.controller }

    private func toggle(_ title: String, _ hint: String, _ value: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { value }, set: set)) {
            VStack(alignment: .leading) {
                Text(model.tr(title)).font(.system(size: 14, weight: .semibold))
                Text(model.tr(hint)).font(.system(size: 12)).foregroundColor(Theme.muted)
            }
        }
    }

    var body: some View {
        Panel {
            if controller.biometricAvailable {
                toggle("settingsStrongBiometric", "settingsStrongBiometricSubtitle", controller.strictBiometric) { on in
                    Task { await controller.setStrictBiometric(on, reason: model.tr("biometricReason")) }
                }
                .accessibilityIdentifier("switch-strict-biometric")
            }
            toggle("dictationTitle", "dictationSubtitle", controller.dictationEnabled) { controller.dictationEnabled = $0 }
                .accessibilityIdentifier("switch-dictation")
            if controller.dictationEnabled {
                toggle("dictationOnlineTitle", "dictationOnlineSubtitle", controller.dictationOnline) { controller.dictationOnline = $0 }
                    .accessibilityIdentifier("switch-dictation-online")
            }
        }
    }
}
