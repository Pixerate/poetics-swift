/// BLAKE3 in its default hash mode, which the adapter protocol's `b3:` hashes use. Written here rather than taken as a
/// dependency because it is short and fixed by a published specification with test vectors.
public enum Blake3 {
    private static let iv: [UInt32] = [
        0x6A09_E667, 0xBB67_AE85, 0x3C6E_F372, 0xA54F_F53A, 0x510E_527F, 0x9B05_688C, 0x1F83_D9AB, 0x5BE0_CD19,
    ]
    private static let permutation = [2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8]
    private static let chunkStart: UInt32 = 1
    private static let chunkEnd: UInt32 = 2
    private static let parent: UInt32 = 4
    private static let root: UInt32 = 8
    private static let chunkLength = 1024
    private static let blockLength = 64

    /// The 32-byte hash of `bytes`.
    public static func hash(_ bytes: [UInt8]) -> [UInt8] {
        bytes.withUnsafeBufferPointer { input in
            words(of: input, from: 0, to: input.count, counter: 0, isRoot: true).flatMap { word in
                [UInt8(truncatingIfNeeded: word), UInt8(truncatingIfNeeded: word >> 8), UInt8(truncatingIfNeeded: word >> 16), UInt8(truncatingIfNeeded: word >> 24)]
            }
        }
    }

    /// The hash of `bytes` in lower-case hex.
    public static func hex(_ bytes: [UInt8]) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var out: [UInt8] = []
        out.reserveCapacity(64)
        for byte in hash(bytes) {
            out.append(digits[Int(byte >> 4)])
            out.append(digits[Int(byte & 15)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// The chaining value of `input[from..<to]`: one chunk, or a parent of a left subtree that is the largest power of two chunks.
    private static func words(of input: UnsafeBufferPointer<UInt8>, from: Int, to: Int, counter: UInt64, isRoot: Bool) -> [UInt32] {
        let length = to - from
        if length <= chunkLength { return chunk(input, from: from, to: to, counter: counter, isRoot: isRoot) }
        let chunks = (length + chunkLength - 1) / chunkLength
        var left = 1
        while left * 2 < chunks { left *= 2 }
        let middle = from + left * chunkLength
        let block = words(of: input, from: from, to: middle, counter: counter, isRoot: false)
            + words(of: input, from: middle, to: to, counter: counter + UInt64(left), isRoot: false)
        return compress(iv, block, counter: 0, length: UInt32(blockLength), flags: parent | (isRoot ? root : 0))
    }

    private static func chunk(_ input: UnsafeBufferPointer<UInt8>, from: Int, to: Int, counter: UInt64, isRoot: Bool) -> [UInt32] {
        var value = iv
        var start = from
        while true {
            let end = min(start + blockLength, to)
            var block = [UInt32](repeating: 0, count: 16)
            for i in start..<end { block[(i - start) / 4] |= UInt32(input[i]) << UInt32(8 * ((i - start) % 4)) }
            let isLast = end == to
            let flags = (start == from ? chunkStart : 0) | (isLast ? chunkEnd | (isRoot ? root : 0) : 0)
            value = compress(value, block, counter: counter, length: UInt32(end - start), flags: flags)
            if isLast { return value }
            start = end
        }
    }

    private static func compress(_ value: [UInt32], _ block: [UInt32], counter: UInt64, length: UInt32, flags: UInt32) -> [UInt32] {
        var s = value + iv[0..<4] + [UInt32(truncatingIfNeeded: counter), UInt32(truncatingIfNeeded: counter >> 32), length, flags]
        var m = block
        func mix(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ x: UInt32, _ y: UInt32) {
            s[a] = s[a] &+ s[b] &+ x
            s[d] = rotate(s[d] ^ s[a], 16)
            s[c] = s[c] &+ s[d]
            s[b] = rotate(s[b] ^ s[c], 12)
            s[a] = s[a] &+ s[b] &+ y
            s[d] = rotate(s[d] ^ s[a], 8)
            s[c] = s[c] &+ s[d]
            s[b] = rotate(s[b] ^ s[c], 7)
        }
        for round in 0..<7 {
            mix(0, 4, 8, 12, m[0], m[1])
            mix(1, 5, 9, 13, m[2], m[3])
            mix(2, 6, 10, 14, m[4], m[5])
            mix(3, 7, 11, 15, m[6], m[7])
            mix(0, 5, 10, 15, m[8], m[9])
            mix(1, 6, 11, 12, m[10], m[11])
            mix(2, 7, 8, 13, m[12], m[13])
            mix(3, 4, 9, 14, m[14], m[15])
            if round < 6 { m = permutation.map { m[$0] } }
        }
        return (0..<8).map { s[$0] ^ s[$0 + 8] }
    }

    private static func rotate(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }
}
