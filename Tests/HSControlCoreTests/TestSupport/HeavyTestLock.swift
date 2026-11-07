import Foundation

/// Khoá dùng chung cho các test "nặng" (audio realtime + UDP burst).
///
/// Vì sao cần: Swift Testing chạy các SUITE song song. `.serialized` chỉ tuần tự hoá
/// bên trong một suite, không ngăn suite đo clock audio theo thời gian thực chạy cùng
/// lúc với suite đẩy 100.000 datagram UDP. Dưới tranh chấp CPU:
///
/// - engine tick 10 ms bị đói -> clock không kịp đổi nguồn trong hạn test,
/// - kernel UDP buffer tràn -> mất packet thật.
///
/// Cả hai là hiện tượng của MÔI TRƯỜNG ĐO, không phải lỗi sản phẩm: chạy riêng hoặc
/// `--no-parallel` thì 269/269 pass. Khoá này làm kết quả tất định để cổng phát hành
/// không báo động giả, mà KHÔNG nới lỏng bất kỳ assertion nào.
public enum HeavyTestLock {

    private static let semaphore = DispatchSemaphore(value: 1)

    /// Chạy `body` khi độc quyền tài nguyên realtime/socket.
    public static func run<T>(_ body: () throws -> T) rethrows -> T {
        semaphore.wait()
        defer { semaphore.signal() }
        return try body()
    }

    /// Biến thể async. Không gọi `wait` trực tiếp được trong async context nên
    /// dùng `tryAcquire` + nhường scheduler.
    public static func run<T>(_ body: () async throws -> T) async rethrows -> T {
        while !tryAcquire() {
            try? await Task.sleep(for: .milliseconds(5))
        }
        defer { semaphore.signal() }
        return try await body()
    }

    /// Lấy khoá không chặn. Tách riêng để dùng được trong async context.
    private static func tryAcquire() -> Bool {
        semaphore.wait(timeout: .now()) == .success
    }
}
