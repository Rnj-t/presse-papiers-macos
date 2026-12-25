// Clique sur un bouton d'une app, par son nom ou son identifiant : swift Outils/cliquer.swift <processus> <bouton>
import ApplicationServices
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 3, let pid = pid_t(arguments[1]) else { fatalError("Usage : cliquer.swift processus bouton") }
let wanted = arguments[2]
let app = AXUIElementCreateApplication(pid)
// Un bouton qui ouvre une alerte ne répond qu'à sa fermeture : ne pas l'attendre.
AXUIElementSetMessagingTimeout(app, 3)

func read(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

var seen: [String] = []
func find(_ element: AXUIElement, depth: Int = 0) -> AXUIElement? {
    let role = read(element, kAXRoleAttribute) as? String ?? "?"
    let names = [kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute].compactMap { read(element, $0) as? String }
    seen.append(String(repeating: " ", count: depth) + role + " " + names.filter { !$0.isEmpty }.joined(separator: " | "))
    if role == kAXButtonRole, names.contains(wanted) { return element }
    guard depth < 40 else { return nil }
    for child in read(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
        if let found = find(child, depth: depth + 1) { return found }
    }
    return nil
}

for _ in 0..<10 {
    seen = []
    for window in read(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
        guard let button = find(window) else { continue }
        AXUIElementSetMessagingTimeout(button, 2)
        let result = AXUIElementPerformAction(button, kAXPressAction as CFString)
        guard result == .success || result == .cannotComplete else {
            print("Clic refusé (\(result.rawValue)) : \(wanted)")
            exit(1)
        }
        print("Clic : \(wanted)")
        exit(0)
    }
    sleep(1)
}
print("Bouton introuvable : \(wanted). Accès autorisé : \(AXIsProcessTrusted()). Éléments vus :\n" + seen.joined(separator: "\n"))
exit(1)
