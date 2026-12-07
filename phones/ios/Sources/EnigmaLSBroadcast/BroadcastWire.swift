import Foundation

// The screen's frames on their way from the broadcast extension (its own process) to the app, over
// a Unix socket in the App Group's container (BroadcastSocket.swift). Pure Foundation, checked on
// Linux.
//
// One frame: a header of 28 bytes, little-endian, then the picture as JPEG:
//   0  the magic 0x46574231 (the protocol's first, kept as it is: an app and its extension of one
//      build both write it, and an older pair spoke it already)
//   4  width, 8 height (pixels of the JPEG, 1…4096)
//   12 orientation (CGImagePropertyOrientation, 1…8: ReplayKit's RPVideoSampleOrientationKey)
//   16 timestamp (UInt64, nanoseconds of the sample's presentation time)
//   24 length of the JPEG (1…8 MiB)
// The app answers nothing while frames flow; as it lets go it writes one byte (BroadcastStop) and
// closes, so the extension can say why the share stopped.

public struct BroadcastFrameHeader: Equatable {
    static let magic: UInt32 = 0x4657_4231
    static let size = 28
    static let maxSide: UInt32 = 4096
    static let maxBytes: UInt32 = 8 << 20

    public var width: UInt32
    public var height: UInt32
    public var orientation: UInt32
    public var timestampNs: UInt64
    public var length: UInt32

    var isValid: Bool {
        (1...BroadcastFrameHeader.maxSide).contains(width) && (1...BroadcastFrameHeader.maxSide).contains(height)
            && (1...8).contains(orientation) && (1...BroadcastFrameHeader.maxBytes).contains(length)
    }

    func encoded() -> Data {
        var data = Data(capacity: BroadcastFrameHeader.size)
        func put<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        put(BroadcastFrameHeader.magic)
        put(width)
        put(height)
        put(orientation)
        put(timestampNs)
        put(length)
        return data
    }

    /// The header at the start of these bytes, or nil when they are not one of ours (or out of bounds).
    static func decode(_ bytes: Data) -> BroadcastFrameHeader? {
        guard bytes.count >= size else { return nil }
        let start = bytes.startIndex
        func get<T: FixedWidthInteger>(_ offset: Int, _: T.Type) -> T {
            var value: T = 0
            _ = withUnsafeMutableBytes(of: &value) { target in
                bytes.copyBytes(to: target, from: (start + offset)..<(start + offset + MemoryLayout<T>.size))
            }
            return T(littleEndian: value)
        }
        guard get(0, UInt32.self) == magic else { return nil }
        let header = BroadcastFrameHeader(width: get(4, UInt32.self), height: get(8, UInt32.self),
                                          orientation: get(12, UInt32.self), timestampNs: get(16, UInt64.self),
                                          length: get(24, UInt32.self))
        return header.isValid ? header : nil
    }
}

public struct BroadcastFrame: Equatable {
    public var header: BroadcastFrameHeader
    public var jpeg: Data

    /// The header and the JPEG, as the extension writes them; nil for a picture out of bounds.
    public static func encode(width: Int, height: Int, orientation: UInt32, timestampNs: UInt64, jpeg: Data) -> Data? {
        guard width > 0, height > 0, width <= Int(BroadcastFrameHeader.maxSide), height <= Int(BroadcastFrameHeader.maxSide),
              !jpeg.isEmpty, jpeg.count <= Int(BroadcastFrameHeader.maxBytes) else { return nil }
        let header = BroadcastFrameHeader(width: UInt32(width), height: UInt32(height), orientation: orientation,
                                          timestampNs: timestampNs, length: UInt32(jpeg.count))
        guard header.isValid else { return nil }
        var data = header.encoded()
        data.append(jpeg)
        return data
    }
}

/// Why the app let the share go: the byte it writes before closing.
public enum BroadcastStop: UInt8 {
    /// The person tapped Stop sharing in the call screen
    case byPerson = 1
    /// The call ended
    case callEnded = 2
}

/// Reads frames out of the socket's byte stream, whatever pieces it arrives in.
struct BroadcastFrameReader {
    private var buffer = Data()
    private var header: BroadcastFrameHeader?

    /// The frames these bytes complete, or nil when the stream is not ours or out of bounds: the
    /// connection is then closed.
    mutating func feed(_ bytes: Data) -> [BroadcastFrame]? {
        buffer.append(bytes)
        var frames: [BroadcastFrame] = []
        while true {
            if header == nil {
                guard buffer.count >= BroadcastFrameHeader.size else { break }
                guard let next = BroadcastFrameHeader.decode(buffer) else { return nil }
                header = next
                buffer.removeFirst(BroadcastFrameHeader.size)
            }
            guard let current = header, buffer.count >= Int(current.length) else { break }
            let jpeg = buffer.prefix(Int(current.length))
            frames.append(BroadcastFrame(header: current, jpeg: Data(jpeg)))
            buffer.removeFirst(Int(current.length))
            header = nil
        }
        // A fresh buffer keeps the indices at zero and gives back what the frames took
        if buffer.isEmpty { buffer = Data() }
        return frames
    }
}
