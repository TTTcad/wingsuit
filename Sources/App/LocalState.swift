import SwiftUI

/// State that belongs to one view, such as "is the pointer over this button".
///
/// It behaves exactly like SwiftUI's `@State` and is stored by SwiftUI in the
/// same way. It exists because, in the newest macOS SDK, writing `@State`
/// needs a compiler plug-in that ships only with Xcode; this wrapper uses the
/// underlying `State` type directly, so the app also builds with Apple's
/// Command Line Tools alone.
@propertyWrapper
struct LocalState<Value>: DynamicProperty {
    private var storage: State<Value>

    init(wrappedValue: Value) {
        storage = State(initialValue: wrappedValue)
    }

    var wrappedValue: Value {
        get { storage.wrappedValue }
        nonmutating set { storage.wrappedValue = newValue }
    }

    var projectedValue: Binding<Value> {
        storage.projectedValue
    }
}
