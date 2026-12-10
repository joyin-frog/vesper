import Foundation
import XCTest
@testable import Vesper

final class AppVersionTests: XCTestCase {
    func testAuthorizationUsesTheBuiltApplicationsVersion() throws {
        let version = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let build = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        XCTAssertFalse(version.isEmpty)
        XCTAssertFalse(build.isEmpty)
        let client = JellyfinClient(address: URL(string: "https://media.example.test")!, deviceID: "test-device")
        XCTAssertTrue(client.authorization.contains("Version=\"\(version)\""))
        XCTAssertEqual(AppVersion.build, build)
    }
}
