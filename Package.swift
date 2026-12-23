// swift-tools-version: 6.2
import PackageDescription

var targets: [Target] = [
    .target(name: "Noyau"),
    .testTarget(name: "NoyauTests", dependencies: ["Noyau"]),
]
// L'app a besoin d'AppKit : sous Linux, seul le noyau est compilé et testé.
#if os(macOS)
targets.append(.executableTarget(name: "PressePapiers", dependencies: ["Noyau"]))
#endif

let package = Package(
    name: "PressePapiers",
    platforms: [.macOS(.v26)],
    targets: targets,
    swiftLanguageModes: [.v5]
)
