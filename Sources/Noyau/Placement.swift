import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Calcul de la position des panneaux. Coordonnées d'AppKit : l'origine est en bas à gauche.
public enum Placement {
    public enum Edge: String, Sendable { case bottom, left, right }

    /// Le bord où se trouve le Dock, déduit de la place qu'il réserve, ou du pointeur s'il est masqué.
    public static func dockEdge(screen: CGRect, visible: CGRect, mouse: CGPoint) -> Edge {
        if visible.minY - screen.minY > 4 { return .bottom }
        if visible.minX - screen.minX > 4 { return .left }
        if screen.maxX - visible.maxX > 4 { return .right }
        let distances: [(Edge, CGFloat)] = [(.bottom, mouse.y - screen.minY), (.left, mouse.x - screen.minX),
                                            (.right, screen.maxX - mouse.x)]
        return distances.min { $0.1 < $1.1 }!.0
    }

    /// Au-dessus de l'icône cliquée. Le pointeur est sur l'icône au moment du clic : c'est lui qui sert de repère.
    /// S'il est loin du Dock (ouverture au clavier), le panneau est centré le long du Dock.
    public static func besideDock(size: CGSize, screen: CGRect, visible: CGRect, mouse: CGPoint, gap: CGFloat = 8) -> CGPoint {
        let edge = dockEdge(screen: screen, visible: visible, mouse: mouse)
        let hiddenDock: CGFloat = 90
        var origin: CGPoint
        switch edge {
        case .bottom:
            let reserved = visible.minY - screen.minY
            let thickness = reserved > 4 ? reserved : hiddenDock
            let near = mouse.y <= screen.minY + thickness + gap
            origin = CGPoint(x: (near ? mouse.x : screen.midX) - size.width / 2, y: screen.minY + thickness + gap)
        case .left:
            let reserved = visible.minX - screen.minX
            let thickness = reserved > 4 ? reserved : hiddenDock
            let near = mouse.x <= screen.minX + thickness + gap
            origin = CGPoint(x: screen.minX + thickness + gap, y: (near ? mouse.y : screen.midY) - size.height / 2)
        case .right:
            let reserved = screen.maxX - visible.maxX
            let thickness = reserved > 4 ? reserved : hiddenDock
            let near = mouse.x >= screen.maxX - thickness - gap
            origin = CGPoint(x: screen.maxX - thickness - gap - size.width, y: (near ? mouse.y : screen.midY) - size.height / 2)
        }
        return clamp(origin, size: size, in: visible, margin: gap)
    }

    /// Le panneau rapide s'ouvre sous le pointeur, toujours entier à l'écran.
    public static func nearMouse(size: CGSize, visible: CGRect, mouse: CGPoint) -> CGPoint {
        clamp(CGPoint(x: mouse.x - size.width / 2, y: mouse.y - size.height + 26), size: size, in: visible, margin: 12)
    }

    /// Position d'un panneau déplacé, mesurée depuis le coin de l'écran pour servir aussi sur un autre écran.
    public static func offset(of origin: CGPoint, in visible: CGRect) -> CGPoint {
        CGPoint(x: origin.x - visible.minX, y: origin.y - visible.minY)
    }

    /// Le panneau revient où l'utilisateur l'a laissé, toujours entier à l'écran. Seule son ombre peut dépasser.
    public static func restored(_ offset: CGPoint, size: CGSize, visible: CGRect, shadow: CGFloat) -> CGPoint {
        clamp(CGPoint(x: visible.minX + offset.x, y: visible.minY + offset.y), size: size, in: visible, margin: -shadow)
    }

    /// Réduit un panneau plus grand que l'écran.
    public static func fit(_ size: CGSize, in visible: CGRect) -> CGSize {
        CGSize(width: min(size.width, visible.width - 24), height: min(size.height, visible.height - 24))
    }

    static func clamp(_ origin: CGPoint, size: CGSize, in area: CGRect, margin: CGFloat) -> CGPoint {
        CGPoint(x: max(area.minX + margin, min(origin.x, area.maxX - margin - size.width)),
                y: max(area.minY + margin, min(origin.y, area.maxY - margin - size.height)))
    }
}
