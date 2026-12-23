// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "HarborStats",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", revision: "2ac12e98beadedc67cd56e622285a38f369075b8")
    ],
    targets: [
        .executableTarget(name: "HarborStats", dependencies: ["SwiftTerm"], path: ".",
                          exclude: ["App.icns", "Info.plist", "README.md", "build.sh", "release.sh", "preview.png", "models.png", "storage.py", "probe.py", "lab_probe.py", "gguf.py", "lab.png", "tests"],
                          sources: ["Dashboard.swift", "Monitor.swift", "Sessions.swift", "Models.swift", "LabData.swift", "Storage.swift", "Lab.swift", "LabExplore.swift"])
    ]
)
