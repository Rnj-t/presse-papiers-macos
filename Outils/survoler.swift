// Place le pointeur à un point de l'écran, compté depuis le coin haut gauche : swift Outils/survoler.swift 800 490
// Avec « clic » à la fin, clique aussi à cet endroit.
import CoreGraphics
import Foundation

let numbers = CommandLine.arguments.dropFirst().compactMap(Double.init)
guard numbers.count == 2 else { fatalError("Usage : survoler.swift x y [clic]") }
// Deux mouvements : le survol ne se déclenche qu'en entrant dans la zone.
for offset in [6.0, 0.0] {
    let point = CGPoint(x: numbers[0] + offset, y: numbers[1])
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(200_000)
}
if CommandLine.arguments.last == "clic" {
    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: numbers[0], y: numbers[1]), mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(50_000)
    }
}
