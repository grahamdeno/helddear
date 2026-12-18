import SwiftUI
import UIKit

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
                // An empty title view with no glass behind it, so the bar shows the back button alone.
                ToolbarItem(placement: .principal) { Text(verbatim: "").accessibilityHidden(true) }
                    .sharedBackgroundVisibility(.hidden)
            }
            .background(BackButtonWords().frame(width: 0, height: 0).accessibilityHidden(true))
            .background(PageTitle.swipeBack)
    }
}

/// iOS 26 draws the back button as a bare chevron. This asks for the full button, so the next page's back button
/// says this page's name ("‹ Home") and VoiceOver reads it.
private struct BackButtonWords: UIViewControllerRepresentable {
    final class Controller: UIViewController {
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply()
        }
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            apply()
        }
        private func apply() {
            var vc: UIViewController? = parent
            while let current = vc, current.parent != nil, !(current.parent is UINavigationController) { vc = current.parent }
            vc?.navigationItem.backButtonDisplayMode = .default
        }
    }
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}
}

extension View {
    /// The name this page gives the back button on the page pushed after it.
    func pageTitle(_ title: String) -> some View { modifier(PageTitle(title: title)) }
}

/// A page that hides the bar (a person's page, over the photo) also loses swiping from the left edge to go back. This turns the swipe back on,
/// only in the navigation stack of a pushed page (Fable N3, Nov 21, 2026). It used to be changed for
/// every navigation controller in the app, flows and sheets included.
private final class SwipeBackDelegate: NSObject, UIGestureRecognizerDelegate {
    static let shared = SwipeBackDelegate()
    weak var navigation: UINavigationController?

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        (navigation?.viewControllers.count ?? 0) > 1
    }
}

private struct SwipeBackEnabler: UIViewControllerRepresentable {
    final class Controller: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let nav = navigationController, let pop = nav.interactivePopGestureRecognizer else { return }
            let delegate = SwipeBackDelegate.shared
            delegate.navigation = nav
            pop.delegate = delegate
            pop.isEnabled = true
        }
    }
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}
}

extension PageTitle {
    static var swipeBack: some View { SwipeBackEnabler().frame(width: 0, height: 0).accessibilityHidden(true) }
}
