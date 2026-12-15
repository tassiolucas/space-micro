// swift-tools-version: 5.9
// Space Micro — app de barra de menus (macOS 14+) para o AI Micro com firmware próprio.
// SMCore é Swift puro (Foundation) e roda os testes até no Linux; o app usa IOKit/AppKit.
import PackageDescription

var targets: [Target] = [
    .target(name: "SMCore", path: "Sources/SMCore"),
    .testTarget(name: "SMCoreTests", dependencies: ["SMCore"], path: "Tests/SMCoreTests"),
]
var products: [Product] = [.library(name: "SMCore", targets: ["SMCore"])]

#if os(macOS)
targets.append(.executableTarget(
    name: "SpaceMicro",
    dependencies: ["SMCore"],
    path: "Sources/SpaceMicro",
    linkerSettings: [
        .linkedFramework("IOKit"), .linkedFramework("AppKit"),
        .linkedFramework("ApplicationServices"), .linkedFramework("ServiceManagement"),
        .linkedLibrary("sqlite3"),
    ]
))
products.append(.executable(name: "SpaceMicro", targets: ["SpaceMicro"]))
#endif

let package = Package(
    name: "SpaceMicro",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
