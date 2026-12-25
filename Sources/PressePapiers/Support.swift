import AppKit
import Carbon.HIToolbox
import CryptoKit
import Noyau

extension Data {
    var sha256: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}

/// Journal de diagnostic. Il ne contient jamais le contenu des copies.
enum Log {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Presse-papiers.log")

    static func write(_ line: String) {
        let data = Data("\(Date().formatted(.iso8601)) \(line)\n".utf8)
        guard let handle = try? FileHandle(forWritingTo: url) else {
            try? data.write(to: url)
            return
        }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }
}

/// Un script de l'app qui prend le relais une fois l'app fermée.
enum Script {
    /// Le script reçoit le numéro de processus de l'app, son chemin, puis `arguments`.
    static func run(_ name: String, _ arguments: [String]) throws {
        guard let script = Bundle.main.url(forResource: name, withExtension: "sh") else { throw CocoaError(.fileNoSuchFile) }
        // Lu dans l'app signée et transmis à bash : aucune copie sur le disque, et l'app peut être déplacée entre-temps.
        let content = try String(contentsOf: script, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", content, name + ".sh", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath] + arguments
        // Des variables d'environnement peuvent changer ce que bash exécute : ne transmettre que le nécessaire.
        let kept = ["USER", "LOGNAME", "TMPDIR", "__CF_USER_TEXT_ENCODING"]
        process.environment = ProcessInfo.processInfo.environment.filter { kept.contains($0.key) }
            .merging(["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}

/// Raccourci global. L'API Carbon est la seule qui n'exige aucune autorisation.
@MainActor
final class HotKey {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void
    private let id: UInt32
    private static var lastID: UInt32 = 0

    /// `nil` si une autre app a déjà réservé ce raccourci.
    init?(_ shortcut: Shortcut, action: @escaping () -> Void) {
        self.action = action
        Self.lastID += 1
        id = Self.lastID
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, data in
            guard let data else { return OSStatus(eventNotHandledErr) }
            var pressed = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            let hotKey = Unmanaged<HotKey>.fromOpaque(data).takeUnretainedValue()
            return MainActor.assumeIsolated {
                // Chaque raccourci a son gestionnaire : laisser passer ceux des autres.
                guard pressed.id == hotKey.id else { return OSStatus(eventNotHandledErr) }
                hotKey.action()
                return noErr
            }
        }, 1, &spec, pointer, &handler)
        let signs: [(Shortcut.Modifiers, Int)] = [(.command, cmdKey), (.shift, shiftKey), (.option, optionKey), (.control, controlKey)]
        let modifiers = signs.filter { shortcut.modifiers.contains($0.0) }.reduce(0) { $0 | $1.1 }
        let hotKeyID = EventHotKeyID(signature: OSType(0x50505052), id: id)
        let status = RegisterEventHotKey(UInt32(shortcut.keyCode), UInt32(modifiers), hotKeyID, GetApplicationEventTarget(), 0, &hotKey)
        guard status == noErr else {
            if let handler { RemoveEventHandler(handler) }
            return nil
        }
    }

    /// À appeler avant d'abandonner l'objet : Carbon en garde une référence.
    func invalidate() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
    }
}

enum SystemSettings {
    /// L'adresse directe de la page n'est pas garantie depuis macOS 27.3 : à défaut, on ouvre la section.
    static func openPastePermission() {
        // Fait apparaître l'app dans la liste des autorisations.
        _ = CGRequestPostEventAccess()
        let addresses = ["x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
                         "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"]
        for address in addresses {
            if let url = URL(string: address), NSWorkspace.shared.open(url) { return }
        }
    }
}
