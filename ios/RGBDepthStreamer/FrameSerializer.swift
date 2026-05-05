import Foundation

/// Manual protobuf encoder for the Frame message.
/// Avoids dependency on SwiftProtobuf for a single message type.
enum FrameSerializer {

    // MARK: - Wire format helpers

    private static func encodeVarint(_ value: UInt64) -> Data {
        var v = value
        var bytes = [UInt8]()
        while v > 127 {
            bytes.append(UInt8(v & 0x7F | 0x80))
            v >>= 7
        }
        bytes.append(UInt8(v & 0x7F))
        return Data(bytes)
    }

    private static func encodeVarint(_ value: UInt32) -> Data {
        encodeVarint(UInt64(value))
    }

    private static func encodeTag(_ fieldNumber: Int, wireType: Int) -> Data {
        encodeVarint(UInt32(fieldNumber << 3 | wireType))
    }

    private static func encodeUInt64Field(_ fieldNumber: Int, value: UInt64) -> Data {
        encodeTag(fieldNumber, wireType: 0) + encodeVarint(value)
    }

    private static func encodeUInt32Field(_ fieldNumber: Int, value: UInt32) -> Data {
        encodeTag(fieldNumber, wireType: 0) + encodeVarint(value)
    }

    private static func encodeBytesField(_ fieldNumber: Int, data: Data) -> Data {
        encodeTag(fieldNumber, wireType: 2) + encodeVarint(UInt32(data.count)) + data
    }

    private static func encodePackedFloatField(_ fieldNumber: Int, values: [Float]) -> Data {
        var payload = Data()
        for v in values {
            var littleEndian = v.bitPattern
            withUnsafeBytes(of: &littleEndian) { payload.append(contentsOf: $0) }
        }
        return encodeTag(fieldNumber, wireType: 2) + encodeVarint(UInt32(payload.count)) + payload
    }

    // MARK: - Frame encoding

    static func encode(
        timestamp: UInt64,
        frameIndex: UInt32,
        rgbJPEG: Data,
        rgbWidth: UInt32,
        rgbHeight: UInt32,
        depthCompressed: Data,
        depthWidth: UInt32,
        depthHeight: UInt32,
        intrinsics: [Float],
        pixelFormat: UInt32 = 0
    ) -> Data {
        var result = Data()
        result.append(encodeUInt64Field(1, value: timestamp))
        result.append(encodeUInt32Field(2, value: frameIndex))
        result.append(encodeBytesField(3, data: rgbJPEG))
        result.append(encodeUInt32Field(4, value: rgbWidth))
        result.append(encodeUInt32Field(5, value: rgbHeight))
        result.append(encodeBytesField(6, data: depthCompressed))
        result.append(encodeUInt32Field(7, value: depthWidth))
        result.append(encodeUInt32Field(8, value: depthHeight))
        result.append(encodePackedFloatField(9, values: intrinsics))
        result.append(encodeUInt32Field(10, value: pixelFormat))
        return result
    }
}
