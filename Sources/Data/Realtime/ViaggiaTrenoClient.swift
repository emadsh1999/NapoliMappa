import Foundation

/// Client for Trenitalia's ViaggiaTreno service.
///
/// The endpoints are undocumented and unaffiliated with Trenitalia:
/// documented by the community at https://github.com/dltmtt/viaggiatreno-api
/// Base URI: http://www.viaggiatreno.it/infomobilita/resteasy/viaggiatreno/
struct ViaggiaTrenoClient {
    let baseURL = "http://www.viaggiatreno.it/infomobilita/resteasy/viaggiatreno"

    /// Departures from a station. `timestampMillis` is the `orario` parameter
    /// used by the ViaggiaTreno web app (epoch milliseconds).
    func departures(stationCode: String, timestampMillis: Int64) async throws -> [ViaggiaTrenoDeparture] {
        let urlString = "\(baseURL)/partenze/\(stationCode)/\(timestampMillis)"
        guard let url = URL(string: urlString) else {
            throw URLError(.badURL)
        }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode([ViaggiaTrenoDeparture].self, from: data)
    }
}

/// Subset of the fields returned by the `partenze` endpoint.
struct ViaggiaTrenoDeparture: Decodable, Identifiable {
    let numeroTreno: Int?
    let categoria: String?
    let destinazione: String?
    let orarioPartenza: Int64?
    let ritardo: Int?
    let binarioProgrammatoPartenzaDescrizione: String?

    var id: String {
        "\(numeroTreno ?? 0)-\(orarioPartenza ?? 0)"
    }

    var scheduledDate: Date? {
        guard let orarioPartenza else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(orarioPartenza) / 1000)
    }
}
