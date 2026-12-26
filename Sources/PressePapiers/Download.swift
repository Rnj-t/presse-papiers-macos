import Foundation

/// Télécharge un fichier en suivant les octets reçus. Essayé seul par `Outils/essayer-telechargement.swift`.
enum Download {
    /// Suit les octets reçus. L'appel vient d'un fil quelconque.
    private final class Progress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let report: @Sendable (Int64) -> Void
        private var observation: NSKeyValueObservation?

        init(report: @escaping @Sendable (Int64) -> Void) { self.report = report }

        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            observation = task.observe(\.countOfBytesReceived) { [report] task, _ in report(task.countOfBytesReceived) }
        }
    }

    static func file(from address: URL, session: URLSession, report: @escaping @Sendable (Int64) -> Void) async throws -> (URL, URLResponse) {
        try await session.download(from: address, delegate: Progress(report: report))
    }
}
