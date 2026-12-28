import Foundation

/// A food and its nutrition for one serving. `grams` is set when the serving has a known
/// weight, which lets amounts be entered in grams. Macros are nil where no reliable figure
/// exists (e.g. hawker dishes, which vary a lot by stall).
///
/// A recipe is a custom food with `ingredients`; its nutrition is the ingredients' total
/// divided by `makes` servings.
struct TBFood: Codable, Hashable, Identifiable {
    var id: String { name }
    var name: String
    var category: String
    var serving: String
    var grams: Double?
    var kcal: Double
    var protein: Double?
    var carbs: Double?
    var fat: Double?
    var sugar: Double?
    var custom = false
    /// Your edited version of a built-in food; it replaces the built-in entry of the same name.
    var overridesBuiltIn = false
    var ingredients: [TBIngredient]? = nil
    var makes: Double = 1

    var isRecipe: Bool { ingredients != nil }

    /// Builds a recipe from its ingredients (nutrition per serving).
    static func recipe(name: String, label: String, serving: String, makes: Double, ingredients: [TBIngredient]) -> TBFood {
        func sum(_ pick: (TBIngredient) -> Double?) -> Double? {
            ingredients.allSatisfy { pick($0) == nil } ? nil : ingredients.reduce(0) { $0 + (pick($1) ?? 0) } / makes
        }
        let grams = ingredients.allSatisfy { $0.grams != nil } ? ingredients.reduce(0) { $0 + $1.grams! } / makes : nil
        return TBFood(name: name, category: label, serving: serving, grams: grams,
                    kcal: ingredients.reduce(0) { $0 + $1.kcal } / makes,
                    protein: sum { $0.protein }, carbs: sum { $0.carbs }, fat: sum { $0.fat }, sugar: sum { $0.sugar },
                    custom: true, ingredients: ingredients, makes: makes)
    }
}

/// How much of a food was chosen: `factor` servings, described as `amountText` ("150 g", "2 × 1 egg").
struct TBPortion: Hashable {
    var amountText: String
    var factor: Double
}

/// One recipe ingredient: `factor` servings of `foodName`, with the nutrition for that amount.
struct TBIngredient: Codable, Hashable, Identifiable {
    var id = UUID()
    var foodName: String
    var amount: String
    var factor: Double
    var kcal: Double
    var protein: Double?
    var carbs: Double?
    var fat: Double?
    var sugar: Double?
    var grams: Double?

    static func of(_ f: TBFood, _ p: TBPortion) -> TBIngredient {
        TBIngredient(foodName: f.name, amount: p.amountText, factor: p.factor, kcal: f.kcal * p.factor,
                   protein: f.protein.map { $0 * p.factor }, carbs: f.carbs.map { $0 * p.factor },
                   fat: f.fat.map { $0 * p.factor }, sugar: f.sugar.map { $0 * p.factor },
                   grams: f.grams.map { $0 * p.factor })
    }
}

/// Which meal a logged item belongs to.
enum TBMeal: String, Codable, CaseIterable, Identifiable {
    case breakfast, lunch, dinner, snack
    var id: String { rawValue }

    var title: String {
        switch self {
        case .breakfast: return "Breakfast"
        case .lunch: return "Lunch"
        case .dinner: return "Dinner"
        case .snack: return "Snacks"
        }
    }

    var icon: String {
        switch self {
        case .breakfast: return "sunrise.fill"
        case .lunch: return "sun.max.fill"
        case .dinner: return "moon.stars.fill"
        case .snack: return "takeoutbag.and.cup.and.straw.fill"
        }
    }

    /// The meal an item logged at `date` most likely belongs to.
    static func forTime(_ date: Date = Date()) -> TBMeal {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        let minutes = (c.hour ?? 12) * 60 + (c.minute ?? 0)
        switch minutes {
        case 4 * 60..<11 * 60: return .breakfast
        case 11 * 60..<15 * 60: return .lunch
        case 17 * 60 + 30..<22 * 60: return .dinner
        default: return .snack
        }
    }
}

/// One part of a grouped log item (e.g. one food in an AI-estimated meal).
struct TBLogPart: Codable, Hashable {
    var name: String
    var amount: String
    var kcal: Double
    var protein: Double?
    var carbs: Double?
    var fat: Double?
    var sugar: Double?

    func scaled(_ s: Double) -> TBLogPart {
        TBLogPart(name: name, amount: amount, kcal: kcal * s, protein: protein.map { $0 * s },
                  carbs: carbs.map { $0 * s }, fat: fat.map { $0 * s }, sugar: sugar.map { $0 * s })
    }
}

/// One line in a day's log, with nutrition already worked out for the amount eaten.
struct TBLogEntry: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var amount: String
    var kcal: Double
    var protein: Double?
    var carbs: Double?
    var fat: Double?
    var sugar: Double?
    /// Nil on items logged before meals existed; shown under Snacks.
    var meal: TBMeal? = nil
    /// The breakdown of a grouped item (an AI-estimated meal logged as one line); nil for single foods.
    var parts: [TBLogPart]? = nil
    /// When it was logged, for the fasting timer. Nil on items logged for an earlier day, and on items
    /// logged before times were kept.
    var time: Date? = nil

    var mealOrDefault: TBMeal { meal ?? .snack }

    static func of(_ f: TBFood, _ p: TBPortion) -> TBLogEntry {
        TBLogEntry(name: f.name, amount: p.amountText, kcal: f.kcal * p.factor,
                 protein: f.protein.map { $0 * p.factor }, carbs: f.carbs.map { $0 * p.factor },
                 fat: f.fat.map { $0 * p.factor }, sugar: f.sugar.map { $0 * p.factor })
    }
}

enum TBFoodDB {
    static let hawker = "Hawker", protein = "Protein", carbs = "Carbs", fruitVeg = "Fruit & veg",
               drinks = "Drinks", snacks = "Snacks", custom = "Custom"
    static let categories = [hawker, protein, carbs, fruitVeg, drinks, snacks]

    /// Built-in labels, then labels made for your own foods, then "Custom" if it's in use.
    static func labels(_ customFoods: [TBFood]) -> [String] {
        var extra: [String] = []
        for f in customFoods where !categories.contains(f.category) && f.category != custom && !extra.contains(f.category) {
            extra.append(f.category)
        }
        return categories + extra + (customFoods.contains { $0.category == custom } ? [custom] : [])
    }

    /// Every food to show: built-ins (with your edits swapped in) followed by your own.
    static func all(_ customFoods: [TBFood]) -> [TBFood] {
        let edits = Dictionary(customFoods.filter(\.overridesBuiltIn).map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        return builtIn.map { edits[$0.name] ?? $0 } + customFoods.filter { !$0.overridesBuiltIn }
    }

    private static func per100(_ n: String, _ c: String, _ k: Double, _ p: Double, _ cb: Double, _ f: Double, _ s: Double) -> TBFood {
        TBFood(name: n, category: c, serving: "100 g", grams: 100, kcal: k, protein: p, carbs: cb, fat: f, sugar: s)
    }
    private static func plate(_ n: String, _ serving: String, _ k: Double) -> TBFood {
        TBFood(name: n, category: hawker, serving: serving, grams: nil, kcal: k)
    }
    private static func item(_ n: String, _ c: String, _ serving: String, _ g: Double?, _ k: Double,
                             _ p: Double?, _ cb: Double?, _ f: Double?, sugar s: Double?) -> TBFood {
        TBFood(name: n, category: c, serving: serving, grams: g, kcal: k, protein: p, carbs: cb, fat: f, sugar: s)
    }

    /// Approximate values from standard nutrition tables (USDA) and Singapore HPB figures.
    static let builtIn: [TBFood] = [
        // Hawker — per typical plate / bowl
        plate("Chicken rice (steamed)", "1 plate", 607),
        plate("Char kway teow", "1 plate", 744),
        plate("Hokkien mee", "1 plate", 522),
        plate("Laksa", "1 bowl", 591),
        plate("Nasi lemak (egg, ikan bilis, sambal)", "1 plate", 494),
        plate("Wanton mee (dry)", "1 plate", 409),
        plate("Bak chor mee (dry)", "1 bowl", 511),
        plate("Fishball noodle soup", "1 bowl", 330),
        plate("Mee goreng", "1 plate", 660),
        plate("Chicken briyani", "1 plate", 877),
        plate("Roti prata (plain)", "1 piece", 209),
        plate("Chicken satay (no sauce)", "1 stick", 38),
        plate("Kaya butter toast", "2 slices", 300),

        // Protein
        per100("Chicken breast, cooked", protein, 165, 31, 0, 3.6, 0),
        per100("Chicken thigh, cooked (skinless)", protein, 209, 26, 0, 10.9, 0),
        per100("Salmon, cooked", protein, 206, 22.1, 0, 12.4, 0),
        per100("Beef steak, cooked", protein, 250, 26, 0, 15, 0),
        per100("Pork chop, cooked", protein, 231, 25.7, 0, 13.9, 0),
        per100("Prawns, cooked", protein, 99, 24, 0.2, 0.3, 0),
        per100("Tuna, canned in water", protein, 116, 25.5, 0, 0.8, 0),
        per100("Tofu, firm", protein, 144, 17.3, 2.8, 8.7, 0.6),
        item("Egg, large", protein, "1 egg", 50, 72, 6.3, 0.4, 4.8, sugar: 0.2),
        item("Greek yogurt, plain non-fat", protein, "1 cup", 170, 100, 17, 6, 0.7, sugar: 6),
        item("Whey protein", protein, "1 scoop", 30, 120, 24, 3, 1.5, sugar: 2),

        // Carbs
        per100("White rice, cooked", carbs, 130, 2.7, 28.2, 0.3, 0.1),
        per100("Brown rice, cooked", carbs, 123, 2.7, 25.6, 1.0, 0.4),
        per100("Pasta, cooked", carbs, 158, 5.8, 30.9, 0.9, 0.6),
        item("Bread, white", carbs, "1 slice", 28, 75, 2.6, 14, 1, sugar: 1.5),
        item("Oats, dry", carbs, "40 g", 40, 156, 6.8, 26.5, 2.8, sugar: 0.4),
        per100("Potato, baked", carbs, 93, 2.5, 21.2, 0.1, 1.2),
        per100("Sweet potato, baked", carbs, 90, 2, 20.7, 0.2, 6.5),
        item("Instant noodles", carbs, "1 pack", 85, 380, 8, 52, 15, sugar: 2),

        // Fruit & veg
        item("Banana, medium", fruitVeg, "1 banana", 118, 105, 1.3, 27, 0.4, sugar: 14.4),
        item("Apple, medium", fruitVeg, "1 apple", 182, 95, 0.5, 25, 0.3, sugar: 19),
        item("Orange, medium", fruitVeg, "1 orange", 131, 62, 1.2, 15.4, 0.2, sugar: 12.2),
        item("Avocado", fruitVeg, "½ avocado", 100, 160, 2, 8.5, 14.7, sugar: 0.7),
        per100("Broccoli, cooked", fruitVeg, 35, 2.4, 7.2, 0.4, 1.4),

        // Drinks
        item("Kopi / teh (condensed milk)", drinks, "1 cup", nil, 90, nil, nil, nil, sugar: 15),
        item("Bubble milk tea (full sugar)", drinks, "500 ml", nil, 340, nil, nil, nil, sugar: 38),
        item("Milk, full cream", drinks, "250 ml", 250, 152, 7.9, 12, 8.1, sugar: 12),
        item("Coca-Cola", drinks, "330 ml can", 330, 139, 0, 35, 0, sugar: 35),
        item("Beer, regular", drinks, "330 ml", 330, 153, 1.6, 12.6, 0, sugar: 0),

        // Snacks & extras
        item("Peanut butter", snacks, "1 tbsp", 16, 94, 4, 3.2, 8, sugar: 1.5),
        item("Olive oil", snacks, "1 tbsp", 13.5, 119, 0, 0, 13.5, sugar: 0),
        item("Almonds", snacks, "28 g handful", 28, 164, 6, 6.1, 14.2, sugar: 1.2),
        item("Dark chocolate (70–85%)", snacks, "20 g", 20, 120, 1.6, 9.2, 8.5, sugar: 4.8),
        item("Potato chips", snacks, "28 g", 28, 150, 2, 15, 10, sugar: 0.1),
    ]
}
