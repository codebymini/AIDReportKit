#if canImport(SwiftUI) && canImport(Charts) && !os(watchOS)
import SwiftUI

/// The report's text sizes, in points. SwiftUI's text styles are larger on iOS than on macOS, and
/// follow the reader's text size setting, so a page laid out on a Mac ran past the bottom of the
/// sheet when an iPhone made the PDF, taking the footer with it. These are the macOS sizes of the
/// text styles the pages were laid out with, so a PDF reads the same whichever device made it.
enum ReportFont {
    static let title2 = Font.system(size: 17)
    static let title3 = Font.system(size: 15)
    static let headline = Font.system(size: 13, weight: .bold)
    static let subheadline = Font.system(size: 11)
    static let callout = Font.system(size: 12)
    static let caption = Font.system(size: 10)
    static let caption2 = Font.system(size: 10)
}
#endif
