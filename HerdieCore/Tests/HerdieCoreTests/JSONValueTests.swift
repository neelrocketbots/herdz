import Testing
@testable import HerdieCore

@Test func parsesAllKinds() throws {
    let v = try JSONValue(parsing: #"{"a":1,"b":1.5,"c":"x","d":true,"e":null,"f":[1,2],"g":{"h":"i"}}"#)
    #expect(v["a"] == .int(1))
    #expect(v["b"] == .double(1.5))
    #expect(v["c"]?.stringValue == "x")
    #expect(v["d"] == .bool(true))
    #expect(v["e"] == .null)
    #expect(v["f"]?.arrayValue?.count == 2)
    #expect(v["g"]?["h"]?.stringValue == "i")
}

@Test func largeIntegersStayExact() throws {
    let v = try JSONValue(parsing: #"{"ms":1796618234731}"#)
    #expect(v["ms"]?.int64Value == 1_796_618_234_731)
    #expect(try v.serialized() == #"{"ms":1796618234731}"#)
}

@Test func decodesIntoStruct() throws {
    struct P: Decodable, Equatable { let name: String; let n: Int }
    let v = try JSONValue(parsing: #"{"name":"t7","n":3}"#)
    #expect(try v.decode(P.self) == P(name: "t7", n: 3))
}

@Test func mergeReplacesTopLevelKeysOnly() throws {
    let base = try JSONValue(parsing: #"{"a":1,"labels":{"x":"1","y":"2"}}"#)
    let merged = base.merging(["labels": .object(["x": .string("9")]), "b": .int(2)])
    #expect(merged["a"] == .int(1))
    #expect(merged["b"] == .int(2))
    #expect(merged["labels"]?.objectValue == ["x": .string("9")])
}

@Test func mergeIntoNonObjectBecomesPatch() {
    #expect(JSONValue.null.merging(["a": .int(1)]) == .object(["a": .int(1)]))
}
