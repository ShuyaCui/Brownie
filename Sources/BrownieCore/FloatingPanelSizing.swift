import Foundation

public struct FloatingPanelSize: Equatable, Sendable {
    public let width: Double
    public let height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

public enum FloatingPanelSizing {
    public static let defaultFullSize = FloatingPanelSize(width: 340, height: 380)
    public static let fullMinSize = FloatingPanelSize(width: 280, height: 200)
    public static let fullMaxSize = FloatingPanelSize(width: 720, height: 920)

    public static func isValidFullPanelSize(width: Double, height: Double) -> Bool {
        width.isFinite
            && height.isFinite
            && width >= fullMinSize.width - 1.0
            && height >= fullMinSize.height - 1.0
    }

    public static func shouldRecordUserResize(
        isApplyingProgrammaticFrame: Bool,
        isMiniMode: Bool,
        currentRenderedMiniMode: Bool,
        width: Double,
        height: Double
    ) -> Bool {
        !isApplyingProgrammaticFrame
            && !isMiniMode
            && !currentRenderedMiniMode
            && isValidFullPanelSize(width: width, height: height)
    }

    public static func resolveFullPanelSize(
        inMemory: FloatingPanelSize?,
        persistedWidth: Double?,
        persistedHeight: Double?,
        visibleMaxWidth: Double?,
        visibleMaxHeight: Double?
    ) -> FloatingPanelSize {
        let preferred: FloatingPanelSize
        if let inMemory, isValidFullPanelSize(width: inMemory.width, height: inMemory.height) {
            preferred = inMemory
        } else if let persistedWidth,
                  let persistedHeight,
                  isValidFullPanelSize(width: persistedWidth, height: persistedHeight) {
            preferred = FloatingPanelSize(width: persistedWidth, height: persistedHeight)
        } else {
            preferred = defaultFullSize
        }

        let maxW = visibleMaxWidth.map {
            max(fullMinSize.width, min(fullMaxSize.width, $0 - 16))
        } ?? fullMaxSize.width
        let maxH = visibleMaxHeight.map {
            max(fullMinSize.height, min(fullMaxSize.height, $0 - 16))
        } ?? fullMaxSize.height

        let clampedW = min(max(preferred.width.rounded(), fullMinSize.width), maxW)
        let clampedH = min(max(preferred.height.rounded(), fullMinSize.height), maxH)
        return FloatingPanelSize(width: clampedW, height: clampedH)
    }
}
