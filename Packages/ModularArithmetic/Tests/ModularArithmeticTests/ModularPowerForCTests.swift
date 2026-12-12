// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import BigInt
import Foundation
@testable import ModularArithmetic
import Testing

@Suite struct ModularPowerForCTests {
    /// Calls the C entry point with the numbers as big-endian bytes of the given lengths.
    private func power(_ base: [UInt8], _ exponent: [UInt8], _ modulus: [UInt8], into result: inout [UInt8]) -> Int32 {
        modularPowerForC(&result, base, base.count, exponent, exponent.count, modulus, modulus.count)
    }

    private func bytes(_ value: BigUInt, length: Int) -> [UInt8] {
        let data = [UInt8](value.serialize())
        return [UInt8](repeating: 0, count: length - data.count) + data
    }

    @Test func agreesWithGeneralArithmetic() {
        var generator = SplitMix64(seed: 7)
        for length in [8, 128, 256] {
            var modulus = BigUInt(Data((0..<length).map { _ in UInt8.random(in: 0...255, using: &generator) }))
            modulus |= 1
            modulus |= BigUInt(1) << (length * 8 - 1)
            let base = BigUInt(Data((0..<length).map { _ in UInt8.random(in: 0...255, using: &generator) }))
            let exponent = BigUInt(Data((0..<length).map { _ in UInt8.random(in: 0...255, using: &generator) }))
            var result = [UInt8](repeating: 0xEE, count: length)
            #expect(power(bytes(base, length: length), bytes(exponent, length: length), bytes(modulus, length: length), into: &result) == 1)
            #expect(result == bytes(base.power(exponent, modulus: modulus), length: length))
        }
    }

    @Test func aShortResultIsPaddedAtTheFront() {
        var result = [UInt8](repeating: 0xEE, count: 4)
        // 2^3 mod 0x010000_01 = 8.
        #expect(power([2], [3], [1, 0, 0, 1], into: &result) == 1)
        #expect(result == [0, 0, 0, 8])
        #expect(power([0], [5], [1, 0, 0, 1], into: &result) == 1)
        #expect(result == [0, 0, 0, 0])
    }

    /// A server chooses the modulus; one that Montgomery arithmetic cannot take is refused, not trapped on.
    @Test func aModulusFromABadServerIsRefused() {
        var result = [UInt8](repeating: 0xEE, count: 4)
        #expect(power([2], [3], [1, 0, 0, 2], into: &result) == 0)
        #expect(power([2], [3], [0, 0, 0, 1], into: &result) == 0)
        #expect(power([2], [3], [0, 0, 0, 0], into: &result) == 0)
        #expect(result == [0xEE, 0xEE, 0xEE, 0xEE])
        var long = [UInt8](repeating: 0xFF, count: maximumModulusLength + 1)
        #expect(power([2], [3], long, into: &long) == 0)
        var empty = [UInt8]()
        #expect(power([2], [3], [], into: &empty) == 0)
    }
}

/// SplitMix64, so the numbers are the same every run.
private struct SplitMix64: RandomNumberGenerator {
    var seed: UInt64

    mutating func next() -> UInt64 {
        seed &+= 0x9E37_79B9_7F4A_7C15
        var z = seed
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
