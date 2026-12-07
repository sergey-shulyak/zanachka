/// English labels for common merchant types (MCC); the label nearly gives the model the answer.
enum MerchantType {
    static let labels: [Int: String] = [
        4111: "local transport", 4121: "taxi", 4131: "bus lines", 4214: "delivery service", 4215: "courier service",
        4511: "airline", 4722: "travel agency", 4784: "toll road", 4812: "phone shop", 4814: "telecom service",
        4816: "internet provider", 4829: "money transfer", 4899: "cable and streaming TV", 4900: "utilities",
        5200: "home supply store", 5251: "hardware store", 5261: "garden store", 5300: "wholesale club",
        5310: "discount store", 5311: "department store", 5331: "variety store", 5399: "general merchandise",
        5411: "grocery store", 5422: "butcher", 5441: "sweets shop", 5451: "dairy shop", 5462: "bakery",
        5499: "food shop", 5541: "service station", 5542: "fuel dispenser", 5611: "men's clothing",
        5621: "women's clothing", 5641: "children's clothing", 5651: "clothing store", 5655: "sportswear",
        5661: "shoe store", 5691: "clothing store", 5699: "clothing accessories", 5712: "furniture store",
        5719: "home furnishing", 5722: "household appliances", 5732: "electronics store", 5733: "music store",
        5734: "software store", 5735: "record store", 5811: "caterer", 5812: "restaurant", 5813: "bar",
        5814: "fast food", 5815: "digital media", 5816: "digital games", 5817: "apps", 5818: "digital goods",
        5912: "drug store", 5921: "liquor store", 5940: "bicycle shop", 5941: "sporting goods",
        5942: "book store", 5943: "stationery store", 5944: "jewelry store", 5945: "toy store", 5947: "gift shop",
        5964: "mail order", 5977: "cosmetics store", 5992: "florist", 5993: "tobacco shop", 5994: "newsstand",
        5995: "pet shop", 5999: "retail store", 6010: "cash desk withdrawal", 6011: "ATM cash withdrawal",
        6012: "financial institution", 6300: "insurance", 7011: "hotel", 7230: "barber and beauty shop",
        7298: "spa", 7311: "advertising", 7372: "software services", 7399: "business services",
        7512: "car rental", 7523: "parking", 7538: "car service", 7542: "car wash", 7832: "cinema",
        7922: "theatre tickets", 7941: "sport club", 7991: "tourist attraction", 7994: "video game arcade",
        7997: "fitness club", 7999: "recreation", 8011: "doctor", 8021: "dentist", 8043: "optician",
        8062: "hospital", 8071: "medical lab", 8099: "health services", 8211: "school", 8220: "university",
        8299: "courses", 8398: "charity", 9311: "tax payment", 9399: "government services", 742: "vet",
    ]
}
