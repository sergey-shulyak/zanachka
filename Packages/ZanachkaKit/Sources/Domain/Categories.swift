/// Built-in categories, stored as keys; names come from the String Catalog in the app.
public enum BuiltInCategory {
    public static let expense = [
        "rent", "utilities", "groceries", "eatingOut", "transport", "household", "personalCare",
        "shopping", "installments", "clothing", "health", "sport", "entertainment", "hobbies",
        "subscriptions", "pets", "gifts", "charity", "taxes", "other",
    ]
    public static let income = ["salary", "businessIncome", "otherIncome"]

    public static var types: [String: Kind] {
        Dictionary(uniqueKeysWithValues: expense.map { ($0, .expense) } + income.map { ($0, .income) })
    }

    /// The generic merchant-type (MCC) map, lowest priority after corrections and "always" rules.
    public static let merchantMap: [(mcc: [Int], key: String)] = [
        ([4900, 4814, 4816], "utilities"),
        ([5995, 742], "pets"),
        ([5411, 5499, 5462, 5441, 5921], "groceries"),
        ([5812, 5813, 5814], "eatingOut"),
        ([5977, 7230], "personalCare"),
        ([2842], "household"),
        ([5541, 5542, 4121, 4111, 4131, 7523, 7399], "transport"),
        ([5651, 5691, 5699, 5661, 5621, 5611], "clothing"),
        ([5733, 5816, 5945], "hobbies"),
        ([7941, 7997, 7999], "sport"),
        ([7832, 7922], "entertainment"),
        ([8021, 8011, 8062, 8099, 5912], "health"),
        ([5943, 5399, 5732, 5311, 4215], "shopping"),
        ([4899, 5815, 5817, 5818], "subscriptions"),
    ]

    /// Well-known brands by name, checked before the merchant-type map; earlier entries win ("Bolt Food" before "Bolt").
    public static let merchantNames: [(pattern: String, key: String)] = [
        (#"\byoutube\b"#, "subscriptions"),
        (#"\bnetflix\b"#, "subscriptions"),
        (#"\bspotify\b"#, "subscriptions"),
        (#"^apple(\.com\b.*)?$"#, "subscriptions"),
        (#"^google\b"#, "subscriptions"),
        (#"\bbolt\s*food\b"#, "eatingOut"),
        (#"\bbolt\b"#, "transport"),
        (#"\buklon\b"#, "transport"),
        (#"(^|[^\p{L}])атб([^\p{L}]|$)"#, "groceries"),
        (#"\bсільпо\b"#, "groceries"),
        (#"\bнова\s+пошта\b|\bnova\s*poshta\b"#, "shopping"),
    ]

    /// Rules from the brand names and the merchant-type map: never a user's choice.
    public static func isMapRule(_ rule: RuleSpec) -> Bool {
        rule.id.hasPrefix("mcc.") || rule.id.hasPrefix("name.")
    }

    /// Brand names, then the merchant-type map; both sort after any user rule given `basePriority` above them.
    public static func merchantRules(basePriority: Int = 10_000) -> [RuleSpec] {
        merchantNames.enumerated().map { i, entry in
            RuleSpec(
                id: "name.\(i).\(entry.key)", priority: basePriority + i, matchDescRegex: entry.pattern, matchSign: .outgoing,
                setsCategoryKey: entry.key)
        }
            + merchantMap.enumerated().map { i, entry in
                RuleSpec(
                    id: "mcc.\(entry.key)", priority: basePriority + merchantNames.count + i, matchMcc: entry.mcc, setsCategoryKey: entry.key)
            }
    }
}
