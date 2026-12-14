// swift-tools-version: 5.9
// Projeto Keyboard — app de barra de menus (macOS 14+) para o AI Micro com firmware próprio.
// PKCore é Swift puro (Foundation) e roda os testes até no Linux; o app usa IOKit/AppKit.
import PackageDescription

var targets: [Target] = [
    .target(name: "PKCore", path: "Sources/PKCore"),
    .testTarget(name: "PKCoreTests", dependencies: ["PKCore"], path: "Tests/PKCoreTests"),
]
var products: [Product] = [.library(name: "PKCore", targets: ["PKCore"])]

#if os(macOS)
targets.append(.executableTarget(
    name: "ProjetoKeyboard",
    dependencies: ["PKCore"],
    path: "Sources/ProjetoKeyboard",
    linkerSettings: [
        .linkedFramework("IOKit"), .linkedFramework("AppKit"),
        .linkedFramework("ApplicationServices"), .linkedFramework("ServiceManagement"),
    ]
))
products.append(.executable(name: "ProjetoKeyboard", targets: ["ProjetoKeyboard"]))
#endif

let package = Package(
    name: "ProjetoKeyboard",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
