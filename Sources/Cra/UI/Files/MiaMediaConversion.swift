import Foundation

/// A private, short-lived local movie for codecs missing from AVFoundation.
/// Input is an already-open file descriptor. Playlists cannot request other files or network protocols.
@MainActor
final class MiaMediaConversion {
    private let process = Process()
    private let folder: URL
    private var deadline: Task<Void,Never>?
    init() throws {
        guard let bin = ["/opt/homebrew/bin/ffmpeg","/usr/local/bin/ffmpeg"].first(where:FileManager.default.isExecutableFile(atPath:))
        else { throw MediaError.noDecoder }
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("mia-media-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        process.executableURL = URL(fileURLWithPath:bin)
    }
    enum MediaError: LocalizedError {
        case noDecoder, unsupported
        var errorDescription:String? {
            self == .noDecoder
                ? L10n.via("This codec requires FFmpeg on your Mac.", "系统不支持此编码，需要本机 FFmpeg。")
                : L10n.via("Conversion failed. The file may be damaged, use an unsupported codec, or exceed the preview limit.", "转码未完成，文件损坏、编码不支持或已超过预览限制。")
        }
    }
    func convert(_ file: URL) async throws -> URL {
        let out = folder.appendingPathComponent("preview.mp4")
        let input = try FileHandle(forReadingFrom:file)
        defer { try? input.close() }
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.arguments = ["-nostdin","-v","error","-protocol_whitelist","pipe","-threads","2","-i","pipe:0",
                             "-map","0:v:0?","-map","0:a:0?","-sn","-dn","-map_metadata","-1",
                             "-vf","scale='min(1920,iw)':-2:force_divisible_by=2:force_original_aspect_ratio=decrease",
                             "-c:v","libx264","-pix_fmt","yuv420p","-threads","2","-preset","veryfast","-c:a","aac",
                             "-fs","536870912","-t","600",out.path]
        deadline = Task { [weak self] in
            do { try await Task.sleep(nanoseconds:120_000_000_000) } catch { return }
            self?.cancel()
        }
        defer { deadline?.cancel() }
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { p in continuation.resume(returning:p.terminationStatus) }
            do { try process.run() } catch { continuation.resume(throwing:error) }
        }
        guard status == 0 else { throw MediaError.unsupported }
        return out
    }
    func cancel() {
        deadline?.cancel()
        if process.isRunning { process.terminate() }
        try? FileManager.default.removeItem(at:folder)
    }
    deinit { try? FileManager.default.removeItem(at:folder) }
}
