// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FRBInference",
    platforms: [.iOS(.v17)],
    products: [.library(name: "FRBInference", targets: ["FRBInference"])],
    targets: [
        .binaryTarget(name: "llama",
                      url: "https://github.com/ggml-org/llama.cpp/releases/download/b6500/llama-b6500-xcframework.zip",
                      checksum: "00e8636fdb02a2cbfec5612d8835b1cc33a1a23242195db331933ce7d4514975"),
        .target(name: "FRBInference", dependencies: ["llama"], resources: [.copy("Licenses")])
    ]
)
