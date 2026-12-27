import Foundation
import CoreGraphics

enum WorkspaceLayout {
    static func savedWindowFrame(_ saved: String?) -> CGRect? {
        guard let saved else { return nil }
        let values = saved.split(whereSeparator: \.isWhitespace)
        guard values.count >= 4 else { return nil }
        let frame = values.prefix(4).compactMap { Double($0) }
        guard frame.count == 4, frame.allSatisfy(\.isFinite), frame[2] > 0, frame[3] > 0 else { return nil }
        return CGRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3])
    }

    static func fitWindowFrame(_ frame: CGRect, in visible: CGRect) -> CGRect {
        var fitted = frame
        fitted.size.width = min(fitted.width, visible.width)
        fitted.size.height = min(fitted.height, visible.height)
        fitted.origin.x = min(max(fitted.minX, visible.minX), visible.maxX - fitted.width)
        fitted.origin.y = min(max(fitted.minY, visible.minY), visible.maxY - fitted.height)
        return fitted
    }

    static let compactWidgetHeight: CGFloat = 84
    static let widgetHeight: CGFloat = 140
    static let tallWidgetHeight: CGFloat = 296
    static let widgetGap: CGFloat = 16

    enum WidgetSize: CaseIterable {
        case small, medium, large

        var title: String {
            switch self {
            case .small: return "Маленький"
            case .medium: return "Средний"
            case .large: return "Большой"
            }
        }

        var columns: Int { self == .small ? 1 : 2 }
        var rows: Int { self == .large ? 2 : 1 }
        var height: CGFloat { self == .large ? WorkspaceLayout.tallWidgetHeight : WorkspaceLayout.widgetHeight }

        static func closest(widthInColumns: CGFloat, height: CGFloat) -> Self {
            allCases.min {
                distance(to: $0, widthInColumns: widthInColumns, height: height) <
                distance(to: $1, widthInColumns: widthInColumns, height: height)
            } ?? .small
        }

        private static func distance(to size: Self, widthInColumns: CGFloat, height: CGFloat) -> CGFloat {
            let widthError = widthInColumns - CGFloat(size.columns)
            let heightError = (height - size.height) / (WorkspaceLayout.widgetHeight + WorkspaceLayout.widgetGap)
            return widthError * widthError + heightError * heightError
        }
    }

    static func widgetColumns(for width: CGFloat) -> Int { width >= 920 ? 3 : 2 }

    static func widgetOrigin(desired: CGFloat, widgetWidth: CGFloat, gridWidth: CGFloat) -> CGFloat {
        max(0, min(desired, gridWidth - widgetWidth))
    }

    static func packWidgets<T>(_ widgets: [(value: T, span: Int)], columns: Int) -> [[(value: T, span: Int)]] {
        var rows: [[(value: T, span: Int)]] = []
        var row: [(value: T, span: Int)] = []
        var occupied = 0
        for widget in widgets {
            let span = min(columns, max(1, widget.span))
            if occupied + span > columns {
                rows.append(row)
                row = []
                occupied = 0
            }
            row.append((widget.value, span))
            occupied += span
        }
        if !row.isEmpty { rows.append(row) }
        return rows
    }
}
