import SwiftUI

struct ContentView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "music.note")
                .font(.system(size: 64))
            Text("Lecteur MP3")
                .font(.largeTitle)
                .bold()
            Text("Ça marche ! La chaîne de compilation fonctionne.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
    }
}
