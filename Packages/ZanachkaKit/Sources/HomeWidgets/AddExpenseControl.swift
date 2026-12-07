#if os(iOS)
    import DesignSystem
    import SwiftUI
    import WidgetKit

    /// Control Center "Add expense": opens the app; the entry sheet waits for Face ID there.
    public struct AddExpenseControl: ControlWidget {
        public init() {}

        public var body: some ControlWidgetConfiguration {
            StaticControlConfiguration(kind: "dev.void-echo.zanachka.addExpense") {
                ControlWidgetButton(action: AddExpenseIntent()) {
                    Label {
                        Text("control.addExpense", bundle: .module)
                    } icon: {
                        Image(systemName: "plus.circle")
                    }
                }
            }
            .displayName(LocalizedStringResource("control.addExpense", bundle: .atURL(Bundle.module.bundleURL)))
        }
    }
#endif
