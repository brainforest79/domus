import SwiftUI
import SwiftData

@main struct MyApp: App {
    @FocusedValue(\.focusSearch) private var focusSearch
    @FocusedValue(\.scanCommand) private var scanCommand

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(for: [Book.self, Series.self, Author.self, SmartCollection.self, Shelf.self, VinylRecord.self, VinylSmartCollection.self])
        .commands {
            // Scans a book in the book library and a record in the vinyl library (⇧⌘N).
            CommandGroup(after: .newItem) {
                Button(scanCommand?.title ?? "Scan Book…") { scanCommand?.perform() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(scanCommand == nil)
            }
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
