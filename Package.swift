// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "ReactiveData",
    platforms: [
           .iOS(.v13)
       ],
    products: [
        .library(
            name: "ReactiveData",
            targets: ["ReactiveData"]),
    ],
    targets: [
        .target(
            name: "ReactiveData"),
        .testTarget(
            name: "ReactiveDataTests",
            dependencies: ["ReactiveData"]),
    ]
)
