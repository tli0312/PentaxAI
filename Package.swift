// swift-tools-version:5.9
//
// PentaxAI: a Mac app for Pentax cameras that explains test results in plain
// words and answers questions from the camera manuals, using an AI server on
// your own network (any OpenAI-compatible server, such as LiteLLM or Ollama).
// It is built on PentaxUtility's camera engine, so a camera fix made there
// reaches this app too.
//
// The engine comes from a PentaxUtility checkout next to this one
// (../PentaxUtility) while developing. scripts/update-engine.sh moves that
// checkout to PentaxUtility's newest release tag and runs both test suites.
// Build the .app with scripts/build-app.sh, or open Package.swift in Xcode.

import PackageDescription

let package = Package(
    name: "PentaxAI",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "PentaxAI", targets: ["PentaxAI"]),
        .executable(name: "PentaxAITests", targets: ["PentaxAITests"]),
    ],
    dependencies: [
        .package(path: "../PentaxUtility"),
    ],
    targets: [
        // Talks to any OpenAI-compatible server: the model list, chat
        // replies, and the rules on which addresses it may reach. Every
        // server detail comes from the app's settings, never from the code.
        // Foundation only, so it is tested against a fake server.
        .target(name: "AIClient"),

        // Turns a test's measured numbers into a short report: a verdict from
        // editable thresholds, the prompt, trend charts, and a check that the
        // model used only the numbers it was given. Reads the runs that
        // PentaxUtility saves (ToolKit's TestRuns and the health log).
        .target(
            name: "Reports",
            dependencies: [
                "AIClient",
                .product(name: "ImageKit", package: "PentaxUtility"),
                .product(name: "ToolKit", package: "PentaxUtility"),
            ]
        ),

        // The manual helper: the download list, reading the manuals in the
        // Manuals folder, the search index (SQLite with full-text search and
        // the search model's vectors), answers that cite their pages, and
        // the connected camera's current settings beside them (read only).
        // The search model (bge-small-en-v1.5) runs on this Mac, with its own
        // tokenizer and BERT code on Accelerate, once it's downloaded from
        // Settings > Manuals. Uses the SQLite, PDFKit and Accelerate that
        // come with macOS.
        .target(
            name: "ManualIndex",
            dependencies: [
                "AIClient",
                .product(name: "PTPKit", package: "PentaxUtility"),
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("PDFKit"),
                .linkedFramework("Accelerate"),
            ]
        ),

        // The AI coach without the window: readings from a frame's pixels
        // (clipping, brightness, focus peaking, movement, stars), the
        // warnings, the prompt and its checks, when to ask, the settings a tip
        // may suggest, and the saved sessions; and Photo Review's settings
        // from a photo's file, the previews inside a RAW file, its prompt,
        // checks and saved reviews; and the pre-filter (sharpness against
        // recent frames, eyes from Vision's face landmarks, which findings
        // Settings Check can apply); and Shoot Plan's sums (sun, moon and the
        // Milky Way's core, star limits), its weather call and its prompt.
        // No camera or AppKit, so it is tested with made-up frames, made-up
        // files, saved weather replies and a fake server.
        .target(
            name: "Coach",
            dependencies: [
                "AIClient",
                "ManualIndex",
                .product(name: "ImageKit", package: "PentaxUtility"),
            ],
            linkerSettings: [
                .linkedFramework("Vision"),
            ]
        ),

        // The app: SwiftUI window, settings, Keychain and the camera, and
        // Shoot Plan's place lookup on Apple's map search (MapKit).
        .executableTarget(
            name: "PentaxAI",
            dependencies: [
                "AIClient",
                "Coach",
                "ManualIndex",
                "Reports",
                .product(name: "PTPKit", package: "PentaxUtility"),
                .product(name: "CameraKit", package: "PentaxUtility"),
                .product(name: "ImageKit", package: "PentaxUtility"),
                .product(name: "ToolKit", package: "PentaxUtility"),
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreLocation"),
                .linkedFramework("MapKit"),
                .linkedFramework("PDFKit"),
                .linkedFramework("Security"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Vision"),
            ]
        ),

        // The tests, as a small program: `swift run PentaxAITests`. No XCTest
        // needed, so it runs with only the Command Line Tools. The AI tests
        // use a fake server; no network or camera is needed.
        .executableTarget(
            // Named apart from PentaxUtility's RunTests: target names must be
            // unique across both packages.
            name: "PentaxAITests",
            dependencies: [
                "AIClient",
                "Coach",
                "ManualIndex",
                "Reports",
                .product(name: "PTPKit", package: "PentaxUtility"),
                .product(name: "ImageKit", package: "PentaxUtility"),
                .product(name: "ToolKit", package: "PentaxUtility"),
            ],
            path: "Tests"
        ),
    ]
)
