import SwiftUI

@main
struct SleepGuardApp: App {
    @State private var model = AppModel(env: AppEnvironment.make(arguments: ProcessInfo.processInfo.arguments))

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
        }
    }
}
