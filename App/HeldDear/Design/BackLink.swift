import SwiftUI

/// The system back button on every pushed page (design system v4, approved Dec 17, 2026; replaces the hand-drawn
/// back link of Nov 20). The button names the page you came from ("‹ Home", "‹ Everyone", "‹ Anna"), because each
/// page carries its own title for the button on the next page to use. The title itself isn't drawn in the bar: every
/// page already shows its name large. The swipe from the left edge works as the system's own.
struct PageTitle: ViewModifier {
    let title: String

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Brand.page, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                // An empty title view, so the bar shows the back button alone.
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
            }
    }
}

extension View {
    /// The name this page gives the back button on the page pushed after it.
    func pageTitle(_ title: String) -> some View { modifier(PageTitle(title: title)) }
}
