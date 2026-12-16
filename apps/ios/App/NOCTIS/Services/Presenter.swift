import SafariServices
import SwiftUI
import UIKit

/// Finds the screen on top, for the system sign-in sheets that must be presented from a view controller.
@MainActor
enum Presenter {
    static var top: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.filter { $0.activationState == .foregroundActive }
        let window = (active.isEmpty ? scenes : active).flatMap(\.windows).first(where: \.isKeyWindow)
        var controller = window?.rootViewController
        while let next = controller?.presentedViewController { controller = next }
        return controller
    }
}

/// A web page shown in Safari's own view, inside the app: where the owner signs in to Google for Calendar and Gmail.
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    let onClose: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onClose: onClose) }

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let configuration = SFSafariViewController.Configuration()
        configuration.entersReaderIfAvailable = false
        let controller = SFSafariViewController(url: url, configuration: configuration)
        controller.dismissButtonStyle = .close
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}

    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let onClose: () -> Void
        init(onClose: @escaping () -> Void) { self.onClose = onClose }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) { onClose() }
    }
}

/// A link to open in Safari's view: the explainer that comes before it uses the same value.
struct WebLink: Identifiable, Equatable {
    let id = UUID()
    let url: URL
}
