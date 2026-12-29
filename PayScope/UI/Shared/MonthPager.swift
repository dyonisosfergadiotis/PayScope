import SwiftUI

/// Swipe progress that only small views observe, so the rest of the screen
/// stays untouched until the pager has come to rest.
@MainActor
@Observable
final class MonthPagerState {
    /// The month under the finger, or nil while the pager rests.
    fileprivate(set) var visibleMonth: Date?
    fileprivate var returnRequest = 0

    /// Scrolls back to the current month when a swipe has not been committed.
    func returnToCurrentMonth() {
        returnRequest += 1
    }
}

/// Horizontally paged months backed by a native scroll view, so tracking,
/// momentum and interruption behave like every other system pager.
struct MonthPager<Page: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The month the rest of the screen shows. Changing it scrolls the pager.
    let month: Date
    let state: MonthPagerState
    var isScrollEnabled = true
    /// Called once a swipe has come to rest on another month.
    let onSwipe: (Date) -> Void
    @ViewBuilder let page: (Date) -> Page

    @State private var pageID: Int?
    @State private var targetID: Int?
    @State private var isUserDriven = false
    @State private var pendingSwipeIDs: Set<Int> = []
    @State private var pageOpacity = 1.0

    /// Changes only when the parent provides new content, not while scrolling.
    private let contentToken = MonthPagerContentToken()

    init(
        month: Date,
        state: MonthPagerState,
        isScrollEnabled: Bool = true,
        onSwipe: @escaping (Date) -> Void,
        @ViewBuilder page: @escaping (Date) -> Page
    ) {
        self.month = month
        self.state = state
        self.isScrollEnabled = isScrollEnabled
        self.onSwipe = onSwipe
        self.page = page
        _pageID = State(initialValue: MonthPageID.id(for: month))
    }

    private var monthID: Int {
        MonthPageID.id(for: month)
    }

    var body: some View {
        GeometryReader { proxy in
            // A zero-width layout pass would make every page visible at once.
            if proxy.size.width > 1 {
                ScrollView(.horizontal) {
                    MonthPagerPages(token: contentToken, size: proxy.size, page: page)
                        .equatable()
                }
                .scrollIndicators(.hidden)
                .scrollDisabled(!isScrollEnabled)
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $pageID)
                .scrollClipDisabled()
                .opacity(pageOpacity)
                .onScrollPhaseChange { _, phase in
                    handlePhase(phase)
                }
            }
        }
        .onChange(of: pageID) { _, newID in
            guard isUserDriven, let newID else { return }
            state.visibleMonth = MonthPageID.date(for: newID)
        }
        .onChange(of: monthID) { _, newID in
            // Swipes already moved the pager; only follow outside changes.
            guard pendingSwipeIDs.remove(newID) == nil else { return }
            show(newID)
        }
        .onChange(of: state.returnRequest) { _, _ in
            show(monthID)
        }
        .onDisappear {
            state.visibleMonth = nil
        }
    }

    private func handlePhase(_ phase: ScrollPhase) {
        switch phase {
        case .interacting:
            isUserDriven = true
        case .animating:
            isUserDriven = false
        case .idle:
            if isUserDriven, let pageID {
                commitSwipe(to: pageID)
            }
            state.visibleMonth = nil
            isUserDriven = false
        default:
            break
        }
    }

    private func commitSwipe(to id: Int) {
        guard id != monthID else { return }
        pendingSwipeIDs.insert(id)
        onSwipe(MonthPageID.date(for: id))
    }

    private func show(_ id: Int) {
        isUserDriven = false
        state.visibleMonth = nil
        pendingSwipeIDs.removeAll()
        targetID = id
        guard let current = pageID, current != id else {
            jump(to: id)
            return
        }

        if reduceMotion {
            jump(to: id)
            pageOpacity = 0
            Task { @MainActor in
                await waitForRender()
                withAnimation(PayScopeMotion.fade) {
                    pageOpacity = 1
                }
            }
        } else if abs(id - current) == 1 {
            withAnimation(PayScopeMotion.standard) {
                pageID = id
            }
        } else {
            // Long jumps start next door: the direction stays readable without
            // racing through every month in between.
            jump(to: id > current ? id - 1 : id + 1)
            Task { @MainActor in
                await waitForRender()
                guard targetID == id, !isUserDriven else { return }
                withAnimation(PayScopeMotion.standard) {
                    pageID = id
                }
            }
        }
    }

    /// Lets the starting state reach the screen before animating away from it.
    private func waitForRender() async {
        try? await Task.sleep(for: .milliseconds(30))
    }

    private func jump(to id: Int) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            pageID = id
        }
    }
}

private final class MonthPagerContentToken {}

/// Crossing a page boundary updates the scroll position; comparing the token
/// keeps that from rebuilding every day cell in the middle of a swipe.
private struct MonthPagerPages<Page: View>: View, Equatable {
    let token: MonthPagerContentToken
    let size: CGSize
    let page: (Date) -> Page

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.token === rhs.token && lhs.size == rhs.size
    }

    var body: some View {
        LazyHStack(spacing: 0) {
            ForEach(MonthPageID.range, id: \.self) { id in
                page(MonthPageID.date(for: id))
                    .frame(width: size.width, height: size.height)
            }
        }
        .scrollTargetLayout()
    }
}

/// Months as consecutive integers, independent of time zone changes.
enum MonthPageID {
    static let yearRadius = 100

    static let range: Range<Int> = {
        let year = Calendar.current.component(.year, from: Date())
        return (year - yearRadius) * 12..<(year + yearRadius + 1) * 12
    }()

    static func id(for date: Date, calendar: Calendar = .current) -> Int {
        let components = calendar.dateComponents([.year, .month], from: date)
        return (components.year ?? 0) * 12 + (components.month ?? 1) - 1
    }

    static func date(for id: Int, calendar: Calendar = .current) -> Date {
        calendar.date(from: DateComponents(year: id / 12, month: id % 12 + 1)) ?? Date()
    }
}
