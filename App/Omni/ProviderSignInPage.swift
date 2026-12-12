// [omni-provider-sign-in] Settings › Providers in Omni: sign the agent in to a model provider with the provider's own
// login, not a pasted API key (owner 2026-12-11). The agent runs the login (`POST /api/providers/oauth/{id}/start`);
// this page shows the page to open and the code the agent was given, and asks the agent every few seconds until it
// says it is signed in (`GET .../poll/{session}`). Only providers the agent can sign in to by itself are listed
// (`ProviderSignIn.offered`). Staff also get the full Providers page (API keys, custom endpoints) under it.

import SwiftUI
import UIKit

@MainActor @Observable
final class ProviderSignInModel {
    var rows: [OAuthProviderRow] = []
    var loaded = false
    var loadError: String?
    /// The provider being signed in to, and where that stands.
    var active: String?
    var phase: ProviderSignIn.Phase = .idle
    var pasted = ""
    var submitting = false
    var failure: String?
    @ObservationIgnored private var sessionId: String?
    @ObservationIgnored private var poller: Task<Void, Never>?
    @ObservationIgnored let api: GatewaySettingsAPI?
    @ObservationIgnored let readOnly: Bool

    init(router: SettingsRouter) {
        api = router.gatewaySettings?.settingsAPI
        readOnly = router.gatewaySettings?.isReadOnlyGateway ?? false
    }

    var offered: [OAuthProviderRow] { ProviderSignIn.offered(rows) }

    func load() async {
        guard let api else {
            loadError = "Connect to your agent to sign it in to a model provider."
            return
        }
        do {
            rows = try await api.oauthProviders()
            loaded = true
            loadError = nil
        } catch {
            AppLog.note("settings", "provider sign-ins load failed: \(type(of: error))")
            loadError = SettingsErrorText.load(error)
        }
    }

    func start(_ row: OAuthProviderRow) {
        guard let api, !readOnly else { return }
        cancel()
        active = row.id
        phase = .starting
        pasted = ""
        AppLog.note("settings", "provider sign-in: start \(row.id)")
        let id = row.id
        poller = Task { [weak self] in
            do {
                let started = try await api.startOAuthLogin(id)
                guard let self, !Task.isCancelled else { return }
                self.sessionId = started.sessionId
                self.phase = ProviderSignIn.phase(started: started)
                while !Task.isCancelled, self.phase.isWaiting {
                    try? await Task.sleep(for: .seconds(ProviderSignIn.pollInterval))
                    guard !Task.isCancelled, self.phase.isWaiting else { break }
                    if let polled = try? await api.pollOAuthLogin(id, sessionId: started.sessionId),
                       let next = ProviderSignIn.phase(polled: polled) {
                        self.finish(next)
                    }
                }
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.phase = .failed(SettingsErrorText.save(error))
            }
        }
    }

    func submitPasted() {
        guard let api, let id = active, let sessionId, !submitting else { return }
        let code = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { return }
        submitting = true
        Task {
            defer { submitting = false }
            do {
                let answer = try await api.submitOAuthCode(id, sessionId: sessionId, code: code)
                if let next = ProviderSignIn.phase(polled: answer) { finish(next) }
            } catch {
                phase = .failed(SettingsErrorText.save(error))
            }
        }
    }

    private func finish(_ next: ProviderSignIn.Phase) {
        phase = next
        sessionId = nil
        if next == .signedIn {
            Haptics.play(.success)
            AppLog.note("settings", "provider sign-in: signed in")
            Task { await load() }
        } else {
            Haptics.play(.error)
        }
    }

    /// Stops a sign-in under way (the page closing, or another provider's button).
    func cancel() {
        poller?.cancel()
        poller = nil
        if let sessionId, let api, phase.isWaiting || phase == .starting {
            Task { await api.cancelOAuthLogin(sessionId: sessionId) }
        }
        sessionId = nil
        phase = .idle
        active = nil
    }

    func signOut(_ row: OAuthProviderRow) {
        guard let api, !readOnly, row.canSignOut else { return }
        Task {
            do {
                _ = try await api.signOutOAuthProvider(row.id)
                await load()
            } catch {
                failure = SettingsErrorText.save(error)
            }
        }
    }
}

struct ProviderSignInPage: View {
    let router: SettingsRouter
    @State private var model: ProviderSignInModel

    init(router: SettingsRouter) {
        self.router = router
        _model = State(initialValue: ProviderSignInModel(router: router))
    }

    var body: some View {
        List { Group {
            if let failure = model.failure {
                Section {
                    Text(failure).font(Font.hq(.footnote)).foregroundStyle(Color(uiColor: .systemRed))
                }
            }
            if !model.loaded, let error = model.loadError {
                LoadFailureSection(title: "Couldn’t Load Provider Sign-Ins", text: error) { Task { await model.load() } }
            } else if !model.loaded {
                LoadingSection()
            } else if model.offered.isEmpty {
                Section {
                    Text("Your agent has no provider to sign in to from here. Omni sets up your agent’s models; ask your Omni contact to add one.")
                        .foregroundStyle(Color.hqLabel2)
                        .fixedSize(horizontal: false, vertical: true)
                        .hqRowPadding(4)
                        .accessibilityIdentifier("provider-sign-in.empty")
                }
            } else {
                Section {
                    ForEach(model.offered) { row in providerRow(row) }
                } header: { HQSectionLabel {
                    Text("Model Providers")
                } } footer: { HQSectionFooter {
                    Text("Your agent signs in with the provider’s own login page. Your password goes only to the provider.")
                } }
                if let id = model.active, let row = model.rows.first(where: { $0.id == id }) {
                    progressSection(row)
                }
            }
            if OmniEdition.allowsProviderAPIKeys {
                Section {
                    NavRow(title: "All Providers & API Keys", systemImage: "key") {
                        router.push("Providers", ProvidersPageView(router: router))
                    }
                    .accessibilityIdentifier("provider-sign-in.all-providers")
                } footer: { HQSectionFooter {
                    Text("Staff only: API keys, custom endpoints and every provider the agent knows.")
                } }
            }
        }.hqMacSettingsRowInsets() }
        .settingsList().hqMacSettingsRows()
        .task { if !model.loaded { await model.load() } }
        .onDisappear { model.cancel() }
        .accessibilityIdentifier("provider-sign-in.page")
    }

    private func providerRow(_ row: OAuthProviderRow) -> some View {
        HStack(spacing: dp(12)) {
            VStack(alignment: .leading, spacing: dp(2)) {
                Text(ProviderSignIn.shortName(row)).foregroundStyle(Color.hqLabel)
                Text(row.connected ? (row.detail ?? "Signed in") : "Not signed in")
                    .font(Font.hqDetail)
                    .foregroundStyle(Color.hqDetail)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if row.connected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.hqTint)
                    .accessibilityLabel("Signed in")
            } else if !model.readOnly {
                Button(ProviderSignIn.buttonTitle(row)) { model.start(row) }
                    .buttonStyle(.borderless)
                    .disabled(model.active == row.id && model.phase != .idle)
                    .accessibilityIdentifier("provider-sign-in.start.\(row.id)")
            }
        }
        .hqRowPadding(4)
        .contextMenu {
            if !model.readOnly {
                Button(row.connected ? "Sign In Again" : ProviderSignIn.buttonTitle(row), systemImage: "person.crop.circle.badge.checkmark") {
                    model.start(row)
                }
                if row.canSignOut {
                    Button(row.effectiveSignOutLabel, systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                        model.signOut(row)
                    }
                }
            }
        }
        .accessibilityIdentifier("provider-sign-in.row.\(row.id)")
    }

    @ViewBuilder private func progressSection(_ row: OAuthProviderRow) -> some View {
        Section {
            switch model.phase {
            case .idle:
                EmptyView()
            case .starting:
                HStack(spacing: dp(10)) {
                    ProgressView().controlSize(.small)
                    Text("Asking your agent for a sign-in page…").foregroundStyle(Color.hqLabel2)
                }
                .hqRowPadding(4)
            case .waiting(let url, let code, let paste):
                if let code {
                    VStack(alignment: .leading, spacing: dp(6)) {
                        Text("Enter this code on the sign-in page").font(Font.hq(.footnote)).foregroundStyle(Color.hqLabel2)
                        Text(code)
                            .font(Font.hqMono(.title2))
                            .foregroundStyle(Color.hqLabel)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("provider-sign-in.code")
                    }
                    .hqRowPadding(4)
                    Button("Copy Code", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = code
                        Haptics.play(.selection)
                    }
                    .accessibilityIdentifier("provider-sign-in.copy-code")
                }
                if let url {
                    Button {
                        if let code { UIPasteboard.general.string = code }
                        UIApplication.shared.open(url)
                    } label: {
                        Label("Open Sign-In Page", systemImage: "safari")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, dp(6))
                    }
                    .hqProminentButtonStyle()
                    .accessibilityIdentifier("provider-sign-in.open")
                }
                if paste {
                    TextField("Paste the code or address the page gives you", text: $model.pasted)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(Font.hqMono(.body))
                        .accessibilityIdentifier("provider-sign-in.paste")
                    Button(model.submitting ? "Finishing…" : "Finish Sign-In") { model.submitPasted() }
                        .disabled(model.submitting || model.pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("provider-sign-in.submit")
                }
                HStack(spacing: dp(10)) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for you to finish signing in…").foregroundStyle(Color.hqLabel2)
                }
                .hqRowPadding(4)
                Button("Cancel", role: .cancel) { model.cancel() }
                    .accessibilityIdentifier("provider-sign-in.cancel")
            case .signedIn:
                Label("Signed in to \(ProviderSignIn.shortName(row))", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.hqLabel)
                    .hqRowPadding(4)
                    .accessibilityIdentifier("provider-sign-in.done")
            case .failed(let words):
                Text(words)
                    .font(Font.hq(.footnote))
                    .foregroundStyle(Color(uiColor: .systemRed))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("provider-sign-in.error")
                Button("Try Again") { model.start(row) }
                    .accessibilityIdentifier("provider-sign-in.retry")
            }
        } header: { HQSectionLabel {
            Text(ProviderSignIn.buttonTitle(row))
        } }
    }
}
