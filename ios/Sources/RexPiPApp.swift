/**
 * [INPUT]: depends on SwiftUI and ContentView
 * [OUTPUT]: exports RexPiPApp SwiftUI @main entrypoint
 * [POS]: Application root lifecycle entry in ios/Sources/
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */

import SwiftUI

@main
struct RexPiPApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
