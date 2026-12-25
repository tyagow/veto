import CoreGraphics

/// Every place of the big panel, from the size of the monitor and the text size the person picked. Works for a wide, a very
/// wide and a standing monitor. Pure, so the tests can ask it about any monitor.
struct MiniBoxPanelLayout: Equatable {
    let size: CGSize
    /// The reading scale of the app, from 1.0.
    let text: CGFloat

    init(size: CGSize, text: CGFloat = 1) {
        self.size = CGSize(width: max(320, size.width), height: max(320, size.height))
        self.text = max(0.8, text)
    }

    var isTall: Bool { size.height > size.width }
    /// One point of the drawing, which is 1600×900, or 1000×1500 on a standing monitor.
    var unit: CGFloat { isTall ? min(size.width / 1000, size.height / 1500) : min(size.width / 1600, size.height / 900) }
    func p(_ value: CGFloat) -> CGFloat { value * unit }
    /// Text that is read: it follows the reading scale.
    func t(_ value: CGFloat) -> CGFloat { value * unit * text }
    /// Large titles grow less: they are already large.
    func big(_ value: CGFloat) -> CGFloat { value * unit * (1 + (text - 1) * 0.35) }

    /// An option of the question card. With many options each one gets lower, so the card always fits over the bar.
    func optionHeight(count: Int) -> CGFloat {
        let room = stage.height - p(104) - big(62) - t(34) * 2 - p(52) - p(40)
        return max(t(38), min(p(30) + t(48), room / CGFloat(max(1, count)) - p(12)))
    }

    /// The bar takes a second line when its names do not fit in one: on a standing monitor, or with large text.
    var isBarStacked: Bool { isTall || size.width < p(260) + t(1350) }
    var barHeight: CGFloat { p(44) + t(40) + (isBarStacked ? p(18) + t(32) : 0) }
    var stage: CGRect { CGRect(x: 0, y: 0, width: size.width, height: size.height - barHeight) }
    var rowHeight: CGFloat { p(26) + t(70) }

    func rows(in height: CGFloat) -> Int { max(1, min(isTall ? 9 : 5, Int(height / rowHeight))) }

    /// The first line of the page that holds the chosen one. Lines change page; they never slide.
    static func pageStart(line: Int, rows: Int) -> Int { rows > 0 ? line / rows * rows : 0 }

    // MARK: Palco

    /// -1 is the card before, 0 the chosen one, 1 the one after. Others wait behind the chosen card.
    static func offset(of index: Int, chosen: Int, count: Int) -> Int {
        guard count > 1 else { return 0 }
        var distance = (index - chosen) % count
        if distance < 0 { distance += count }
        if distance > count / 2 { distance -= count }
        return distance
    }

    /// The part of a side card that the chosen one covers.
    var sideOverlap: CGFloat { isTall ? 0 : p(110) }

    func card(offset: Int) -> CGRect {
        if isTall {
            let front = CGRect(x: p(50), y: p(50), width: size.width - p(100), height: stage.height * 0.7)
            guard offset != 0 else { return front }
            let width = (front.width - p(30)) / 2
            let top = front.maxY + p(34)
            return CGRect(x: offset < 0 ? front.minX : front.maxX - width, y: top, width: width, height: stage.height - top - p(20))
        }
        let width = min(size.width - p(640), p(1240))
        let front = CGRect(x: (size.width - width) / 2, y: p(46), width: width, height: stage.height - p(70))
        guard offset != 0 else { return front }
        // The far edge turns towards the person and grows, so it needs a little room to stay on the monitor.
        let side = min(p(480), front.minX + sideOverlap - p(34))
        return CGRect(x: offset < 0 ? front.minX - side + sideOverlap : front.maxX - sideOverlap, y: front.minY + p(50),
                      width: side, height: front.height - p(100))
    }

    // MARK: Faixas

    func band(_ index: Int, chosen: Int, count: Int) -> CGRect {
        let long = isTall ? stage.height : size.width
        let thin = min(p(isTall ? 200 : 280), long * 0.42 / CGFloat(max(1, count - 1)))
        let wide = long - thin * CGFloat(max(0, count - 1))
        let start = CGFloat(index) * thin + (index > chosen ? wide - thin : 0)
        let length = index == chosen ? wide : thin
        return isTall ? CGRect(x: 0, y: start, width: size.width, height: length)
            : CGRect(x: start, y: 0, width: length, height: stage.height)
    }

    // MARK: Enlarged

    var openList: CGRect {
        let top = p(116)
        return isTall ? CGRect(x: p(36), y: top, width: size.width - p(72), height: min(rowHeight * 4, stage.height * 0.36))
            : CGRect(x: p(36), y: top, width: p(540) * (1 + (text - 1) * 0.65), height: stage.height - top - p(16))
    }

    /// The dark area behind the text in Faixas: from the text to the edge of the monitor.
    var openPane: CGRect {
        isTall ? CGRect(x: 0, y: openText.minY - p(26), width: size.width, height: stage.height - openText.minY + p(26))
            : CGRect(x: openText.minX - p(44), y: 0, width: size.width - openText.minX + p(44), height: stage.height)
    }

    var openText: CGRect {
        if isTall {
            let top = openList.maxY + p(50)
            return CGRect(x: p(60), y: top, width: size.width - p(120), height: stage.height - top - p(20))
        }
        let left = openList.maxX + p(90)
        // A line of text stays short enough to read on a very wide monitor.
        return CGRect(x: left, y: p(116), width: min(size.width - left - p(70), p(1080)), height: stage.height - p(116) - p(24))
    }
}
