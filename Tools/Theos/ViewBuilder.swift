// The iOS 17 SDK uses parameter packs for multi-view blocks. The CLT Swift
// 5.8 compiler can construct the same view groups using partial blocks.
#if compiler(<5.9)
import SwiftUI

extension ViewBuilder {
    static func buildPartialBlock<Content: View>(first: Content) -> Content {
        first
    }

    static func buildPartialBlock<A: View, B: View>(accumulated: A, next: B) -> TupleView<(A, B)> {
        TupleView((accumulated, next))
    }
}
#endif
