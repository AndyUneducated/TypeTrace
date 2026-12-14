/// TypeTraceKit holds everything that is not UI: the event model, the capture
/// pipeline, storage, analysis and backup. It never touches system input APIs
/// directly, so all of it can be exercised with synthetic events in tests.
public enum TypeTraceKit {
    public static let schemaVersion = 1
}
