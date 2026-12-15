import SwiftUI

struct ContentView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "terminal")
                .imageScale(.large)
                .font(.system(size: 48))
            Text("Hello, World!")
                .font(.title)
        }
        .padding()
    }
}

#Preview {
    ContentView()
}
