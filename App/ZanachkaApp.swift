import AppFeature
import SwiftUI
#if INTERNAL_IMPORT
    import ImportFeature
#endif

@main
struct ZanachkaApp: App {
    init() { NotificationLinks.install() }

    var body: some Scene {
        WindowGroup {
            #if INTERNAL_IMPORT
                RootView { AnyView(ImportSection(store: $0)) }
            #else
                RootView()
            #endif
        }
    }
}
