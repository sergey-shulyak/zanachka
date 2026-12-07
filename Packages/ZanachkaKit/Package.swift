// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ZanachkaKit",
    defaultLocalization: "en",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [
        .library(name: "AppFeature", targets: ["AppFeature"]),
        .library(name: "Domain", targets: ["Domain"]),
        .library(name: "MonoAPI", targets: ["MonoAPI"]),
        .library(name: "Store", targets: ["Store"]),
        .library(name: "BankSync", targets: ["BankSync"]),
        .library(name: "DesignSystem", targets: ["DesignSystem"]),
        .library(name: "MonthFeature", targets: ["MonthFeature"]),
        .library(name: "UpcomingFeature", targets: ["UpcomingFeature"]),
        .library(name: "SavingsFeature", targets: ["SavingsFeature"]),
        .library(name: "Rates", targets: ["Rates"]),
        .library(name: "SearchFeature", targets: ["SearchFeature"]),
        .library(name: "OnboardingFeature", targets: ["OnboardingFeature"]),
        .library(name: "SettingsFeature", targets: ["SettingsFeature"]),
        .library(name: "SyncActivity", targets: ["SyncActivity"]),
        .library(name: "HomeWidgets", targets: ["HomeWidgets"]),
        .library(name: "TaxesFeature", targets: ["TaxesFeature"]),
        // Linked only by the internal TestFlight target.
        .library(name: "ImportFeature", targets: ["ImportFeature"]),
    ],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/sqlite-data", exact: "1.13.0")
    ],
    targets: [
        .target(
            name: "AppFeature",
            dependencies: [
                "MonthFeature", "UpcomingFeature", "SavingsFeature", "SearchFeature", "OnboardingFeature", "SettingsFeature",
                "Rates", "Store", "BankSync", "MonoAPI", "SyncActivity", "Intelligence", "HomeWidgets",
                .product(name: "SQLiteData", package: "sqlite-data"),
            ]),
        .target(name: "Domain"),
        .target(name: "MonoAPI"),
        .target(name: "Store", dependencies: ["Domain", .product(name: "SQLiteData", package: "sqlite-data")]),
        .target(name: "BankSync", dependencies: ["Domain", "MonoAPI", "Store"]),
        .target(name: "DesignSystem", dependencies: ["Domain"]),
        .target(name: "Intelligence", dependencies: ["Domain"]),
        .target(name: "MonthFeature", dependencies: ["DesignSystem", "Domain", "Intelligence", "Store"]),
        .target(name: "UpcomingFeature", dependencies: ["DesignSystem", "Domain", "Store", "TaxesFeature"]),
        .target(name: "TaxesFeature", dependencies: ["DesignSystem", "Domain", "Rates", "Store"]),
        .target(name: "SavingsFeature", dependencies: ["DesignSystem", "Domain", "Store"]),
        .target(name: "Rates", dependencies: ["Domain", "Store"]),
        .target(name: "SyncActivity", dependencies: ["DesignSystem"]),
        .target(name: "HomeWidgets", dependencies: ["DesignSystem", "Domain"]),
        .target(name: "SearchFeature", dependencies: ["DesignSystem", "Domain", "MonthFeature", "Store"]),
        .target(name: "OnboardingFeature", dependencies: ["DesignSystem", "Domain", "Intelligence", "MonoAPI", "MonthFeature", "Store"]),
        .target(name: "SettingsFeature", dependencies: ["DesignSystem", "HomeWidgets", "Intelligence", "MonoAPI", "OnboardingFeature", "Store", "TaxesFeature"]),
        .target(name: "ImportFeature", dependencies: ["DesignSystem", "Store", .product(name: "SQLiteData", package: "sqlite-data")]),
        .testTarget(name: "ImportFeatureTests", dependencies: ["ImportFeature", "Store"]),
        .testTarget(name: "RatesTests", dependencies: ["Rates"]),
        .testTarget(name: "MonthFeatureTests", dependencies: ["MonthFeature", "Intelligence"]),
        .testTarget(name: "DomainTests", dependencies: ["Domain"]),
        .testTarget(name: "MonoAPITests", dependencies: ["MonoAPI"]),
        .testTarget(name: "StoreTests", dependencies: ["Store"]),
        .testTarget(name: "BankSyncTests", dependencies: ["BankSync"]),
        .testTarget(name: "AppFeatureTests", dependencies: ["AppFeature", "HomeWidgets", "Store", "Domain"]),
        .testTarget(name: "DesignSystemTests", dependencies: ["DesignSystem"]),
        .testTarget(name: "SyncActivityTests", dependencies: ["SyncActivity"]),
        .testTarget(name: "IntelligenceTests", dependencies: ["Intelligence", "Domain"]),
    ],
    swiftLanguageModes: [.v6]
)
