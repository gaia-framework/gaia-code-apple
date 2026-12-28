import Foundation

struct SessionColumns {
    let width: CGFloat
    let preferred: CGFloat

    var fits: Bool { width >= 800 }

    func size(offset: CGFloat = 0) -> CGFloat {
        let baseline = preferred > 0 ? preferred : (width * 0.49).rounded()
        guard fits else { return 0 }
        let maximum = min(760, width - 380)
        let start = max(410, min(maximum, baseline))
        return min(maximum, max(410, start + offset))
    }
}
