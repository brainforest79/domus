import SwiftUI

/// The app's Settings window.
struct SettingsView: View {
    var body: some View {
        TabView {
            LookupSettingsView()
                .tabItem { Label("Lookup", systemImage: "magnifyingglass") }
        }
        .frame(width: 480)
    }
}

/// Where the Discogs token for vinyl lookups is entered. It is kept in the Keychain.
struct LookupSettingsView: View {
    @State private var token = ""
    @State private var savedToken = ""
    @State private var statusMessage: String?

    var body: some View {
        Form {
            Section {
                SecureField("Discogs token", text: $token)
                    .onSubmit(save)
                HStack {
                    Button("Save", action: save).disabled(token == savedToken)
                    Button("Remove", role: .destructive) { token = ""; save() }.disabled(savedToken.isEmpty)
                    if let statusMessage { Text(statusMessage).foregroundStyle(.secondary) }
                }
                Link("Create a personal access token on Discogs",
                     destination: URL(string: "https://www.discogs.com/settings/developers")!)
            } header: {
                Text("Vinyl lookup")
            } footer: {
                Text("Discogs only answers lookups that carry a token. Without one, Look Up uses MusicBrainz alone.")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            savedToken = Keychain.string(for: DiscogsSource.tokenAccount) ?? ""
            token = savedToken
        }
    }

    private func save() {
        let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if Keychain.set(value, for: DiscogsSource.tokenAccount) {
            savedToken = value
            token = value
            statusMessage = value.isEmpty ? "Token removed." : "Saved."
        } else {
            statusMessage = "The token couldn't be saved to the Keychain."
        }
    }
}
