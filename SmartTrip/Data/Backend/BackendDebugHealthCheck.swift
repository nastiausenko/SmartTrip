#if DEBUG
    import Foundation

    @MainActor
    final class BackendDebugHealthCheck {
        private var hasRun = false

        func runIfRequested(using client: BackendHTTPClient) async {
            guard !hasRun, ProcessInfo.processInfo.environment["SMARTTRIP_BACKEND_HEALTH_CHECK"] == "1" else {
                return
            }
            hasRun = true
            do {
                let text = try await client.text(path: "/healthz", requiresAuthorization: false)
                guard text.trimmingCharacters(in: .whitespacesAndNewlines) == "Healthy" else {
                    print("[Backend] GET /healthz: unexpected text response")
                    return
                }
                print("[Backend] GET /healthz: Healthy")
            } catch is CancellationError {
                print("[Backend] GET /healthz: cancelled")
            } catch {
                print("[Backend] GET /healthz: \(error.localizedDescription)")
            }
        }
    }
#endif
