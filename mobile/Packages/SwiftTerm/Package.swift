// swift-tools-version: 5.9
import PackageDescription

// SwiftTerm v1.21.0, iOS library only. The build ID is pinned in this snapshot.
let package = Package(
    name: "SwiftTerm", platforms: [.iOS(.v17)],
    products: [.library(name: "SwiftTerm", targets: ["SwiftTerm"])],
    targets: [.target(name: "SwiftTerm", exclude: ["Mac/README.md", "Apple/Metal/Shaders.metal", "Documentation.docc"])]
)
