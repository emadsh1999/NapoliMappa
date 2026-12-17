import Testing
import Foundation
@testable import HowToGo

@Suite("Localisation")
struct LocalizationTests {
    private func italianBundle() throws -> Bundle {
        let path = try #require(
            Bundle.main.path(forResource: "it", ofType: "lproj"),
            "the Italian localisation should be in the app bundle"
        )
        return try #require(Bundle(path: path))
    }

    @Test("Italian catalog covers the new round 6 strings")
    func italianCatalogCoversRoundSixStrings() throws {
        let italian = try italianBundle()
        let expectations = [
            "Recent": "Recenti",
            "Name this place": "Dai un nome a questo luogo",
            "Leave it blank to keep “%@”.": "Lascia vuoto per mantenere “%@”.",
            "Search places or addresses": "Cerca luoghi o indirizzi",
            "Switch to 3D map": "Passa alla mappa 3D",
            "Map style": "Stile mappa",
            "Standard": "Standard",
            "Hybrid": "Ibrida",
            "Satellite": "Satellite",
            "Walk %lld min": "%lld min a piedi",
            "%lld stations": "%lld stazioni",
            "Trip reminders": "Promemoria viaggio",
            "Notifications": "Notifiche",
            "Time to leave": "È ora di partire",
            "%@ arriving": "%@ in arrivo",
            "Next leg: %@": "Prossima tratta: %@"
        ]
        for (key, expected) in expectations {
            #expect(
                italian.localizedString(forKey: key, value: nil, table: nil) == expected,
                "Italian translation missing for \(key)"
            )
        }
    }

    @Test("Round 7 station classification labels are localised in Italian")
    func stationLabelsLocalised() throws {
        let italian = try italianBundle()
        let expectations = [
            "Central station": "Stazione centrale",
            "Interchange": "Interscambio",
            "Local stop": "Fermata locale",
            "Main station": "Stazione principale"
        ]
        for (key, expected) in expectations {
            #expect(
                italian.localizedString(forKey: key, value: nil, table: nil) == expected,
                "Italian translation missing for \(key)"
            )
        }
    }

    @Test("Saved-place removal titles format correctly in Italian")
    func removalTitleFormatting() throws {
        let italian = try italianBundle()
        let single = italian.localizedString(
            forKey: "Remove %@ from saved places?",
            value: nil,
            table: nil
        )
        #expect(String(format: single, "Casa") == "Rimuovere Casa dai luoghi salvati?")

        let batch = italian.localizedString(forKey: "Remove %lld places?", value: nil, table: nil)
        #expect(String(format: batch, 3) == "Rimuovere 3 luoghi?")
    }
}
