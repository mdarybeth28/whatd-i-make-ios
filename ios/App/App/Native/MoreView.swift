import SwiftUI
import UIKit

/// More: everything that isn't a main tab — Tasks and the
/// Scoreboard, Etsy (status + sync), the Shortcut share key,
/// and the account itself. Same doors as the website's app
/// page, grouped the way the phone wants them.
struct MoreView: View {
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var store: TrackerStore
    @State private var shareKey: String?
    @State private var keyCopied = false
    @State private var showDeleteAccount = false

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    TasksView()
                } label: {
                    Label("Tasks", systemImage: "checklist")
                }
                NavigationLink {
                    ScoreboardView()
                } label: {
                    Label("Scoreboard", systemImage: "trophy")
                }
            }

            etsySection
            shareSection
            accountSection
        }
        .navigationTitle("More")
        .sheet(isPresented: $showDeleteAccount) {
            DeleteAccountView()
        }
        .task {
            await store.loadEtsyStatus()
            if shareKey == nil {
                shareKey = await store.loadShareKey()
            }
        }
    }

    // MARK: - Etsy

    private var etsySection: some View {
        Section(header: Text("Etsy")) {
            if store.etsyConnected {
                LabeledContent("Status", value: "Connected")
                if let shop = store.etsyShopId, !shop.isEmpty {
                    LabeledContent("Shop", value: shop)
                }
                Button("Sync Etsy products") {
                    Task { await store.etsySyncProducts() }
                }
                Button("Sync Etsy sales") {
                    Task { await store.etsySyncSales() }
                }
            } else {
                LabeledContent("Status", value: "Not connected")
                Text("Connecting Etsy starts on the website — it takes you to Etsy's own sign-in and back. Once it's connected there, this page shows it and the sync buttons work here too.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Link("Connect Etsy on whatdimake.com", destination: URL(string: "https://whatdimake.com/oauth/etsy")!)
            }
            if let message = store.etsyMessage {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Shortcut share key

    private var shareSection: some View {
        Section(header: Text("Phone Shortcut")) {
            if let shareKey {
                Text(shareKey)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                Button(keyCopied ? "Copied!" : "Copy key") {
                    UIPasteboard.general.string = shareKey
                    keyCopied = true
                }
                Text("This key is how your iPhone Shortcut adds products and videos without signing in each time. Treat it like a password — anyone with it can act as you.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text("Your Shortcut key loads with your account.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Account

    private var accountSection: some View {
        Section(header: Text("Your account")) {
            if let email = session.currentEmail {
                LabeledContent("Email", value: email)
            }
            LabeledContent("Access", value: accessSummary)
            if let status = session.subscriptionStatus, !status.isEmpty {
                LabeledContent("Subscription", value: status)
            }
            if session.trialActive {
                if let ends = session.trialEndsAt, !ends.isEmpty {
                    LabeledContent("Free week ends", value: ends)
                } else {
                    LabeledContent("Free week", value: "Running")
                }
            }
            Button(role: .destructive) {
                Task { await session.signOut() }
            } label: {
                Text("Sign out")
            }
            Button(role: .destructive) {
                showDeleteAccount = true
            } label: {
                Text("Delete my account")
            }
        }
    }

    private var accessSummary: String {
        if session.subscriptionStatus == "active" || session.subscriptionStatus == "trialing" {
            return "Subscribed"
        }
        if session.trialActive {
            return "Free week"
        }
        return "Allowed in"
    }
}

/// Delete my account — the in-app door Guideline 5.1.1(v) asks
/// for: an account that can be created in the app can be deleted
/// in the app too, with no email round-trip. Two deliberate steps
/// stand between a tap and gone-forever: re-type the account
/// password (the server checks it against the account before it
/// deletes anything) and type the word DELETE. The server does
/// the deleting (POST /auth/delete-account): it cancels any
/// website (Stripe) subscription, deletes the account and all
/// its data, and ends every session. An Apple subscription is
/// Apple's to cancel — the words below say so plainly, because
/// deleting here does NOT stop Apple's billing. Shown from More
/// (inside the app) and from the paywall (an expired account
/// sits there and must be able to reach this too).
struct DeleteAccountView: View {
    @EnvironmentObject private var session: SessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmWord = ""
    @State private var isDeleting = false
    @State private var errorText: String?
    @State private var done = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("This deletes your What'd I Make? account and everything in it — your products, videos, sales and notes — for good. It cannot be undone.")
                    Text("If you pay on the website, your subscription is cancelled as part of this. If you pay through Apple, deleting here does NOT stop Apple's billing — cancel that in Settings, under your Apple subscriptions, too.")
                        .foregroundStyle(.secondary)
                }
                if done {
                    Section {
                        Text("Your account is deleted. Thank you for giving What'd I Make? a try.")
                    }
                } else {
                    Section(header: Text("First, prove it's you")) {
                        SecureField("Your password", text: $password)
                            .textContentType(.password)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }
                    Section(header: Text("Then type DELETE to confirm")) {
                        TextField("DELETE", text: $confirmWord)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.characters)
                    }
                    if let errorText {
                        Section {
                            Text(errorText)
                                .foregroundStyle(.red)
                        }
                    }
                    Section {
                        Button(role: .destructive) {
                            Task { await deleteAccount() }
                        } label: {
                            HStack {
                                Spacer()
                                if isDeleting { ProgressView() }
                                Text("Delete my account for good")
                                    .fontWeight(.semibold)
                                Spacer()
                            }
                        }
                        .disabled(password.isEmpty || confirmWord != "DELETE" || isDeleting)
                    }
                }
            }
            .navigationTitle("Delete my account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(done ? "Close" : "Cancel") { dismiss() }
                }
            }
        }
    }

    private func deleteAccount() async {
        isDeleting = true
        errorText = nil
        do {
            let response = try await APIClient.shared.post("/auth/delete-account", json: ["password": password, "confirm": confirmWord])
            if response.status == 200 {
                done = true
                // The server already ended every session; this
                // clears the app's cookie stores and routes back
                // to the sign-in door.
                await session.signOut()
            } else {
                errorText = response.serverMessage ?? "That didn't go through. Check your password and try again."
            }
        } catch {
            errorText = "Could not reach the server. Check your connection and try again."
        }
        isDeleting = false
    }
}
