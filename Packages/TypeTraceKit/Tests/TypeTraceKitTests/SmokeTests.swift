import Testing
@testable import TypeTraceKit

@Test func schemaVersionIsPositive() {
    #expect(TypeTraceKit.schemaVersion > 0)
}
