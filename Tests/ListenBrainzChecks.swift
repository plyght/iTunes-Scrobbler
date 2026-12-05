import Cocoa

final class AppDelegate: NSObject, NSApplicationDelegate {
    let persistentContainer = NSPersistentContainer(name: "Unused")
}

final class CapturingURLProtocol: URLProtocol {
    static var respond: ((URLRequest) throws -> (Int, [String: String], Data))!

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            let (status, headers, body) = try Self.respond(request)
            let response = HTTPURLResponse(
                url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}

enum CheckError: Error { case failed(String) }

func require(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    if try !condition() { throw CheckError.failed(message) }
}

@main
struct ListenBrainzChecks {
    static func main() async throws {
        let paths = CommandLine.arguments.map { URL(fileURLWithPath: $0, isDirectory: true) }
        try checkMusicSnapshot()
        try checkMigration(models: paths[1], temporaryDirectory: paths[2])
        try await checkTransport()
        print("ListenBrainz checks passed")
    }

    static func checkMusicSnapshot() throws {
        let snapshot = NSAppleEventDescriptor.list()
        let fields: [NSAppleEventDescriptor] = [
            NSAppleEventDescriptor(string: "playing"),
            NSAppleEventDescriptor(double: 17.5),
            NSAppleEventDescriptor(string: "A title with \"quotes\"\nand a new line"),
            NSAppleEventDescriptor(string: "Artist"),
            NSAppleEventDescriptor(string: ""),
            NSAppleEventDescriptor(double: 249.5),
            NSAppleEventDescriptor(string: ""),
            NSAppleEventDescriptor(int32: 4),
        ]
        for field in fields {
            snapshot.insert(field, at: 0)
        }
        let song = SongMetadata(musicSnapshot: snapshot)
        try require(song.trackTitle == fields[2].stringValue, "Music snapshot changed track text")
        try require(song.artistName == "Artist" && song.albumName == nil, "Music snapshot changed text fields")
        try require(song.duration == 249.5 && song.playedCount == 4, "Music snapshot changed numeric fields")
    }

    static func loadModel(at url: URL) throws -> NSManagedObjectModel {
        let xml = try XMLDocument(contentsOf: url)
        let model = NSManagedObjectModel()
        let types: [String: NSAttributeType] = [
            "String": .stringAttributeType,
            "Boolean": .booleanAttributeType,
            "Double": .doubleAttributeType,
            "Integer 64": .integer64AttributeType,
            "Date": .dateAttributeType,
        ]
        model.entities = try xml.nodes(forXPath: "/model/entity").map { node in
            let element = node as! XMLElement
            let entity = NSEntityDescription()
            entity.name = element.attribute(forName: "name")?.stringValue
            entity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
            entity.properties = (element.elements(forName: "attribute")).map { field in
                let property = NSAttributeDescription()
                property.name = field.attribute(forName: "name")!.stringValue!
                property.attributeType = types[field.attribute(forName: "attributeType")!.stringValue!]!
                property.isOptional = field.attribute(forName: "optional")?.stringValue == "YES"
                if let value = field.attribute(forName: "defaultValueString")?.stringValue {
                    if property.attributeType == .booleanAttributeType {
                        property.defaultValue = value == "YES"
                    } else {
                        property.defaultValue = Double(value)
                    }
                }
                return property
            }
            return entity
        }
        return model
    }

    static func checkMigration(models: URL, temporaryDirectory: URL) throws {
        let old = try loadModel(at: models.appending(path: "iTunes_Scrobbler.xcdatamodel/contents"))
        let new = try loadModel(at: models.appending(path: "iTunes_Scrobbler_v2.xcdatamodel/contents"))
        let oldURL = temporaryDirectory.appending(path: "legacy.sqlite")
        let newURL = temporaryDirectory.appending(path: "upgraded.sqlite")
        let legacy = NSPersistentStoreCoordinator(managedObjectModel: old)
        let store = try legacy.addPersistentStore(type: .sqlite, at: oldURL)
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = legacy
        let legacyDate = Date(timeIntervalSince1970: 1_900_000_000)
        let oldListen = NSEntityDescription.insertNewObject(forEntityName: "Scrobble", into: context)
        oldListen.setValue("Old queued song", forKey: "track")
        oldListen.setValue("Artist", forKey: "artist")
        oldListen.setValue(legacyDate, forKey: "timestamp")
        try context.save()
        context.reset()
        try legacy.remove(store)

        let mapping = try NSMappingModel.inferredMappingModel(forSourceModel: old, destinationModel: new)
        let migration = NSMigrationManager(sourceModel: old, destinationModel: new)
        try migration.migrateStore(from: oldURL, type: .sqlite, mapping: mapping, to: newURL, type: .sqlite)
        let upgraded = NSPersistentStoreCoordinator(managedObjectModel: new)
        _ = try upgraded.addPersistentStore(type: .sqlite, at: newURL)
        let upgradedContext = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        upgradedContext.persistentStoreCoordinator = upgraded
        let db = DBFacade(context: upgradedContext)

        try require(db.countHeldListens() == 1, "A migrated play must be held")
        try require(
            db.getListensForDelivery(includeHeld: false, limit: 10).isEmpty, "Automatic delivery included a legacy play"
        )
        var song = SongMetadata()
        song.artistName = "Artist"
        song.trackTitle = "New queued song"
        song.duration = 120
        try db.saveScrobble(song, time: legacyDate.addingTimeInterval(-100))
        let auto = try db.getListensForDelivery(includeHeld: false, limit: 10)
        try require(
            auto.compactMap { $0.value(forKey: "track") as? String } == ["New queued song"],
            "New plays must be eligible independently of their timestamps")
        let all = try db.getListensForDelivery(includeHeld: true, limit: 10)
        try require(all.count == 2, "Opt-in delivery should include old and new plays")
        try db.removeScrobbles(auto)
        try require(db.countHeldListens() == 1, "Deleting a delivered play must retain the held queue")
    }

    static func checkTransport() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CapturingURLProtocol.self]
        let connection = ListenBrainz(session: URLSession(configuration: configuration))
        var song = SongMetadata()
        song.trackTitle = "Niche \"song\"\n音楽"
        song.artistName = "Artist"
        song.duration = 249.5
        let timestamp = Date(timeIntervalSince1970: 1_735_689_600)
        let listen = ListenBrainz.Listen(song, at: timestamp)!
        let title = song.trackTitle
        CapturingURLProtocol.respond = { request in
            try require(request.value(forHTTPHeaderField: "Authorization") == "Token test-only", "Missing token header")
            try require(request.url?.query == nil, "Token must not be in the URL")
            switch request.url?.path {
            case "/1/validate-token":
                return (200, [:], Data(#"{"valid":true,"user_name":"test-listener"}"#.utf8))
            case "/1/submit-listens":
                let json = try JSONSerialization.jsonObject(with: requestBody(request)) as! [String: Any]
                let payload = json["payload"] as! [[String: Any]]
                let track = payload[0]["track_metadata"] as! [String: Any]
                try require(track["track_name"] as? String == title, "Track text did not survive JSON serialization")
                if json["listen_type"] as? String == "playing_now" {
                    try require(payload[0]["listened_at"] == nil, "Now playing included a timestamp")
                } else {
                    try require(
                        json["listen_type"] as? String == "import" && payload.count == 2, "Batch encoding is incorrect")
                    try require(payload[0]["listened_at"] as? Int == 1_735_689_600, "Saved timestamp was lost")
                }
                return (200, [:], Data(#"{"status":"ok"}"#.utf8))
            case "/1/playing-now/delete":
                let json = try JSONSerialization.jsonObject(with: requestBody(request)) as! [String: String]
                try require(json["client"] == "iTunes Scrobbler", "Clear must be scoped to this client")
                return (404, [:], Data())
            default:
                throw CheckError.failed("Unexpected endpoint")
            }
        }

        let username: String = try await withCheckedThrowingContinuation { next in
            connection.validate(token: "test-only") { next.resume(with: $0) }
        }
        try require(username == "test-listener", "Token verification returned the wrong username")
        try await withCheckedThrowingContinuation { (next: CheckedContinuation<Void, Error>) in
            connection.playingNow(song, token: "test-only") { next.resume(with: $0) }
        }
        try await withCheckedThrowingContinuation { (next: CheckedContinuation<Void, Error>) in
            connection.submit([listen, listen], token: "test-only") { next.resume(with: $0) }
        }
        try await withCheckedThrowingContinuation { (next: CheckedContinuation<Void, Error>) in
            connection.clearPlayingNow(token: "test-only") { next.resume(with: $0) }
        }
        for (message, reason) in [
            (
                "The listens were rejected because your MetaBrainz account does not have a verified email address.",
                ListenBrainz.HTTPError.Reason.unverifiedEmail
            ),
            ("User account is paused and is currently not accepting listens.", .pausedAccount),
            ("Invalid authorization token.", .invalidToken),
            ("Access denied.", .other),
        ] {
            let body = try JSONSerialization.data(withJSONObject: ["code": 401, "error": message])
            CapturingURLProtocol.respond = { _ in (401, [:], body) }
            do {
                try await withCheckedThrowingContinuation { (next: CheckedContinuation<Void, Error>) in
                    connection.submit([listen], token: "test-only") { next.resume(with: $0) }
                }
                throw CheckError.failed("HTTP 401 was treated as a success")
            } catch let error as ListenBrainz.HTTPError {
                try require(error.statusCode == 401 && error.reason == reason, "HTTP 401 reason was misclassified")
            }
        }
        CapturingURLProtocol.respond = { _ in (429, ["X-RateLimit-Reset-In": "15"], Data()) }
        do {
            try await withCheckedThrowingContinuation { (next: CheckedContinuation<Void, Error>) in
                connection.submit([listen], token: "test-only") { next.resume(with: $0) }
            }
            throw CheckError.failed("Rate limit response was treated as a success")
        } catch let error as ListenBrainz.HTTPError {
            try require(error.statusCode == 429 && error.retryAfter == 15, "Rate limit timing was discarded")
        }
    }

    static func requestBody(_ request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var body = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            body.append(contentsOf: buffer.prefix(count))
        }
        return body
    }
}
