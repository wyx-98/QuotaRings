import Foundation
import os

let quotaLog = Logger(subsystem: "local.quotarings.app", category: "QuotaRings")

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    // 固定接口不跟随跳转，避免转发凭证。
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct HTTP: Sendable {
    let send: @Sendable (URLRequest) async throws -> (Data, Int)

    static let live: HTTP = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: NoRedirectDelegate(), delegateQueue: nil)
        return HTTP { request in
            do {
                let (data, response) = try await session.data(for: request)
                return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
            } catch {
                if !Task.isCancelled, let host = request.url?.host {
                    quotaLog.error("请求 \(host, privacy: .public) 失败，错误码 \((error as NSError).code)")
                }
                throw error
            }
        }
    }()

    func request(_ url: URL, method: String = "GET", headers: [String: String] = [:],
                 jsonBody: Any? = nil, formBody: [(String, String)]? = nil,
                 timeout: TimeInterval = 20) async throws -> (Data, Int) {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let formBody {
            var components = URLComponents()
            components.queryItems = formBody.map { URLQueryItem(name: $0.0, value: $0.1) }
            request.httpBody = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        } else if let jsonBody {
            guard JSONSerialization.isValidJSONObject(jsonBody) else { throw CocoaError(.propertyListWriteInvalid) }
            request.httpBody = try JSONSerialization.data(withJSONObject: jsonBody)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        try Task.checkCancellation()
        return try await send(request)
    }

    static func json(_ data: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

enum JSONFile {
    typealias Object = [String: Any]

    static func readObject(at path: String) -> Object? {
        FileManager.default.contents(atPath: path).flatMap(HTTP.json)
    }

    // 同一个伴生锁跨越令牌轮换和原子替换。等待锁时让出线程并响应取消。
    static func refresh(at path: String, recordKey: String, tokenKey: String, oldToken: String?,
                        updateLastRefresh: Bool = false, isValid: (Object) -> Bool = { _ in true },
                        rotate: (Object) async -> Object?) async throws -> Object? {
        try Task.checkCancellation()
        let fd = open(path + ".lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        defer { flock(fd, LOCK_UN) }

        try Task.checkCancellation()
        guard let before = readObject(at: path)?[recordKey] as? Object, isValid(before) else { return nil }
        guard before[tokenKey] as? String == oldToken else { return before }
        let patch = await rotate(before)
        try Task.checkCancellation()

        // 外部 CLI 不一定遵守伴生锁，网络请求期间它也可能已经刷新或切换账号。
        while true {
            try Task.checkCancellation()
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            guard var root = HTTP.json(data), var latest = root[recordKey] as? Object, isValid(latest) else { return nil }
            guard latest[tokenKey] as? String == oldToken else { return latest }
            guard let patch, latest["refresh_token"] as? String == before["refresh_token"] as? String else { return nil }
            for (key, value) in patch {
                latest[key] = value is NSNull ? nil : value
            }
            root[recordKey] = latest
            if updateLastRefresh { root["last_refresh"] = DateParse.isoString(Date()) }
            if try write(root, to: path, replacing: data) { return latest }
            // 暂存期间源文件发生变化，只重做合并，不再请求新令牌。
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private static func write(_ root: Object, to path: String, replacing original: Data) throws -> Bool {
        guard JSONSerialization.isValidJSONObject(root) else { throw CocoaError(.propertyListWriteInvalid) }
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted])
        try Task.checkCancellation()
        // 临时文件从创建起即为 0600，与目标在同一目录，rename 原子替换。
        var template = Array((path + ".XXXXXX").utf8CString)
        let fd = mkstemp(&template)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let temporary = String(cString: template)
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { unlink(temporary) }
        try handle.write(contentsOf: data)
        try handle.close()
        guard try Data(contentsOf: URL(fileURLWithPath: path)) == original else { return false }
        try Task.checkCancellation()
        guard rename(temporary, path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return true
    }
}

enum Shell {
    static func minimalEnvironment(extra: [String: String] = [:]) -> [String: String] {
        let allowed = ["PATH", "HOME", "USER", "LOGNAME", "SHELL", "ZDOTDIR", "LANG", "LC_ALL", "TMPDIR"]
        let base = ProcessInfo.processInfo.environment.filter { allowed.contains($0.key) }
        return base.merging(extra) { _, value in value }
    }

    static func runAsync(_ launchPath: String, _ arguments: [String],
                         environment: [String: String] = minimalEnvironment(), timeout: TimeInterval = 5) async -> String {
        guard !Task.isCancelled, timeout.isFinite, timeout > 0 else { return "" }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        let queue = DispatchQueue(label: "local.quotarings.process")
        let (output, continuation) = AsyncStream<String>.makeStream()
        // 启动和终止串行，读管道独立进行。子进程继承管道时也不必等 EOF 才能返回。
        let stop: @Sendable () -> Void = {
            if process.isRunning { process.terminate() }
            continuation.finish()
        }
        queue.async {
            do {
                try process.run()
            } catch {
                quotaLog.error("无法启动本地命令 \(launchPath, privacy: .public)")
                continuation.finish()
                return
            }
            DispatchQueue.global(qos: .utility).async {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                if process.terminationStatus == 0 {
                    continuation.yield(String(decoding: data, as: UTF8.self))
                }
                continuation.finish()
            }
        }
        let deadline = DispatchWorkItem {
            quotaLog.warning("本地命令超时 \(launchPath, privacy: .public)")
            stop()
        }
        queue.asyncAfter(deadline: .now() + timeout, execute: deadline)
        defer { deadline.cancel() }
        return await withTaskCancellationHandler {
            var iterator = output.makeAsyncIterator()
            return await iterator.next() ?? ""
        } onCancel: {
            queue.async(execute: stop)
        }
    }
}

enum DateParse {
    private static let withFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let plain = ISO8601DateFormatter()

    static func iso(_ text: Any?) -> Date? {
        guard let text = text as? String else { return nil }
        return withFraction.date(from: text) ?? plain.date(from: text)
    }

    static func isoString(_ date: Date) -> String { withFraction.string(from: date) }

    static func timestamp(_ seconds: Double) -> Date? {
        guard seconds.isFinite, seconds >= Date.distantPast.timeIntervalSince1970,
              seconds <= Date.distantFuture.timeIntervalSince1970 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}

extension Double {
    static func finiteNumber(_ any: Any?) -> Double? {
        guard let number = any as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite else { return nil }
        return number.doubleValue
    }

    static func fromPercentValue(_ any: Any?) -> Double? {
        guard var text = any as? String else { return finiteNumber(any) }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasSuffix("%") { text.removeLast() }
        guard let value = Double(text.trimmingCharacters(in: .whitespaces)), value.isFinite else { return nil }
        return value
    }
}
