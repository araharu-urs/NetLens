//
//  URLSessionSwizzlerTests.swift
//  NetLens
//
//  Created by Uriel Rodriguez Sandoval on 16/12/26.
//

import Foundation
import Testing
@testable import NetLens

struct URLSessionSwizzlerTests {
    @Test func injectsInterceptorOnceIntoDefaultAndEphemeral() {
        URLSessionSwizzler.install()
        URLSessionSwizzler.install()

        for configuration in [URLSessionConfiguration.default, .ephemeral] {
            let classes = configuration.protocolClasses ?? []
            let interceptors = classes.filter {
                ObjectIdentifier($0) == ObjectIdentifier(NetworkInterceptorProtocol.self)
            }
            #expect(interceptors.count == 1)
            #expect(classes.first.map(ObjectIdentifier.init) == ObjectIdentifier(NetworkInterceptorProtocol.self))
        }
    }
}
