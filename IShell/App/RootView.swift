import IShellCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.paired == nil {
            PairView()
        } else {
            DashboardView()
        }
    }
}
