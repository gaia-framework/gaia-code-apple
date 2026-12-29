import GaiaSDK

/// All three reads succeeded for this task's current authority. A missing
/// draft scope permits legacy file editing but never local draft recovery.
struct EditorVersion {
    let session: CodeSession
    let file: CodeFile
    let access: CodeCapabilities
    let scope: EditorDraftScope?
}
