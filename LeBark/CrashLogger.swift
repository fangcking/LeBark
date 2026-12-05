import Foundation
import Darwin

// C 函数指针不能捕获上下文，路径和 handler 都必须是全局的
private let crashLogPath: String = {
    FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
        .appendingPathComponent("crash_log.txt").path ?? ""
}()

/// 用 POSIX write 写文件：在信号处理器里也是安全的（Foundation 的 write 不是）
private func writeCrashText(_ text: String) {
    guard !crashLogPath.isEmpty else { return }
    text.withCString { cstr in
        let fd = open(crashLogPath, O_WRONLY | O_CREAT | O_TRUNC, mode_t(0o644))
        if fd >= 0 {
            _ = write(fd, cstr, strlen(cstr))
            close(fd)
        }
    }
}

private func lebarkCrashHandler(_ exception: NSException) {
    let stack = exception.callStackSymbols.prefix(14).joined(separator: "\n")
    let text = "崩溃时间：\(Date())\n\(exception.name.rawValue)\n原因：\(exception.reason ?? "未知")\n\n\(stack)\n"
    writeCrashText(text)
}

/// Swift 层崩溃（数组越界、强制解包 nil、列表更新冲突等）走信号，不会走 NSException
private func lebarkSignalHandler(_ sig: Int32) {
    let name: String
    switch sig {
    case SIGABRT: name = "SIGABRT"
    case SIGSEGV: name = "SIGSEGV"
    case SIGBUS:  name = "SIGBUS"
    case SIGFPE:  name = "SIGFPE"
    case SIGILL:  name = "SIGILL"
    default:      name = "signal(\(sig))"
    }
    writeCrashText("崩溃类型：\(name)\n时间：\(Date())\n（Swift 层崩溃，信号捕获）\n")
    // 恢复默认处理并重新抛出，保证 App 仍按系统正常退出
    signal(sig, SIG_DFL)
    raise(sig)
}

/// 记录未捕获异常与信号崩溃，便于闪退后直接在设置页看到原因（不用连电脑看日志）
enum CrashLogger {
    private static var fileURL: URL? {
        guard !crashLogPath.isEmpty else { return nil }
        return URL(fileURLWithPath: crashLogPath)
    }

    static func install() {
        NSSetUncaughtExceptionHandler(lebarkCrashHandler)
        for sig in [SIGABRT, SIGSEGV, SIGBUS, SIGFPE, SIGILL] {
            signal(sig, lebarkSignalHandler)
        }
    }

    static func read() -> String? {
        guard let url = fileURL else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    static func clear() {
        guard let url = fileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
