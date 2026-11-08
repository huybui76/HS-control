import Testing
import Foundation
import CoreGraphics
@testable import HSControlCore

/// Phase 1 — Zoom & Ruler.
///
/// Chỉ kiểm những gì đo được bằng số: ánh xạ slider, chọn khoảng tick, và
/// bất biến "zoom không đổi timestamp". Những thứ này là toán thuần nên
/// không cần app chạy.
@Suite("Timeline zoom math")
struct TimelineZoomMathTests {

    // Bản sao hằng số của AppModel+Timeline (target test chỉ có Core).
    private let minPixels: Double = 0.5
    private let maxPixels: Double = 800
    private let defaultViewportSeconds: Double = 180

    private func pixelsPerSecond(forSlider value: Double) -> Double {
        let low = log(minPixels)
        let high = log(maxPixels)
        let clamped = Swift.min(Swift.max(value, 0), 1)
        return exp(low + (high - low) * clamped)
    }

    private func slider(forPixels px: Double) -> Double {
        let low = log(minPixels)
        let high = log(maxPixels)
        return Swift.min(Swift.max((log(Swift.max(px, minPixels)) - low) / (high - low), 0), 1)
    }

    /// Bản sao `tickInterval()` của TimelineDraw.
    private func tickInterval(pixelsPerSecond px: CGFloat) -> Double {
        let candidates: [Double] = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600]
        let targetPixels: CGFloat = 70
        for candidate in candidates {
            if CGFloat(candidate) * px >= targetPixels { return candidate }
        }
        return 600
    }

    // MARK: - Ánh xạ slider

    @Test("Slider 0 / 1 cho đúng biên 0,5 và 800 px/s")
    func sliderBounds() {
        #expect(abs(pixelsPerSecond(forSlider: 0) - 0.5) < 0.0001)
        #expect(abs(pixelsPerSecond(forSlider: 1) - 800) < 0.0001)
    }

    @Test("Slider là thang log: mỗi bước bằng nhau nhân cùng một hệ số")
    func sliderIsLogarithmic() {
        let a = pixelsPerSecond(forSlider: 0.2)
        let b = pixelsPerSecond(forSlider: 0.4)
        let c = pixelsPerSecond(forSlider: 0.6)
        #expect(abs((b / a) - (c / b)) < 0.001, "không phải thang log")
    }

    @Test("Mặc định 180s tương ứng 5 px/s và slider ≈ 0.3121")
    func defaultViewportMapping() {
        let px = 900.0 / defaultViewportSeconds
        #expect(abs(px - 5.0) < 0.0001)
        #expect(abs(slider(forPixels: px) - 0.3121) < 0.001)
    }

    @Test("Slider 50% là 20 px/s (viewport 45s), KHÔNG phải mặc định 180s")
    func sliderHalfIsNotDefault() {
        let half = pixelsPerSecond(forSlider: 0.5)
        #expect(abs(half - 20.0) < 0.0001)
        #expect(abs(900.0 / half - 45.0) < 0.01)
        // Mặc định nằm ở 0.3121, không phải 0.5 — ghi lại để không ai nhầm.
        #expect(abs(slider(forPixels: 5.0) - 0.5) > 0.1)
    }

    @Test("Ngoài biên bị kẹp, không sinh giá trị vô lý")
    func sliderClamps() {
        #expect(pixelsPerSecond(forSlider: -5) == 0.5)
        // exp(log(800)) trả 799.9999999999999 nên phải so với dung sai.
        #expect(abs(pixelsPerSecond(forSlider: 9) - 800) < 0.0001)
    }

    @Test("pixelsPerSecond luôn trong khoảng 0,5…800")
    func pixelRangeHolds() {
        for step in 0...100 {
            let px = pixelsPerSecond(forSlider: Double(step) / 100)
            #expect(px >= 0.5 - 0.0001 && px <= 800 + 0.0001, "ra ngoài biên: \(px)")
        }
    }

    // MARK: - Khoảng tick của ruler

    @Test("Tick luôn đủ rộng để đọc, không bao giờ dày đặc")
    func tickSpacingNeverTooDense() {
        // Quét toàn dải zoom: mọi mức phải cho khoảng tick >= 70pt.
        var slider = 0.0
        while slider <= 1.0 {
            let px = CGFloat(pixelsPerSecond(forSlider: slider))
            let interval = tickInterval(pixelsPerSecond: px)
            let spacing = CGFloat(interval) * px
            #expect(spacing >= 70, "slider \(slider): \(interval)s × \(px)px = \(spacing)pt < 70")
            slider += 0.02
        }
    }

    @Test("Tick chọn ứng viên NHỎ NHẤT đạt 70pt — không thưa hơn mức cần thiết")
    func tickPicksSmallestSufficientInterval() {
        let allowed: [Double] = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600]
        var slider = 0.0
        while slider <= 1.0 {
            let px = CGFloat(pixelsPerSecond(forSlider: slider))
            let interval = tickInterval(pixelsPerSecond: px)
            guard let index = allowed.firstIndex(of: interval) else {
                #expect(Bool(false), "tick không nằm trong danh sách: \(interval)")
                slider += 0.02
                continue
            }
            // Ứng viên trước đó phải KHÔNG đủ 70pt (nếu có), tức không chọn thưa hơn cần thiết.
            if index > 0 {
                let previous = allowed[index - 1]
                #expect(CGFloat(previous) * px < 70,
                        "slider \(slider): đáng lẽ chọn \(previous)s thay vì \(interval)s")
            }
            slider += 0.02
        }
    }

    @Test("Ở mặc định 5px/s, tick là 15 giây (đo thực tế: 75pt)")
    func defaultTickIsFifteenSeconds() {
        let interval = tickInterval(pixelsPerSecond: 5)
        #expect(interval == 15)
        #expect(abs(CGFloat(interval) * 5 - 75) < 0.001)
    }

    @Test("Zoom in 1,25× làm khoảng tick mịn hơn, không làm lệch mốc")
    func zoomInRefinesTicks() {
        let before = tickInterval(pixelsPerSecond: 5)
        let zoomed = (0..<5).reduce(5.0) { value, _ in value * 1.25 }
        let after = tickInterval(pixelsPerSecond: CGFloat(zoomed))
        #expect(after < before, "zoom in phải cho tick mịn hơn: \(before) -> \(after)")
        // Tick vẫn là mốc tròn, không phải số lẻ tuỳ ý.
        let allowed: [Double] = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600]
        #expect(allowed.contains(after))
    }

    /// Xác nhận lại phép đo từ app thật: 5 lần zoom in cho 15,26 px/s.
    @Test("5 lần zoom in = 1,25^5, khớp số đo thực tế 15,26 px/s")
    func fiveZoomStepsMatchMeasurement() {
        let px = (0..<5).reduce(5.0) { value, _ in value * 1.25 }
        #expect(abs(px - 15.259) < 0.01)
        // Thực đo trên app: cue cách 10s hiện ở 152,6pt lý thuyết; đo được 155pt.
        #expect(abs(10 * px - 152.59) < 0.1)
    }
}
