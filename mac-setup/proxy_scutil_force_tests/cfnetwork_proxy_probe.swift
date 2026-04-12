#!/usr/bin/env swift

import CFNetwork
import Dispatch
import Foundation

struct ProbeOptions {
    var fetch = false
    var timeout: TimeInterval = 10
    var urls: [URL] = []
}

private let systemProxyKeys = [
    kCFNetworkProxiesHTTPEnable as String,
    kCFNetworkProxiesHTTPProxy as String,
    kCFNetworkProxiesHTTPPort as String,
    kCFNetworkProxiesHTTPSEnable as String,
    kCFNetworkProxiesHTTPSProxy as String,
    kCFNetworkProxiesHTTPSPort as String,
    kCFNetworkProxiesSOCKSEnable as String,
    kCFNetworkProxiesSOCKSProxy as String,
    kCFNetworkProxiesSOCKSPort as String,
    kCFNetworkProxiesProxyAutoConfigEnable as String,
    kCFNetworkProxiesProxyAutoConfigURLString as String,
    kCFNetworkProxiesProxyAutoDiscoveryEnable as String,
    kCFNetworkProxiesExceptionsList as String,
    kCFNetworkProxiesExcludeSimpleHostnames as String,
]

private let defaultProbeURLs = [
    URL(string: "http://example.com")!,
    URL(string: "https://example.com")!,
]

func parseOptions() -> ProbeOptions {
    var options = ProbeOptions()
    var args = Array(CommandLine.arguments.dropFirst())

    while let arg = args.first {
        args.removeFirst()

        switch arg {
        case "--fetch":
            options.fetch = true
        case "--timeout":
            guard let value = args.first, let timeout = TimeInterval(value) else {
                fputs("Expected numeric value after --timeout\n", stderr)
                exit(2)
            }
            args.removeFirst()
            options.timeout = timeout
        default:
            guard let url = URL(string: arg), url.scheme != nil else {
                fputs("Invalid URL: \(arg)\n", stderr)
                exit(2)
            }
            options.urls.append(url)
        }
    }

    if options.urls.isEmpty {
        options.urls = defaultProbeURLs
    }

    return options
}

func printSystemProxySettings() -> NSDictionary {
    let settings = (CFNetworkCopySystemProxySettings()?.takeRetainedValue() as NSDictionary?) ?? [:]
    print("== CFNetwork system proxy settings ==")
    if settings.count == 0 {
        print("(empty)")
        return settings
    }

    for key in systemProxyKeys where settings[key] != nil {
        print("\(key)=\(settings[key]!)")
    }

    let extraKeys = settings.allKeys.compactMap { $0 as? String }.sorted().filter { !systemProxyKeys.contains($0) }
    if !extraKeys.isEmpty {
        print("extra_keys=\(extraKeys.joined(separator: ","))")
    }

    return settings
}

func printProxyPlan(for url: URL, settings: NSDictionary) {
    print("")
    print("== Proxy plan for \(url.absoluteString) ==")

    let cfURL = url as CFURL
    let cfSettings = settings as CFDictionary
    let proxies = CFNetworkCopyProxiesForURL(cfURL, cfSettings).takeRetainedValue() as NSArray

    if proxies.count == 0 {
        print("(no proxies returned)")
        return
    }

    for (index, item) in proxies.enumerated() {
        guard let proxy = item as? [String: Any] else {
            print("[\(index)] \(item)")
            continue
        }

        let type = proxy[kCFProxyTypeKey as String] as? String ?? "<unknown>"
        let host = proxy[kCFProxyHostNameKey as String] as? String ?? "-"
        let port = proxy[kCFProxyPortNumberKey as String] ?? "-"
        let pacURL = proxy[kCFProxyAutoConfigurationURLKey as String] ?? "-"
        print("[\(index)] type=\(type) host=\(host) port=\(port) pac=\(pacURL)")
    }
}

func fetch(_ url: URL, timeout: TimeInterval) {
    print("")
    print("== URLSession fetch \(url.absoluteString) ==")

    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = timeout
    configuration.timeoutIntervalForResource = timeout
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.urlCache = nil

    let session = URLSession(configuration: configuration)
    var components = URLComponents(url: url, resolvingAgainstBaseURL: false) ?? URLComponents()
    var queryItems = components.queryItems ?? []
    queryItems.append(URLQueryItem(name: "cfnetwork_probe_ts", value: String(Int(Date().timeIntervalSince1970))))
    components.queryItems = queryItems
    let fetchURL = components.url ?? url

    var request = URLRequest(url: fetchURL)
    request.timeoutInterval = timeout
    request.cachePolicy = .reloadIgnoringLocalCacheData
    request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
    request.setValue("no-cache", forHTTPHeaderField: "Pragma")

    let semaphore = DispatchSemaphore(value: 0)
    var statusLine = "error=(no result)"

    let task = session.dataTask(with: request) { data, response, error in
        defer { semaphore.signal() }

        if let error {
            statusLine = "error=\(error.localizedDescription)"
            return
        }

        if let http = response as? HTTPURLResponse {
            statusLine = "status=\(http.statusCode) bytes=\(data?.count ?? 0)"
            return
        }

        statusLine = "response=\(String(describing: response)) bytes=\(data?.count ?? 0)"
    }

    task.resume()
    _ = semaphore.wait(timeout: .now() + timeout + 2)
    print(statusLine)
    session.finishTasksAndInvalidate()
}

let options = parseOptions()
let settings = printSystemProxySettings()

for url in options.urls {
    printProxyPlan(for: url, settings: settings)
    if options.fetch {
        fetch(url, timeout: options.timeout)
    }
}
