import AppKit
import CryptoKit
import Network

struct WebTrack {
    let uri: String
    let title: String
    let artist: String
    let artworkURL: URL?
}

/// Spotify Web API, used only to preview the next / previous song while swiping.
/// Needs the Client ID of a (free) Spotify developer app whose redirect URI is `redirectURI`.
/// Sign-in uses the PKCE flow with a one-shot local server catching the redirect.
@MainActor
final class SpotifyWebAPI {
    static let redirectURI = "http://127.0.0.1:8975/callback"
    private static let port: NWEndpoint.Port = 8975
    private static let scopes = "user-read-playback-state user-read-currently-playing user-read-recently-played"

    var onConnectionChange: ((Bool) -> Void)?

    private var accessToken: String?
    private var accessTokenExpiry = Date.distantPast
    private var listener: NWListener?
    private var pendingVerifier: String?
    private var pendingState: String?
    private var imageCache: [URL: NSImage] = [:]

    var clientID: String? {
        get { UserDefaults.standard.string(forKey: "spotifyClientID") }
        set { UserDefaults.standard.set(newValue, forKey: "spotifyClientID") }
    }

    var isConnected: Bool { clientID != nil && refreshToken != nil }

    // MARK: - Sign in

    func connect(clientID: String) {
        self.clientID = clientID
        let verifier = Self.randomString(length: 64)
        let state = Self.randomString(length: 16)
        pendingVerifier = verifier
        pendingState = state
        startCallbackServer()

        var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: Self.challenge(for: verifier)),
            URLQueryItem(name: "scope", value: Self.scopes),
            URLQueryItem(name: "state", value: state),
        ]
        NSWorkspace.shared.open(components.url!)
    }

    func disconnect() {
        refreshToken = nil
        accessToken = nil
        onConnectionChange?(false)
    }

    private func startCallbackServer() {
        listener?.cancel()
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: Self.port)
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters) else {
            NSLog("TouchBarWave: couldn't open port \(Self.port) for the Spotify sign-in")
            return
        }
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .main)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
                MainActor.assumeIsolated {
                    let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                    let body: String
                    switch self?.handleCallback(request) {
                    case true?: body = "<h2>TouchBarWave is connected to Spotify. You can close this tab.</h2>"
                    case false?: body = "<h2>Spotify sign-in failed. Try again from the menu bar icon.</h2>"
                    case nil: body = ""
                    }
                    let response = "HTTP/1.1 \(body.isEmpty ? "404 Not Found" : "200 OK")\r\n"
                        + "Content-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                    connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                }
            }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    /// nil if this isn't the redirect (e.g. a favicon request); otherwise whether sign-in can proceed.
    private func handleCallback(_ request: String) -> Bool? {
        guard let line = request.split(separator: "\r\n").first else { return nil }
        let parts = line.split(separator: " ")
        guard parts.count >= 2, parts[1].hasPrefix("/callback"),
              let components = URLComponents(string: "http://127.0.0.1" + parts[1])
        else { return nil }

        listener?.cancel()
        listener = nil
        let items = components.queryItems ?? []
        guard let code = items.first(where: { $0.name == "code" })?.value,
              items.first(where: { $0.name == "state" })?.value == pendingState,
              let verifier = pendingVerifier
        else { return false }

        Task {
            let ok = await requestToken([
                "grant_type": "authorization_code",
                "code": code,
                "redirect_uri": Self.redirectURI,
                "client_id": clientID ?? "",
                "code_verifier": verifier,
            ])
            onConnectionChange?(ok)
        }
        return true
    }

    // MARK: - Tokens

    /// The refresh token lives in Application Support (owner-only file) so it survives rebuilds of the ad-hoc signed app.
    private static let tokenFile: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TouchBarWave", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("spotify-refresh-token")
    }()

    private var refreshToken: String? {
        get { try? String(contentsOf: Self.tokenFile, encoding: .utf8) }
        set {
            if let newValue {
                try? newValue.write(to: Self.tokenFile, atomically: true, encoding: .utf8)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.tokenFile.path)
            } else {
                try? FileManager.default.removeItem(at: Self.tokenFile)
            }
        }
    }

    private func requestToken(_ form: [String: String]) async -> Bool {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = body.percentEncodedQuery?.data(using: .utf8)

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = json["access_token"] as? String
        else { return false }
        accessToken = token
        accessTokenExpiry = Date().addingTimeInterval((json["expires_in"] as? Double ?? 3600) - 60)
        if let refresh = json["refresh_token"] as? String { refreshToken = refresh }
        return true
    }

    private func validToken() async -> String? {
        if let accessToken, Date() < accessTokenExpiry { return accessToken }
        guard let refreshToken, let clientID else { return nil }
        let ok = await requestToken(["grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": clientID])
        return ok ? accessToken : nil
    }

    // MARK: - Data

    private func get(_ path: String) async -> [String: Any]? {
        guard let token = await validToken() else { return nil }
        var request = URLRequest(url: URL(string: "https://api.spotify.com/v1" + path)!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// Next = first song in the queue; previous = most recently played song that isn't the current one.
    func neighbors(of currentURI: String?) async -> (previous: WebTrack?, next: WebTrack?) {
        let queue = await get("/me/player/queue")?["queue"] as? [[String: Any]] ?? []
        let recent = await get("/me/player/recently-played?limit=10")?["items"] as? [[String: Any]] ?? []
        let next = queue.lazy.compactMap(Self.track).first
        let previous = recent.lazy
            .compactMap { ($0["track"] as? [String: Any]).flatMap(Self.track) }
            .first { $0.uri != currentURI }
        return (previous, next)
    }

    func image(at url: URL) async -> NSImage? {
        if let cached = imageCache[url] { return cached }
        guard let (data, _) = try? await URLSession.shared.data(from: url), let image = NSImage(data: data) else { return nil }
        imageCache[url] = image
        return image
    }

    private static func track(_ json: [String: Any]) -> WebTrack? {
        guard let uri = json["uri"] as? String, let name = json["name"] as? String else { return nil }
        let artists = (json["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
        let show = (json["show"] as? [String: Any])?["name"] as? String  // podcast episodes
        let images = ((json["album"] as? [String: Any])?["images"] ?? json["images"]) as? [[String: Any]] ?? []
        // Smallest image that's still sharp at Touch Bar size.
        let image = images
            .sorted { ($0["width"] as? Int ?? 0) < ($1["width"] as? Int ?? 0) }
            .first { ($0["width"] as? Int ?? 0) >= 64 } ?? images.first
        return WebTrack(
            uri: uri,
            title: name,
            artist: artists.isEmpty ? (show ?? "") : artists.joined(separator: ", "),
            artworkURL: (image?["url"] as? String).flatMap(URL.init(string:))
        )
    }

    // MARK: - PKCE helpers

    private static func randomString(length: Int) -> String {
        let characters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<length).map { _ in characters.randomElement()! })
    }

    private static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
