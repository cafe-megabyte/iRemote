// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import BigInt
import Foundation

/// The largest modulus `marionette_modular_power` takes: 16 384 bits, the most libssh2 accepts
/// from a server for a Diffie-Hellman group.
let maximumModulusLength = 2048

/// `result = base ^ exponent mod modulus` for C code, on unsigned big-endian numbers.
///
/// C declares it as
///
/// ```c
/// int marionette_modular_power(uint8_t *result, const uint8_t *base, size_t base_length,
///                              const uint8_t *exponent, size_t exponent_length,
///                              const uint8_t *modulus, size_t modulus_length);
/// ```
///
/// `result` receives `modulus_length` bytes, padded with zeros at the front. Returns 1, or 0 without
/// touching `result` when the modulus is even, below 2 or longer than ``maximumModulusLength``, or
/// the exponent is longer than that: the numbers come from a server, so they are checked rather
/// than trusted. The exponent is a secret; see ``ModularPower`` for what its timing reveals.
@_cdecl("marionette_modular_power")
public func modularPowerForC(
    _ result: UnsafeMutablePointer<UInt8>?,
    _ base: UnsafePointer<UInt8>?, _ baseLength: Int,
    _ exponent: UnsafePointer<UInt8>?, _ exponentLength: Int,
    _ modulus: UnsafePointer<UInt8>?, _ modulusLength: Int
) -> Int32 {
    guard let result, let modulus,
          (1...maximumModulusLength).contains(modulusLength),
          (0...maximumModulusLength).contains(exponentLength),
          (0...maximumModulusLength * 2).contains(baseLength),
          base != nil || baseLength == 0, exponent != nil || exponentLength == 0
    else { return 0 }
    let m = BigUInt(Data(bytes: modulus, count: modulusLength))
    guard m > 1, m[bitAt: 0] else { return 0 }
    let b = base.map { BigUInt(Data(bytes: $0, count: baseLength)) } ?? 0
    let e = exponent.map { BigUInt(Data(bytes: $0, count: exponentLength)) } ?? 0
    let bytes = ModularPower.power(b, e, modulus: m).serialize()
    let padding = modulusLength - bytes.count
    for index in 0..<padding { result[index] = 0 }
    for (index, byte) in bytes.enumerated() { result[padding + index] = byte }
    return 1
}
