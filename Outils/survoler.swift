// Place le pointeur à un point de l'écran, compté depuis le coin haut gauche : swift Outils/survoler.swift 800 490
import CoreGraphics
import Foundation

let numbers = CommandLine.arguments.dropFirst().compactMap(Double.init)
guard numbers.count == 2 else { fatalError("Usage : survoler.swift x y") }
// Deux mouvements : le survol ne se déclenche qu'en entrant dans la zone.
for offset in [6.0, 0.0] {
    let point = CGPoint(x: numbers[0] + offset, y: numbers[1])
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(200_000)
}
