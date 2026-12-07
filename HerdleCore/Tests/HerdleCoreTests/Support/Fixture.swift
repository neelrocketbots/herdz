import Foundation
import Testing
@testable import HerdleCore

enum Fixture {
    static func text(_ name: String) throws -> String {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }
    static func json(_ name: String) throws -> JSONValue { try JSONValue(parsing: text(name)) }
}
