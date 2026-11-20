import SwiftUI

/// One adaptive card grid for the whole library, split into pinned date sections.
///
/// A single `LazyVGrid` (rather than one grid per group inside a `LazyVStack`) keeps the
/// column widths consistent and lets SwiftUI reuse the rows while scrolling a long library.
/// The date headers pin to the top of the scrolling area.
struct LibraryGrid: View {
    let groups: [RecentGroup]

    /// 200–260 pt cards: five columns at the default window width, four at the minimum.
    private let columns = [
        GridItem(.adaptive(minimum: 208, maximum: 286), spacing: 18, alignment: .top)
    ]

    var body: some View {
        LazyVGrid(
            columns: columns,
            alignment: .leading,
            spacing: 18,
            pinnedViews: [.sectionHeaders]
        ) {
            ForEach(groups) { group in
                Section {
                    ForEach(group.entries) { entry in
                        HomeCard(entry: entry)
                    }
                } header: {
                    DateGroupHeader(title: group.title, count: group.entries.count)
                        .padding(.top, 8)
                        .padding(.bottom, 4)
                        .background(Theme.window)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
