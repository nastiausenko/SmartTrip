import Foundation

struct BackendConfiguration {
    let baseURL: String?
    let timeout: TimeInterval

    init(baseURL: String?, timeout: TimeInterval = 30) {
        self.baseURL = baseURL
        self.timeout = timeout
    }

    static func live() -> BackendConfiguration {
        let configuredURL = Bundle.main.object(forInfoDictionaryKey: "BackendBaseURL") as? String
        #if DEBUG
            return BackendConfiguration(
                baseURL: ProcessInfo.processInfo.environment["SMARTTRIP_BACKEND_BASE_URL"]
                    ?? configuredURL.flatMap { $0.isEmpty ? nil : $0 }
                    ?? "http://127.0.0.1:5080",
            )
        #else
            return BackendConfiguration(baseURL: configuredURL)
        #endif
    }

    func url(for path: String) throws -> URL {
        guard let baseURL, !baseURL.isEmpty else {
            throw BackendHTTPError.notConfigured
        }
        guard var base = URLComponents(string: baseURL),
              let host = base.host, !host.isEmpty,
              base.user == nil, base.password == nil,
              base.query == nil, base.fragment == nil,
              timeout.isFinite, timeout > 0
        else {
            throw BackendHTTPError.invalidConfiguration
        }
        var allowed = base.scheme == "https"
        #if DEBUG
            allowed = allowed || (base.scheme == "http" && host == "127.0.0.1")
        #endif
        guard allowed else {
            throw BackendHTTPError.invalidConfiguration
        }
        guard let route = URLComponents(string: path),
              path.hasPrefix("/"), !path.hasPrefix("//"),
              route.scheme == nil, route.host == nil, route.fragment == nil,
              !route.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
        else {
            throw BackendHTTPError.invalidPath
        }
        let basePath = base.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        base.path = (basePath.isEmpty ? "" : "/" + basePath) + route.path
        base.queryItems = route.queryItems
        guard let url = base.url else {
            throw BackendHTTPError.invalidConfiguration
        }
        return url
    }
}
