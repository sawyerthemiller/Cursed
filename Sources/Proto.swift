// Just enough protobuf to speak to Cursor: reading fields by number and
// writing them back, plus google.protobuf.Struct to and from JSON.

import Foundation

struct ProtoError: Error { let reason: String }

/// A decoded message: its fields in wire order, looked up by number.
struct ProtoMessage {
  struct Field {
    let number: Int
    let varint: UInt64
    let data: Data
  }

  private(set) var fields: [Field] = []

  init(_ source: Data) throws {
    let bytes = Data(source)
    var at = 0
    func varint() throws -> UInt64 {
      var value: UInt64 = 0
      var shift: UInt64 = 0
      while at < bytes.count, shift < 64 {
        let byte = bytes[at]
        at += 1
        value |= UInt64(byte & 0x7f) << shift
        if byte & 0x80 == 0 { return value }
        shift += 7
      }
      throw ProtoError(reason: "truncated number")
    }
    func take(_ count: Int) throws -> Data {
      guard count >= 0, count <= bytes.count - at else { throw ProtoError(reason: "truncated field") }
      defer { at += count }
      return bytes.subdata(in: at..<(at + count))
    }
    while at < bytes.count {
      let key = try varint()
      let number = Int(key >> 3)
      guard number > 0 else { throw ProtoError(reason: "field number 0") }
      switch key & 7 {
      case 0: fields.append(Field(number: number, varint: try varint(), data: Data()))
      case 1: fields.append(Field(number: number, varint: 0, data: try take(8)))
      case 2:
        let length = try varint()
        guard length <= UInt64(bytes.count) else { throw ProtoError(reason: "truncated field") }
        fields.append(Field(number: number, varint: 0, data: try take(Int(length))))
      case 5: fields.append(Field(number: number, varint: 0, data: try take(4)))
      default: throw ProtoError(reason: "unknown wire type")
      }
    }
  }

  // The last one wins, as the protobuf rules have it.
  func data(_ number: Int) -> Data? { fields.last { $0.number == number }?.data }
  func all(_ number: Int) -> [Data] { fields.filter { $0.number == number }.map(\.data) }
  func has(_ number: Int) -> Bool { fields.contains { $0.number == number } }
  func int(_ number: Int) -> Int { fields.last { $0.number == number }.map { Int(truncatingIfNeeded: $0.varint) } ?? 0 }
  func bool(_ number: Int) -> Bool { int(number) != 0 }
  func string(_ number: Int) -> String { data(number).map { String(decoding: $0, as: UTF8.self) } ?? "" }
  func message(_ number: Int) throws -> ProtoMessage? { try data(number).map { try ProtoMessage($0) } }
  func messages(_ number: Int) throws -> [ProtoMessage] { try all(number).map { try ProtoMessage($0) } }
}

/// Builds a message one field at a time.
struct ProtoWriter {
  private(set) var data = Data()

  init() {}
  init(_ build: (inout ProtoWriter) -> Void) { build(&self) }

  private mutating func varint(_ value: UInt64) {
    var value = value
    while value > 0x7f {
      data.append(UInt8(value & 0x7f) | 0x80)
      value >>= 7
    }
    data.append(UInt8(value))
  }

  mutating func int(_ number: Int, _ value: Int) {
    varint(UInt64(number) << 3)
    varint(UInt64(bitPattern: Int64(value)))
  }

  mutating func bool(_ number: Int, _ value: Bool) { int(number, value ? 1 : 0) }

  mutating func double(_ number: Int, _ value: Double) {
    varint(UInt64(number) << 3 | 1)
    withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) }
  }

  mutating func bytes(_ number: Int, _ value: Data) {
    varint(UInt64(number) << 3 | 2)
    varint(UInt64(value.count))
    data.append(value)
  }

  mutating func string(_ number: Int, _ value: String) { bytes(number, Data(value.utf8)) }

  mutating func message(_ number: Int, _ build: (inout ProtoWriter) -> Void) {
    bytes(number, ProtoWriter(build).data)
  }
}

/// google.protobuf.Struct and Value, as JSON.
enum ProtoJSON {
  static func object(_ data: Data) throws -> [String: Any] {
    var result: [String: Any] = [:]
    for entry in try ProtoMessage(data).messages(1) {
      result[entry.string(1)] = try value(entry.data(2) ?? Data())
    }
    return result
  }

  static func value(_ data: Data) throws -> Any {
    guard let field = try ProtoMessage(data).fields.last else { return NSNull() }
    switch field.number {
    case 2:
      guard field.data.count == 8 else { return NSNull() }
      let bits = field.data.reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
      let number = Double(bitPattern: bits)
      // A schema's "minItems": 2 must not come out as 2.0.
      if number.rounded() == number, abs(number) < 9_007_199_254_740_992 { return Int(number) }
      return number.isFinite ? number : NSNull()
    case 3: return String(decoding: field.data, as: UTF8.self)
    case 4: return field.varint != 0
    case 5: return try object(field.data)
    case 6: return try ProtoMessage(field.data).all(1).map { try value($0) }
    default: return NSNull()
    }
  }
}

/// Connect's five-byte envelope: a flag byte and a big-endian length.
enum Envelope {
  static func wrap(_ payload: Data, flags: UInt8 = 0) -> Data {
    var out = Data([flags])
    withUnsafeBytes(of: UInt32(payload.count).bigEndian) { out.append(contentsOf: $0) }
    out.append(payload)
    return out
  }

  static let end = wrap(Data("{}".utf8), flags: 2)

  /// A one-message body, which may or may not be in an envelope.
  static func unwrap(_ body: Data) throws -> (framed: Bool, payload: Data) {
    let bytes = Data(body)
    guard bytes.count >= 5 else { return (false, bytes) }
    let length = bytes[1..<5].reduce(0) { $0 << 8 | Int($1) }
    guard length == bytes.count - 5, bytes[0] <= 1 else { return (false, bytes) }
    let payload = bytes.subdata(in: 5..<bytes.count)
    return (true, bytes[0] == 1 ? try gunzip(payload) : payload)
  }
}

/// Unpacks gzip, which Foundation only offers without its header.
func gunzip(_ source: Data) throws -> Data {
  let bytes = Data(source)
  guard bytes.count > 18, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else {
    throw ProtoError(reason: "not gzip")
  }
  let flags = bytes[3]
  var at = 10
  if flags & 4 != 0 { at += 2 + Int(bytes[at]) + Int(bytes[at + 1]) << 8 }
  for flag: UInt8 in [8, 16] where flags & flag != 0 {
    while at < bytes.count, bytes[at] != 0 { at += 1 }
    at += 1
  }
  if flags & 2 != 0 { at += 2 }
  guard at < bytes.count - 8 else { throw ProtoError(reason: "truncated gzip") }
  let packed = bytes.subdata(in: at..<(bytes.count - 8))
  // An empty deflate stream makes Foundation's call fail.
  if bytes.suffix(4).allSatisfy({ $0 == 0 }) { return Data() }
  return try (packed as NSData).decompressed(using: .zlib) as Data
}
