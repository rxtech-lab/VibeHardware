import Foundation
import VibeHardwareCore
import zlib

/// Stored ZIP32 entries for USDZ and 3MF. The local headers carry an extra
/// field so readers can memory-map each USDZ member on a 64-byte boundary.
enum ZIPArchive {
    static func write(_ entries: [(String, Data)], to url: URL) throws {
        try encode(entries).write(to: url, options: .atomic)
    }

    static func encode(_ entries: [(String, Data)]) throws -> Data {
        let limit = Int(UInt32.max)
        guard !entries.isEmpty, entries.count < Int(UInt16.max) else {
            throw ProjectIssue("Invalid number of archive entries.")
        }
        var archive = Data()
        var directory = Data()
        var names = Set<String>()
        for (path, payload) in entries {
            let name = Data(path.utf8)
            guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"),
                  !path.split(separator: "/").contains(".."), names.insert(path).inserted,
                  name.count <= Int(UInt16.max), archive.count + payload.count < limit else {
                throw ProjectIssue("Invalid or oversized archive entry \(path).")
            }
            let offset = UInt32(archive.count)
            let checksum = payload.withUnsafeBytes {
                crc32_z(0, $0.bindMemory(to: Bytef.self).baseAddress, $0.count)
            }

            // Common local and central header fields through filename length.
            var header = Data()
            header.word(20)      // minimum ZIP version 2.0
            header.word(0x0800)  // UTF-8
            header.word(0)       // stored
            header.word(0)       // midnight
            header.word(33)      // 1980-01-01
            header.dword(UInt32(checksum))
            header.dword(UInt32(payload.count))
            header.dword(UInt32(payload.count))
            header.word(UInt16(name.count))

            let padding = (64 - (archive.count + 30 + name.count + 4) % 64) % 64
            archive.dword(0x04034B50)
            archive.append(header)
            archive.word(UInt16(4 + padding))
            archive.append(name)
            archive.word(0x1986)
            archive.word(UInt16(padding))
            archive.append(Data(count: padding))
            archive.append(payload)

            directory.dword(0x02014B50)
            directory.word(20)
            directory.append(header)
            directory.append(Data(count: 12)) // no central extra fields, comments or attributes
            directory.dword(offset)
            directory.append(name)
        }
        guard archive.count + directory.count + 22 < limit else {
            throw ProjectIssue("The export exceeds the ZIP32 size limit.")
        }
        let start = UInt32(archive.count)
        archive.append(directory)
        archive.dword(0x06054B50)
        archive.dword(0)
        archive.word(UInt16(entries.count))
        archive.word(UInt16(entries.count))
        archive.dword(UInt32(directory.count))
        archive.dword(start)
        archive.word(0)
        return archive
    }
}

private extension Data {
    mutating func word(_ value: UInt16) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func dword(_ value: UInt32) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
