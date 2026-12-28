//
//  NetworkStoreTests.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 16/12/26.
//

import Foundation
import Testing
@testable import NetLens

struct NetworkStoreTests {
    @Test func evictsOldestWhenCapacityIsReached() async {
        let store = NetworkStore(capacity: 3)
        let paths = ["/1", "/2", "/3", "/4", "/5"]
        for path in paths {
            await store.insert(.stub(path: path))
        }

        let stored = await store.transactions.map { $0.request.url?.path }
        #expect(stored == ["/5", "/4", "/3"])
    }

    @Test func finishesTransactionByID() async throws {
        let store = NetworkStore(capacity: 5)
        let transaction = HTTPTransaction.stub(path: "/users")
        await store.insert(transaction)

        await store.finish(id: transaction.id, response: .stub(status: 404), errorDescription: nil, endDate: Date())

        let stored = try #require(await store.transactions.first)
        #expect(stored.isCompleted)
        #expect(stored.response?.statusCode == 404)
        #expect(stored.duration != nil)
    }

    @Test func ignoresFinishForEvictedTransaction() async {
        let store = NetworkStore(capacity: 1)
        let evicted = HTTPTransaction.stub(path: "/old")
        await store.insert(evicted)
        await store.insert(.stub(path: "/new"))

        await store.finish(id: evicted.id, response: .stub(status: 200), errorDescription: nil, endDate: Date())

        let stored = await store.transactions
        #expect(stored.count == 1)
        #expect(stored.first?.isCompleted == false)
    }

    @Test func truncatesPayloadsAboveLimit() async throws {
        let store = NetworkStore(capacity: 5, maxPayloadBytes: 4)
        let transaction = HTTPTransaction.stub(path: "/upload", body: Data("123456".utf8))
        await store.insert(transaction)
        await store.finish(
            id: transaction.id,
            response: .stub(status: 200, body: Data("abc".utf8)),
            errorDescription: nil,
            endDate: Date()
        )

        let stored = try #require(await store.transactions.first)
        #expect(stored.request.body.isTruncated)
        #expect(stored.request.body.data == nil)
        #expect(stored.request.body.byteCount == 6)
        #expect(stored.response?.body.isTruncated == false)
        #expect(stored.response?.body.data == Data("abc".utf8))
    }

    @Test func recordedEventsAreAppliedInOrder() async throws {
        let store = NetworkStore(capacity: 5)
        let updates = await store.updates()
        let transaction = HTTPTransaction.stub(path: "/ordered")

        store.record(.started(transaction))
        store.record(.finished(id: transaction.id, response: .stub(status: 201), errorDescription: nil, endDate: Date()))

        for await snapshot in updates where snapshot.first?.isCompleted == true {
            #expect(snapshot.first?.response?.statusCode == 201)
            break
        }
    }

    @Test func clearRemovesEverything() async {
        let store = NetworkStore(capacity: 3)
        await store.insert(.stub(path: "/a"))
        await store.clear()
        await store.insert(.stub(path: "/b"))

        let stored = await store.transactions.map { $0.request.url?.path }
        #expect(stored == ["/b"])
    }
}

extension HTTPTransaction {
    static func stub(path: String, body: Data? = nil) -> HTTPTransaction {
        let request = URLRequest(url: URL(string: "https://api.netlens.test\(path)")!)
        return HTTPTransaction(request: .init(request, body: body))
    }
}

extension HTTPTransaction.Response {
    static func stub(status: Int, body: Data? = nil) -> Self {
        let response = HTTPURLResponse(
            url: URL(string: "https://api.netlens.test")!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: nil
        )!
        return .init(response, body: .init(data: body))
    }
}
