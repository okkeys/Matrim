import Foundation

struct StudioRelease: Decodable {
    let tag_name: String
    let draft: Bool
    let prerelease: Bool

    static let endpoint = URL(string: "https://api.github.com/repos/okkeys/Matrim/releases/latest")!

    static func version(_ label: String) -> [Int]? {
        let value = label.hasPrefix("v") ? label.dropFirst() : label[...]
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
            parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } })
        else { return nil }
        let numbers = parts.compactMap { Int($0) }
        return numbers.count == 3 ? numbers : nil
    }

    func updateURL(installed: String) throws -> URL? {
        guard !draft, !prerelease, let latest = Self.version(tag_name), let current = Self.version(installed)
        else {
            throw URLError(.cannotParseResponse)
        }
        guard current.lexicographicallyPrecedes(latest) else { return nil }
        let version = latest.map(String.init).joined(separator: ".")
        let tag = tag_name.hasPrefix("v") ? "v" + version : version
        guard tag == tag_name else { throw URLError(.cannotParseResponse) }
        return URL(string: "https://github.com/okkeys/Matrim/releases/tag/" + tag)
    }

    static func check(installed: String) async throws -> URL? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 18
        let session = URLSession(configuration: configuration, delegate: NoReleaseRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: endpoint)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Matrim-Studio", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == endpoint, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 1_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return try JSONDecoder().decode(Self.self, from: data).updateURL(installed: installed)
    }
}

private final class NoReleaseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
