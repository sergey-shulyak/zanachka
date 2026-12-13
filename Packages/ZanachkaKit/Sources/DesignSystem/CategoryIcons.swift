import Foundation

/// Symbols offered for a user's category, under headings. Names are for VoiceOver and live in CategoryIcons.xcstrings.
public struct CategoryIconGroup: Identifiable, Sendable {
    public let id: String
    public let symbols: [String]

    public var name: String { String(localized: String.LocalizationValue("group." + id), table: "CategoryIcons", bundle: .module) }

    public static func name(of symbol: String) -> String {
        String(localized: String.LocalizationValue("icon." + symbol), table: "CategoryIcons", bundle: .module)
    }

    public static let all = [
        CategoryIconGroup(
            id: "food",
            symbols: [
                "cup.and.saucer.fill", "mug.fill", "wineglass.fill", "birthday.cake.fill", "carrot.fill",
                "fork.knife", "takeoutbag.and.cup.and.straw.fill", "waterbottle.fill", "frying.pan.fill", "popcorn.fill",
                "fish.fill",
            ]),
        CategoryIconGroup(
            id: "transport",
            symbols: [
                "fuelpump.fill", "car.fill", "parkingsign", "ev.charger.fill", "bus.fill",
                "tram.fill", "train.side.front.car", "bicycle", "scooter", "motorcycle.fill",
                "airplane", "ferry.fill", "suitcase.fill", "bed.double.fill", "tent.fill",
                "map.fill",
            ]),
        CategoryIconGroup(
            id: "home",
            symbols: [
                "house.fill", "building.2.fill", "key.fill", "wrench.and.screwdriver.fill", "hammer.fill",
                "paintbrush.fill", "sofa.fill", "lamp.table.fill", "washer.fill", "refrigerator.fill",
                "bolt.fill", "drop.fill", "flame.fill", "wifi", "shield.fill",
                "leaf.fill", "tree.fill",
            ]),
        CategoryIconGroup(
            id: "family",
            symbols: [
                "figure.and.child.holdinghands", "figure.2.and.child.holdinghands", "stroller.fill", "teddybear.fill", "pawprint.fill",
                "dog.fill", "cat.fill", "bird.fill", "heart.fill", "gift.fill",
                "balloon.2.fill",
            ]),
        CategoryIconGroup(
            id: "health",
            symbols: [
                "cross.case.fill", "pills.fill", "stethoscope", "syringe.fill", "eyeglasses",
                "brain.head.profile.fill", "dumbbell.fill", "figure.run", "figure.pool.swim", "figure.yoga",
                "soccerball", "tennis.racket", "scissors", "comb.fill", "sparkles",
            ]),
        CategoryIconGroup(
            id: "leisure",
            symbols: [
                "gamecontroller.fill", "music.note", "guitars.fill", "headphones", "film.fill",
                "theatermasks.fill", "tv.fill", "ticket.fill", "camera.fill", "paintpalette.fill",
                "puzzlepiece.fill", "dice.fill", "book.fill", "beach.umbrella.fill", "party.popper.fill",
            ]),
        CategoryIconGroup(
            id: "shopping",
            symbols: [
                "cart.fill", "bag.fill", "basket.fill", "tshirt.fill", "shoe.fill",
                "handbag.fill", "desktopcomputer", "iphone", "shippingbox.fill",
            ]),
        CategoryIconGroup(
            id: "work",
            symbols: [
                "briefcase.fill", "laptopcomputer", "graduationcap.fill", "pencil.and.ruler.fill", "printer.fill",
                "creditcard.fill", "banknote.fill", "percent", "building.columns.fill", "doc.text.fill",
                "envelope.fill",
            ]),
        CategoryIconGroup(
            id: "other",
            symbols: [
                "star.fill", "flag.fill", "globe", "sun.max.fill", "moon.fill",
                "snowflake", "bell.fill", "cloud.fill", "lightbulb.fill", "hands.and.sparkles.fill",
                "tag.fill",
            ]),
    ]
}
