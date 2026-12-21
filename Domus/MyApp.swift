import SwiftUI
import SwiftData

@main struct MyApp: App {
    @FocusedValue(\.focusSearch) private var focusSearch

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(for: [Book.self, Series.self, Author.self, SmartCollection.self, Shelf.self, VinylRecord.self, VinylSmartCollection.self])
        .commands {
            // Appears under Edit ▸ Find, and works wherever you are in the app.
            CommandGroup(after: .textEditing) {
                Button("Search Library") { focusSearch?() }
                    .keyboardShortcut("f")
                    .disabled(focusSearch == nil)
            }
        }

        Settings {
            SettingsView()
        }
    }
}
