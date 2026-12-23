import AppKit

MainActor.assumeIsolated {
    let delegate = AppDelegate()
    NSApplication.shared.delegate = delegate
    // `delegate` est une référence faible : `withExtendedLifetime` garde l'objet pendant toute l'exécution.
    withExtendedLifetime(delegate) { NSApplication.shared.run() }
}
