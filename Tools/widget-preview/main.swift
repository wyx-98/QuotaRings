import AppKit
import SwiftUI
import WidgetKit

// 离线预览：读取应用写出的快照 JSON，把小/中/大三种尺寸渲染成 PNG。
func fail(_ message: String, status: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(status)
}

@MainActor
func renderAll(snapshot: Snapshot, outputDirectory: URL) throws {
    let sizes: [(String, WidgetFamily, CGSize)] = [
        ("small", .systemSmall, CGSize(width: 164, height: 164)),
        ("medium", .systemMedium, CGSize(width: 344, height: 164)),
        ("large", .systemLarge, CGSize(width: 344, height: 344))
    ]

    try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
    let now = Date()
    for (name, family, size) in sizes {
        let view = QuotaRingsWidgetView(snapshot: snapshot, previewFamily: family, now: now)
            .frame(width: size.width, height: size.height)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.cgImage else { fail("渲染失败: \(name)") }
        let rep = NSBitmapImageRep(cgImage: image)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            fail("PNG 编码失败: \(name)")
        }
        let url = outputDirectory.appendingPathComponent("preview-widget-\(name).png")
        try png.write(to: url, options: .atomic)
        print("written \(url.path) \(Int(size.width))x\(Int(size.height))@2x")
    }
}

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    fail("用法: widget-preview <snapshot.json> <输出目录>", status: 2)
}

let snapshotURL = URL(fileURLWithPath: arguments[1])
let outputDirectory = URL(fileURLWithPath: arguments[2], isDirectory: true)
let snapshot: Snapshot
do {
    snapshot = try QuotaJSON.decoder.decode(Snapshot.self, from: Data(contentsOf: snapshotURL))
} catch {
    fail("读取快照失败 \(snapshotURL.path): \(error)")
}
do {
    try await MainActor.run {
        try renderAll(snapshot: snapshot, outputDirectory: outputDirectory)
    }
} catch {
    fail("写入预览失败 \(outputDirectory.path): \(error.localizedDescription)")
}
