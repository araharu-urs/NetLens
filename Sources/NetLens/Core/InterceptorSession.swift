//
//  InterceptorSession.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 16/12/26.
//

import Foundation
import os

/// Forwards intercepted requests upstream. With mirroring on, each app session gets an upstream session
/// with a copy of its configuration, so its timeouts, cache, cookies and TLS settings still apply (ADR-029).
final class InterceptorSession: Sendable {
    static let shared = InterceptorSession(configuration: .default, mirrorsAppSessions: true)

    private let router = Router()
    private let session: URLSession
    private let mirrors: OSAllocatedUnfairLock<SessionMirrors>?

    init(configuration: URLSessionConfiguration, mirrorsAppSessions: Bool = false) {
        let configuration = configuration.copy() as! URLSessionConfiguration
        configuration.protocolClasses = configuration.protocolClasses?.filter {
            ObjectIdentifier($0) != ObjectIdentifier(NetworkInterceptorProtocol.self)
        }
        session = URLSession(configuration: configuration, delegate: router, delegateQueue: nil)
        mirrors = mirrorsAppSessions ? OSAllocatedUnfairLock(initialState: SessionMirrors()) : nil
    }

    func start(_ request: URLRequest, for loader: NetworkInterceptorProtocol, from appTask: URLSessionTask?) -> URLSessionDataTask {
        let upstream = appTask.flatMap(mirror(for:)) ?? self
        let task = upstream.session.dataTask(with: request)
        upstream.router.register(loader, for: task)
        task.resume()
        return task
    }

    private func mirror(for appTask: URLSessionTask) -> InterceptorSession? {
        guard let mirrors, let appSession = Self.session(of: appTask) else { return nil }
        let (upstream, evicted) = mirrors.withLock { $0.upstream(for: appSession) }
        evicted?.session.finishTasksAndInvalidate()
        return upstream
    }

    /// `URLSessionTask` has no public link to its session; without the undocumented `session` key we fall back to `.default`.
    private static func session(of task: URLSessionTask) -> URLSession? {
        guard task.responds(to: NSSelectorFromString("session")) else { return nil }
        return task.value(forKey: "session") as? URLSession
    }
}

/// Bounded so apps that create a session per request don't accumulate upstream sessions.
struct SessionMirrors: Sendable {
    private struct Entry: Sendable {
        weak var appSession: URLSession?
        let upstream: InterceptorSession
    }

    static let capacity = 8

    private var entries: [ObjectIdentifier: Entry] = [:]
    private var order: [ObjectIdentifier] = []

    mutating func upstream(for appSession: URLSession) -> (InterceptorSession, evicted: InterceptorSession?) {
        let key = ObjectIdentifier(appSession)
        if let entry = entries[key], entry.appSession === appSession {
            order.removeAll { $0 == key }
            order.append(key)
            return (entry.upstream, nil)
        }

        var evicted = entries[key]?.upstream
        let upstream = InterceptorSession(configuration: appSession.configuration)
        entries[key] = Entry(appSession: appSession, upstream: upstream)
        order.removeAll { $0 == key }
        order.append(key)
        if order.count > Self.capacity {
            evicted = entries.removeValue(forKey: order.removeFirst())?.upstream
        }
        return (upstream, evicted)
    }
}

private final class Router: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let loaders = OSAllocatedUnfairLock<[Int: NetworkInterceptorProtocol]>(initialState: [:])

    func register(_ loader: NetworkInterceptorProtocol, for task: URLSessionTask) {
        loaders.withLock { $0[task.taskIdentifier] = loader }
    }

    private func loader(for task: URLSessionTask) -> NetworkInterceptorProtocol? {
        loaders.withLock { $0[task.taskIdentifier] }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        loader(for: dataTask)?.didReceive(response)
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        loader(for: dataTask)?.didLoad(data)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        loader(for: task)?.didRedirect(response, to: request)
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard let loader = loader(for: task) else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        loader.didReceive(challenge, completionHandler: completionHandler)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let loader = loaders.withLock { $0.removeValue(forKey: task.taskIdentifier) }
        loader?.didComplete(with: error)
    }
}
