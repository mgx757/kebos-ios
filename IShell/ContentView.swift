import SwiftUI

struct ContentView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "terminal")
                .imageScale(.large)
                .font(.system(size: 48))
            Text("Hello, World!")
                .font(.title)

            TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(spacing: 4) {
                    Text(context.date, format: .dateTime.weekday(.wide).day().month(.wide).year())
                        .font(.headline)
                    Text(context.date, format: .dateTime.hour().minute().second())
                        .font(.system(size: 40, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                }
            }
            .padding(.top, 8)
        }
        .padding()
    }
}

#Preview {
    ContentView()
}
