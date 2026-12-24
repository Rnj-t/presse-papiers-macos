import CoreGraphics
import Foundation

// Tire le panneau rapide ouvert par plusieurs endroits et vérifie qu'il suit le curseur, ou ne bouge pas.
func panel() -> CGRect? {
    let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    return windows.lazy
        .filter { $0[kCGWindowOwnerPID as String] as? Int32 == pid }
        .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
        .first { $0.width == 860 }
}

func mouse(_ type: CGEventType, _ point: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(30_000)
}

func fail(_ message: String) -> Never {
    print("Échec : \(message)")
    exit(1)
}

let pgrep = Process(), pipe = Pipe()
pgrep.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
pgrep.arguments = ["-x", "PressePapiers"]
pgrep.standardOutput = pipe
try pgrep.run()
let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
guard let pid = Int32(output.trimmingCharacters(in: .whitespacesAndNewlines)) else { fail("app introuvable") }
guard let height = panel()?.height else { fail("panneau rapide introuvable") }

/// Le point est mesuré depuis le coin en haut à gauche de la fenêtre.
let places: [(name: String, point: CGPoint, moves: Bool)] = [
    ("loupe", CGPoint(x: 57, y: 56), true),
    ("bas du panneau", CGPoint(x: 600, y: height - 111), true),
    ("pile", CGPoint(x: 62, y: height - 56), true),
    ("champ de recherche", CGPoint(x: 300, y: 56), false),
    ("liste", CGPoint(x: 200, y: 260), false)
]
var step: CGFloat = 60
for place in places {
    guard let before = panel() else { fail("panneau fermé avant : \(place.name)") }
    let start = CGPoint(x: before.minX + place.point.x, y: before.minY + place.point.y)
    mouse(.mouseMoved, start)
    mouse(.leftMouseDown, start)
    for i in 1...12 { mouse(.leftMouseDragged, CGPoint(x: start.x + step * CGFloat(i) / 12, y: start.y)) }
    mouse(.leftMouseUp, CGPoint(x: start.x + step, y: start.y))
    usleep(500_000)
    guard let after = panel() else { fail("panneau fermé après : \(place.name)") }
    let moved = after.minX - before.minX
    print("\(place.name) : déplacé de \(moved)")
    if place.moves ? abs(moved - step) > 15 : moved != 0 { fail(place.name) }
    if place.moves { step = -step }
}
print("Panneau déplacé au curseur")
