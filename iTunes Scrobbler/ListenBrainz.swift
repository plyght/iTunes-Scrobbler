import Foundation

final class ListenBrainz {
    private static let clientName = "iTunes Scrobbler"
    private static let clientVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private static let contactURL = "https://github.com/plyght/iTunes-Scrobbler/issues"

    static let maxBatchSize = 1_000

    struct HTTPError: LocalizedError {
        enum Reason {
            case invalidToken, unverifiedEmail, pausedAccount, other
        }

        let statusCode: Int
        let retryAfter: TimeInterval?
        let reason: Reason

        init(statusCode: Int, retryAfter: TimeInterval?, reason: Reason = .other) {
            self.statusCode = statusCode
            self.retryAfter = retryAfter
            self.reason = reason
        }

        var errorDescription: String? {
            switch reason {
            case .invalidToken: return "ListenBrainz rejected the user token."
            case .unverifiedEmail: return "Verify your MetaBrainz email before sending listens."
            case .pausedAccount: return "Your ListenBrainz account is paused."
            case .other:
                return statusCode == 429
                    ? "ListenBrainz is limiting requests." : "ListenBrainz returned HTTP \(statusCode)."
            }
        }
    }

    private struct ServerError: Decodable {
        let error: String
    }

    private enum RequestError: LocalizedError {
        case invalidListen, invalidBatch, invalidResponse

        var errorDescription: String? {
            switch self {
            case .invalidListen: return "This track is missing a title or artist, or has invalid metadata."
            case .invalidBatch: return "The listens are missing timestamps or exceed ListenBrainz's submission limit."
            case .invalidResponse: return "ListenBrainz returned an unexpected response."
            }
        }
    }

    struct Listen: Encodable {
        fileprivate let listenedAt: Int64?
        private let trackMetadata: TrackMetadata

        private enum CodingKeys: String, CodingKey {
            case listenedAt = "listened_at"
            case trackMetadata = "track_metadata"
        }

        init?(_ metadata: SongMetadata, at date: Date? = nil) {
            guard let title = Self.validText(metadata.trackTitle), let artist = Self.validText(metadata.artistName)
            else {
                return nil
            }

            if let date {
                let timestamp = date.timeIntervalSince1970.rounded(.down)
                guard timestamp >= 1_033_430_400, let seconds = Int64(exactly: timestamp) else { return nil }
                listenedAt = seconds
            } else {
                listenedAt = nil
            }

            let durationMs = metadata.duration.flatMap { seconds -> Int? in
                let milliseconds = (seconds * 1_000).rounded()
                guard milliseconds >= 1, milliseconds <= 2_073_600_000 else { return nil }
                return Int(milliseconds)
            }
            trackMetadata = TrackMetadata(
                trackName: title,
                artistName: artist,
                releaseName: Self.validText(metadata.albumName),
                additionalInfo: AdditionalInfo(durationMs: durationMs)
            )
            let textBytes = title.utf8.count + artist.utf8.count + (trackMetadata.releaseName?.utf8.count ?? 0)
            if textBytes > 1_500 {
                guard let data = try? JSONEncoder().encode(self), data.count <= 10_240 else { return nil }
            }
        }

        private static func validText(_ value: String?) -> String? {
            guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                !value.utf8.contains(0)
            else { return nil }
            return value
        }

        private struct TrackMetadata: Encodable {
            let trackName: String
            let artistName: String
            let releaseName: String?
            let additionalInfo: AdditionalInfo

            enum CodingKeys: String, CodingKey {
                case trackName = "track_name"
                case artistName = "artist_name"
                case releaseName = "release_name"
                case additionalInfo = "additional_info"
            }
        }

        private struct AdditionalInfo: Encodable {
            let durationMs: Int?
            let mediaPlayer = "Music"
            let submissionClient = ListenBrainz.clientName
            let submissionClientVersion = ListenBrainz.clientVersion

            enum CodingKeys: String, CodingKey {
                case durationMs = "duration_ms"
                case mediaPlayer = "media_player"
                case submissionClient = "submission_client"
                case submissionClientVersion = "submission_client_version"
            }
        }
    }

    private struct Submission: Encodable {
        enum Kind: String, Encodable {
            case single
            case batch = "import"
            case playingNow = "playing_now"
        }

        let listenType: Kind
        let payload: [Listen]

        enum CodingKeys: String, CodingKey {
            case listenType = "listen_type"
            case payload
        }
    }

    private struct PlayingNowClear: Encodable {
        let client = ListenBrainz.clientName
    }

    private struct TokenValidation: Decodable {
        let valid: Bool
        let userName: String?

        enum CodingKeys: String, CodingKey {
            case valid
            case userName = "user_name"
        }
    }

    private let session: URLSession
    private let apiRoot = URL(string: "https://api.listenbrainz.org/1/")!

    init(session: URLSession = .shared) {
        self.session = session
    }

    func validate(token: String, completion: @escaping (Result<String, Error>) -> Void) {
        send(makeRequest("validate-token", token: token)) { result in
            completion(
                result.flatMap { data in
                    Result {
                        let validation = try JSONDecoder().decode(TokenValidation.self, from: data)
                        guard validation.valid else {
                            throw HTTPError(statusCode: 401, retryAfter: nil, reason: .invalidToken)
                        }
                        guard let name = validation.userName, !name.isEmpty else { throw RequestError.invalidResponse }
                        return name
                    }
                })
        }
    }

    func submit(_ listens: [Listen], token: String, completion: @escaping (Result<Void, Error>) -> Void) {
        guard !listens.isEmpty, listens.count <= Self.maxBatchSize, listens.allSatisfy({ $0.listenedAt != nil }) else {
            DispatchQueue.main.async { completion(.failure(RequestError.invalidBatch)) }
            return
        }

        let body = Submission(listenType: listens.count == 1 ? .single : .batch, payload: listens)
        post("submit-listens", token: token, body: body, completion: completion)
    }

    func playingNow(_ metadata: SongMetadata, token: String, completion: @escaping (Result<Void, Error>) -> Void) {
        guard let listen = Listen(metadata) else {
            DispatchQueue.main.async { completion(.failure(RequestError.invalidListen)) }
            return
        }

        let body = Submission(listenType: .playingNow, payload: [listen])
        post("submit-listens", token: token, body: body, completion: completion)
    }

    func clearPlayingNow(token: String, completion: @escaping (Result<Void, Error>) -> Void) {
        post("playing-now/delete", token: token, body: PlayingNowClear()) { result in
            if case .failure(let error as HTTPError) = result, error.statusCode == 404 {
                completion(.success(()))
            } else {
                completion(result)
            }
        }
    }

    private func makeRequest(_ endpoint: String, token: String) -> URLRequest {
        var request = URLRequest(
            url: apiRoot.appendingPathComponent(endpoint), cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 20)
        request.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let clientVersion = Self.clientVersion.map { "/\($0)" } ?? ""
        request.setValue("\(Self.clientName)\(clientVersion) ( \(Self.contactURL) )", forHTTPHeaderField: "User-Agent")
        return request
    }

    private func post<Body: Encodable>(
        _ endpoint: String, token: String, body: Body, completion: @escaping (Result<Void, Error>) -> Void
    ) {
        var request = makeRequest(endpoint, token: token)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        do {
            let data = try JSONEncoder().encode(body)
            guard data.count <= 10_240_000 else { throw RequestError.invalidBatch }
            request.httpBody = data
        } catch {
            DispatchQueue.main.async { completion(.failure(error)) }
            return
        }

        send(request) { completion($0.map { _ in () }) }
    }

    private func send(_ request: URLRequest, completion: @escaping (Result<Data, Error>) -> Void) {
        session.dataTask(with: request) { data, response, error in
            let result: Result<Data, Error>
            if let error {
                result = .failure(error)
            } else if let response = response as? HTTPURLResponse, response.statusCode != 200 {
                let reason = Self.classifyError(status: response.statusCode, data: data)
                result = .failure(
                    HTTPError(statusCode: response.statusCode, retryAfter: Self.retryAfter(response), reason: reason))
            } else if response is HTTPURLResponse, let data {
                result = .success(data)
            } else {
                result = .failure(RequestError.invalidResponse)
            }
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }

    private static func classifyError(status: Int, data: Data?) -> HTTPError.Reason {
        guard status == 401 || status == 403, let data,
            let message = try? JSONDecoder().decode(ServerError.self, from: data).error.lowercased()
        else { return .other }
        if message.contains("does not have a verified email address") { return .unverifiedEmail }
        if message.contains("user account is paused") { return .pausedAccount }
        if message == "invalid authorization token." || message == "invalid access token." { return .invalidToken }
        return .other
    }

    private static func retryAfter(_ response: HTTPURLResponse) -> TimeInterval? {
        if let value = response.value(forHTTPHeaderField: "Retry-After") {
            if let seconds = TimeInterval(value), seconds.isFinite, seconds >= 0 { return seconds }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss zzz"
            if let date = formatter.date(from: value) { return max(0, date.timeIntervalSinceNow) }
        }

        if response.statusCode == 429,
            let value = response.value(forHTTPHeaderField: "X-RateLimit-Reset-In"),
            let seconds = TimeInterval(value), seconds.isFinite, seconds >= 0
        {
            return seconds
        }
        return nil
    }
}
