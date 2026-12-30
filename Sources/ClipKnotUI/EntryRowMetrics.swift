import SwiftUI

/// Shared measures of a list row, so the text of every type starts at the same place: the type
/// icon, colour swatch and image thumbnail all fill one square column.
public enum EntryRowMetrics {
    /// Side of the leading square that holds a type icon, colour swatch or image thumbnail.
    public static let iconSide: CGFloat = AreaTableStyle.roomy.leadingSide
}
