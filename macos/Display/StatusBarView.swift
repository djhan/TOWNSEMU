import AppKit

/// 창 아래에서 드라이브 접근 상태와 특정 게임용 보조 정보를 표시하는 뷰.
final class StatusBarView: NSView {
    static let height: CGFloat = 20

    private var status = TownsStatus()
    private var imageRect = CGRect.zero
    private var imageScale: CGFloat = 1

    override var isFlipped: Bool { true }

    /// 표시 내용이 바뀐 경우에만 다시 그린다.
    ///
    /// - Parameters:
    ///   - status: 새 상태.
    ///   - imageRect: 화면 뷰 안의 게스트 화면 영역. 게임용 표시를 게임 화면 위치에 맞추는 데 쓴다.
    ///   - imageSize: 게스트 화면의 픽셀 크기.
    func update(status: TownsStatus, imageRect: CGRect, imageSize: CGSize) {
        let imageScale = imageSize.width > 0 ? imageRect.width / imageSize.width : 1
        guard status != self.status || imageRect != self.imageRect || imageScale != self.imageScale else {
            return
        }
        self.status = status
        self.imageRect = imageRect
        self.imageScale = imageScale
        needsDisplay = true
    }

    private var lamps: [(label: String, isBusy: Bool)] {
        var lamps = [(label: "CD", isBusy: status.cdBusy)]
        for drive in 0..<2 {
            lamps.append((label: "FD\(drive)", isBusy: status.floppyBusyMask & (1 << drive) != 0))
        }
        for device in 0..<6 {
            lamps.append((label: "HD\(device)", isBusy: status.scsiBusyMask & (1 << device) != 0))
        }
        return lamps
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        var x: CGFloat = 8
        for lamp in lamps {
            (lamp.isBusy ? NSColor.systemRed : NSColor.tertiaryLabelColor).setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: bounds.midY - 3, width: 6, height: 6)).fill()
            let label = lamp.label as NSString
            let size = label.size(withAttributes: attributes)
            label.draw(at: NSPoint(x: x + 9, y: bounds.midY - size.height / 2), withAttributes: attributes)
            x += 9 + size.width + 8
        }

        if status.showsStrikeCommanderGuide {
            NSColor(srgbRed: 0.5, green: 0.5, blue: 1, alpha: 1).setFill()
            for position in [320, 448, 556] {
                guideRect(from: CGFloat(position), width: 1 / imageScale).fill()
            }
        }
        if status.showsRocketRangerGuide {
            drawRocketRangerGuide(labelOrigin: x, attributes: attributes)
        }
    }

    /// 게스트 화면의 가로 픽셀 위치에 맞춘 표시줄 영역.
    private func guideRect(from position: CGFloat, width: CGFloat) -> NSRect {
        return NSRect(x: imageRect.minX + position * imageScale, y: 1, width: width * imageScale, height: bounds.height - 2)
    }

    /// 이륙 시 버튼을 누를 시점(왼쪽)과 속도 도달 여부(오른쪽), 현재 국가를 표시한다.
    private func drawRocketRangerGuide(labelOrigin: CGFloat, attributes: [NSAttributedString.Key: Any]) {
        let shouldPress = (2...5).contains(status.rocketRangerTiming) || (20...23).contains(status.rocketRangerTiming)
        (shouldPress ? NSColor.white : NSColor.black).setFill()
        guideRect(from: 200, width: 60).fill()

        let isFastEnough = status.rocketRangerSpeed >= status.rocketRangerNecessarySpeed
        (isFastEnough ? NSColor.systemGreen : NSColor.systemRed).setFill()
        guideRect(from: 440, width: 60).fill()

        let position = Int(status.rocketRangerPosition)
        let country = Self.rocketRangerCountries.indices.contains(position) ? Self.rocketRangerCountries[position] : "UNKNOWN"
        let label = country as NSString
        let size = label.size(withAttributes: attributes)
        label.draw(at: NSPoint(x: bounds.maxX - size.width - 8, y: bounds.midY - size.height / 2), withAttributes: attributes)
    }

    /// `UpdateStatusBitmapRocketRangerSpecial` 과 같은 순서의 국가 이름.
    private static let rocketRangerCountries = [
        "ATLANTIC", "USA", "CANADA", "COLUMBIA", "ARABIA", "VENEZUELA", "PERU", "BRAZIL", "CONGO", "KENYA",
        "EAST AFRICA", "WEST AFRICA", "NIGERIA", "SUDAN", "ENGLAND", "EGYPT", "U.S.S.R", "PERSIA", "LIBYA",
        "MIDEAST", "SCANDINAVIA", "ALGERIA", "SPAIN", "FRANCE", "YUGOSLAVIA", "ITALY", "GERMANY"
    ]

    // MARK: - 손쉬운 사용

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityLabel() -> String? { String(localized: "Drives in use") }
    override func accessibilityValue() -> Any? {
        return lamps.filter(\.isBusy).map(\.label).joined(separator: ", ")
    }
}

extension TownsStatus: @retroactive Equatable {
    public static func == (lhs: TownsStatus, rhs: TownsStatus) -> Bool {
        return lhs.cdBusy == rhs.cdBusy
            && lhs.floppyBusyMask == rhs.floppyBusyMask
            && lhs.scsiBusyMask == rhs.scsiBusyMask
            && lhs.showsStrikeCommanderGuide == rhs.showsStrikeCommanderGuide
            && lhs.showsRocketRangerGuide == rhs.showsRocketRangerGuide
            && lhs.rocketRangerTiming == rhs.rocketRangerTiming
            && lhs.rocketRangerSpeed == rhs.rocketRangerSpeed
            && lhs.rocketRangerNecessarySpeed == rhs.rocketRangerNecessarySpeed
            && lhs.rocketRangerPosition == rhs.rocketRangerPosition
    }
}
