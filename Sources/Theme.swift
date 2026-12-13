import SwiftUI

enum AppTheme {
    /// Rouge foncé du bas du dégradé (rouge, vert, bleu : de 0 à 1). Modifie ces nombres pour changer la teinte.
    static let darkRed = Color(red: 0.36, green: 0.03, blue: 0.05)
}

/// Fond de l'app : du noir (en haut) au rouge foncé (en bas).
struct AppBackground: View {
    var body: some View {
        LinearGradient(
            stops: [
                .init(color: .black, location: 0.0),
                .init(color: .black, location: 0.2),
                .init(color: AppTheme.darkRed, location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}

extension View {
    /// Applique le fond en dégradé derrière un écran (listes comprises).
    func appBackground() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(AppBackground())
    }
}
