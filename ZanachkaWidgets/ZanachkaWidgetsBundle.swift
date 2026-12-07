import AppIntents
import HomeWidgets
import SwiftUI
import SyncActivity
import WidgetKit

@main
struct ZanachkaWidgetsBundle: WidgetBundle {
    var body: some Widget {
        SyncLiveActivity()
        MonthWidget()
        AddExpenseControl()
    }
}

struct WidgetIntents: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [HomeWidgetsIntents.self] }
}
