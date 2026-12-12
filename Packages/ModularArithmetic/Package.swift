// swift-tools-version: 6.2
// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import PackageDescription

let package = Package(
    name: "ModularArithmetic",
    platforms: [.iOS(.v26), .macOS(.v26), .visionOS(.v26)],
    products: [
        .library(name: "ModularArithmetic", targets: ["ModularArithmetic"]),
    ],
    dependencies: [
        .package(path: "../BigInt"),
    ],
    targets: [
        // Big-number exponentiation for the Diffie-Hellman and SRP logins, in Swift and, through
        // `marionette_modular_power`, in C.
        .target(
            name: "ModularArithmetic",
            dependencies: [.product(name: "BigInt", package: "BigInt")],
            // Optimised in every configuration: unoptimised, a login's 4096-bit arithmetic takes
            // seconds, and debug builds are where the app is run most.
            swiftSettings: [.unsafeFlags(["-O"])]
        ),
        .testTarget(
            name: "ModularArithmeticTests",
            dependencies: ["ModularArithmetic", .product(name: "BigInt", package: "BigInt")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
