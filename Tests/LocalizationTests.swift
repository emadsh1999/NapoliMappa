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

    @Test("Round 8 privacy and route-option strings are localised in Italian")
    func privacyAndRouteOptionStringsLocalised() throws {
        let italian = try italianBundle()
        let expectations = [
            "Privacy": "Privacy",
            "Location": "Posizione",
            "On this iPhone": "Su questo iPhone",
            "What leaves your iPhone": "Cosa esce dal tuo iPhone",
            "Your choices": "Le tue scelte",
            "SUGGESTED": "CONSIGLIATO",
            "HowToGo works on this iPhone. There is no account, no ads, no tracking and no third-party analytics.": "HowToGo funziona su questo iPhone. Non ci sono account, pubblicità, tracciamento né analisi di terze parti.",
            "See what stays on this iPhone and exactly what leaves it.": "Vedi cosa resta su questo iPhone e cosa esce esattamente da esso."
        ]
        for (key, expected) in expectations {
            #expect(
                italian.localizedString(forKey: key, value: nil, table: nil) == expected,
                "Italian translation missing for \(key)"
            )
        }
    }

    @Test("Round 8 walking-leg strings are localised in Italian")
    func walkingLegStringsLocalised() throws {
        let italian = try italianBundle()
        let expectations = [
            "Long walk": "Lunga camminata",
            "Walk only": "Solo a piedi",
            "Suggested": "Consigliato",
            "Finding walking route…": "Ricerca del percorso a piedi…",
            "Walking route unavailable": "Percorso a piedi non disponibile",
            "Approximate walking route": "Percorso a piedi approssimativo",
            "Street route": "Percorso su strada",
            "%@ walk": "%@ a piedi"
        ]
        for (key, expected) in expectations {
            #expect(
                italian.localizedString(forKey: key, value: nil, table: nil) == expected,
                "Italian translation missing for \(key)"
            )
        }
        let format = italian.localizedString(forKey: "Walk %lld min to %@", value: nil, table: nil)
        #expect(String(format: format, 7, "PISACANE") == "Cammina 7 min fino a PISACANE")
    }

    @Test("Round 8 widget and Lock Screen strings are localised in Italian")
    func widgetStringsLocalised() throws {
        let italian = try italianBundle()
        let expectations = [
            "Saved places": "Luoghi salvati",
            "Next departures": "Prossime partenze",
            "Current trip": "Viaggio in corso",
            "Next departure": "Prossima partenza",
            "Open HowToGo once to set up": "Apri HowToGo una volta per configurare",
            "Your widgets will show saved places, departures and trips from here.": "Da qui i widget mostreranno luoghi salvati, partenze e viaggi.",
            "No favourite stop yet": "Nessuna fermata preferita",
            "No trip running": "Nessun viaggio in corso",
            "Open HowToGo to choose a destination": "Apri HowToGo per scegliere una destinazione",
            "No location yet": "Ancora nessuna posizione",
            "Due": "Ora",
            "1 stop": "1 fermata",
            "%lld stops": "%lld fermate"
        ]
        for (key, expected) in expectations {
            #expect(
                italian.localizedString(forKey: key, value: nil, table: nil) == expected,
                "Italian translation missing for \(key)"
            )
        }
        let updated = italian.localizedString(forKey: "Updated %@", value: nil, table: nil)
        #expect(String(format: updated, "12:34") == "Aggiornato alle 12:34")
        let minutes = italian.localizedString(forKey: "%lld min", value: nil, table: nil)
        #expect(String(format: minutes, 5) == "5 min")
    }

    @Test("Round 11 stop-timing strings are localised in Italian")
    func stopTimingStringsLocalised() throws {
        let italian = try italianBundle()
        let expectations = [
            "Bus approaching": "Bus in arrivo",
            "No service left today": "Nessun servizio per oggi",
            "No upcoming departures": "Nessuna partenza in programma",
            "Board here": "Sali qui",
            "Set as destination": "Imposta come destinazione",
            "Close stop timing card": "Chiudi la scheda della fermata",
            "Live": "Live",
            "Scheduled": "Programmato",
            "%lld stops to go": "Ancora %lld fermate"
        ]
        for (key, expected) in expectations {
            #expect(
                italian.localizedString(forKey: key, value: nil, table: nil) == expected,
                "Italian translation missing for \(key)"
            )
        }
        let row = italian.localizedString(forKey: "%@, in %lld minutes, %@", value: nil, table: nil)
        #expect(String(format: row, "08:43", 5, "Live") == "08:43, tra 5 minuti, Live")
        let stops = italian.localizedString(forKey: "%lld stops to go", value: nil, table: nil)
        #expect(String(format: stops, 6) == "Ancora 6 fermate")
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
