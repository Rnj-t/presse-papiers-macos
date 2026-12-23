import CoreGraphics
import Foundation

// Passe l'écran de la machine de compilation dans son meilleur mode Retina, pour des captures nettes.
let display = CGMainDisplayID()
let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
let modes = (CGDisplayCopyAllDisplayModes(display, options) as? [CGDisplayMode]) ?? []
for mode in modes { print("\(mode.width)x\(mode.height) pixels \(mode.pixelWidth)x\(mode.pixelHeight)") }
let retina = modes.filter { $0.pixelWidth == 2 * $0.width && $0.width >= 1200 }
let best = retina.min { $0.width < $1.width } ?? modes.filter { $0.width >= 1400 }.min { $0.width < $1.width }
if let best {
    // Un simple CGDisplaySetDisplayMode serait annulé à la fin de ce script.
    var config: CGDisplayConfigRef?
    CGBeginDisplayConfiguration(&config)
    CGConfigureDisplayWithDisplayMode(config, display, best, nil)
    print("choisi : \(best.width)x\(best.height) ->", CGCompleteDisplayConfiguration(config, .forSession).rawValue)
}
