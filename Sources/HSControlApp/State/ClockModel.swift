import Foundation
import Observation
import HSControlCore

/// Nguồn dữ liệu thời gian cho UI, tách khỏi `AppModel`.
///
/// Vì sao tách: `transport` đổi 60 lần/giây. Nếu nó là thuộc tính của AppModel thì MỌI view
/// đọc AppModel đều bị invalidate 60 Hz — kể cả panel trái/phải không liên quan.
/// Đặt trong object riêng để chỉ những view thật sự hiển thị thời gian mới re-render.
@MainActor
@Observable
final class ClockModel {
    var transport: TransportSnapshot = .empty

    var frame: Double { transport.frame }
    var fps: FPS { transport.fps }
    var timecode: String { transport.timecode }
    var isPlaying: Bool { transport.isPlaying }
    var seconds: Double { transport.seconds }
}
