import DiffdeskDesign
import SwiftUI

struct StackMap: View {
    let space: Workspace
    var dismiss: () -> Void = {}

    var body: some View {
        StackTimeline(space.stack, current: space.current.session.source.pull?.url, refresh: {
            Task { await space.loadStack(force: true) }
        }, copy: {
            CopyLinks.copy(space.stack)
        }) { pull in
            dismiss()
            space.open(pull)
        }
    }
}
