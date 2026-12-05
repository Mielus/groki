import Foundation

enum Need: String, Codable, CaseIterable {
    case food, happiness, energy, hygiene

    var title: String {
        switch self {
        case .food: "Hambre"
        case .happiness: "Felicidad"
        case .energy: "Energía"
        case .hygiene: "Higiene"
        }
    }

    var symbol: String {
        switch self {
        case .food: "carrot.fill"
        case .happiness: "heart.fill"
        case .energy: "bolt.fill"
        case .hygiene: "drop.fill"
        }
    }

    // Puntos que se pierden cada hora.
    var lossPerHour: Double {
        switch self {
        case .food: 5
        case .happiness: 3
        case .energy: 6
        case .hygiene: 4
        }
    }
}

enum CareAction: CaseIterable {
    case feed, play, sleep, bathe

    var title: String {
        switch self {
        case .feed: "Dar de comer"
        case .play: "Jugar"
        case .sleep: "Dormir"
        case .bathe: "Bañar"
        }
    }

    var symbol: String {
        switch self {
        case .feed: "carrot.fill"
        case .play: "heart.fill"
        case .sleep: "moon.fill"
        case .bathe: "drop.fill"
        }
    }
}

enum PetStage: String {
    case egg, baby, young, adult
    var title: String {
        switch self {
        case .egg: "Huevo"
        case .baby: "Bebé"
        case .young: "Joven"
        case .adult: "Adulta"
        }
    }
}

enum PetMood: Sendable {
    case happy, sad, hungry, tired, sleeping
    var title: String {
        switch self {
        case .happy: "¡Estoy muy a gusto!"
        case .sad: "Necesito un poco de cariño"
        case .hungry: "Me ruge la barriguita"
        case .tired: "Necesito descansar"
        case .sleeping: "Shhh… estoy soñando"
        }
    }
}

struct Pet: Codable {
    var name: String
    var food = 80.0
    var happiness = 80.0
    var energy = 80.0
    var hygiene = 80.0
    var careHours = 0.0
    var lastUpdated: Date
    var sleepUntil: Date?

    static let lowLevel = 20.0
    static let sleepRecovery = 25.0

    init(name: String, now: Date = Date()) {
        self.name = name
        lastUpdated = now
    }

    var isSleeping: Bool { sleepUntil != nil }

    var stage: PetStage {
        switch careHours {
        case ..<24: .egg
        case ..<72: .baby
        case ..<168: .young
        default: .adult
        }
    }

    var mood: PetMood {
        if isSleeping { return .sleeping }
        if food < 30 { return .hungry }
        if energy < 30 { return .tired }
        if happiness < 35 || hygiene < 25 { return .sad }
        return .happy
    }

    func value(for need: Need) -> Double {
        switch need {
        case .food: food
        case .happiness: happiness
        case .energy: energy
        case .hygiene: hygiene
        }
    }

    private mutating func set(_ need: Need, to value: Double) {
        let bounded = min(100, max(0, value))
        switch need {
        case .food: food = bounded
        case .happiness: happiness = bounded
        case .energy: energy = bounded
        case .hygiene: hygiene = bounded
        }
    }

    // Divide el tiempo en sueño y vigilia, incluso con la app cerrada.
    mutating func advance(to now: Date) {
        guard now > lastUpdated else { return }
        if let wake = sleepUntil {
            let end = min(now, wake)
            if end > lastUpdated {
                apply(hours: end.timeIntervalSince(lastUpdated) / 3600, sleeping: true)
                lastUpdated = end
            }
            if now >= wake { sleepUntil = nil }
        }
        if now > lastUpdated {
            apply(hours: now.timeIntervalSince(lastUpdated) / 3600, sleeping: false)
        }
        lastUpdated = now
    }

    private mutating func apply(hours: Double, sleeping: Bool) {
        var goodStart = 0.0
        var goodEnd = hours
        for need in Need.allCases {
            let slope = sleeping && need == .energy
                ? Self.sleepRecovery : -need.lossPerHour
            let current = value(for: need)
            // Solo crece durante el tramo con TODAS las barras >= 20.
            if slope > 0 {
                goodStart = max(goodStart, (Self.lowLevel - current) / slope)
            } else {
                goodEnd = min(goodEnd, (current - Self.lowLevel) / -slope)
            }
            set(need, to: current + slope * hours)
        }
        careHours += max(0, goodEnd - goodStart)
    }

    mutating func perform(_ action: CareAction, at now: Date = Date()) {
        advance(to: now)
        guard !isSleeping || action == .sleep else { return }
        switch action {
        case .feed: set(.food, to: food + 25)
        case .play: set(.happiness, to: happiness + 25)
        case .bathe: set(.hygiene, to: hygiene + 35)
        case .sleep:
            if isSleeping {
                sleepUntil = nil
            } else {
                set(.energy, to: energy + 10)
                if energy < 100 {
                    sleepUntil = lastUpdated.addingTimeInterval(
                        (100 - energy) / Self.sleepRecovery * 3600
                    )
                }
            }
        }
    }

    // Usa las mismas reglas para predecir los avisos.
    func secondsUntilLow(_ need: Need) -> TimeInterval {
        if need == .energy, let wake = sleepUntil {
            return max(0, wake.timeIntervalSince(lastUpdated))
                + (100 - Self.lowLevel) / need.lossPerHour * 3600
        }
        return max(0, (value(for: need) - Self.lowLevel) / need.lossPerHour * 3600)
    }
}
