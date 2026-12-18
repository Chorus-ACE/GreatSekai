////===---*- Greatdori! -*---------------------------------------------------===//
////
//// InfoBase.swift
////
//// This source file is part of the Greatdori! open source project
////
//// Copyright (c) 2025 the Greatdori! project authors
//// Licensed under Apache License v2.0
////
//// See https://greatdori.com/LICENSE.txt for license information
//// See https://greatdori.com/CONTRIBUTORS.txt for the list of Greatdori! project authors
////
////===----------------------------------------------------------------------===//
//
import SekaiKit
import SwiftUI

struct DetailViewBase<Information: Sendable & Identifiable & SekaiCachable & TitleDescribable,
                      PreviewInformation: ListGettable & SekaiCachable & SekaiTypeDescribable,
                      Content: View,
                      SwitcherDestination: View>: View where Information.ID == Int, PreviewInformation.ID == Int {
    var previewList: [PreviewInformation]?
    var initialID: Int
    var updateInformation: @Sendable (Int) async -> Information?
    var makeContent: (Information) -> Content
    var makeSwitcherDestination: () -> SwitcherDestination
    var unavailablePrompt: LocalizedStringResource
    
    init(
        previewList: [PreviewInformation]?,
        initialID: Int,
        @ViewBuilder content: @escaping (Information) -> Content,
        @ViewBuilder switcherDestination: @escaping () -> SwitcherDestination
    ) where Information: GettableByID, PreviewInformation: ExtendedTypeConvertible, PreviewInformation.ExtendedType == Information {
        self.init(previewList: previewList, initialID: initialID, updateInformation: {
            await PreviewInformation.ExtendedType.init(id: $0)
        }, content: content, switcherDestination: switcherDestination)
    }
    
    init(
        forType infoType: Information.Type,
        previewList: [PreviewInformation]?,
        initialID: Int,
        @ViewBuilder content: @escaping (Information) -> Content,
        @ViewBuilder switcherDestination: @escaping () -> SwitcherDestination
    ) where Information: GettableByID {
        self.init(previewList: previewList, initialID: initialID, updateInformation: {
            await infoType.init(id: $0)
        }, content: content, switcherDestination: switcherDestination)
    }
    init(
        previewList: [PreviewInformation]?,
        initialID: Int,
        updateInformation: @Sendable @escaping (_ id: Int) async -> Information?,
        @ViewBuilder content: @escaping (Information) -> Content,
        @ViewBuilder switcherDestination: @escaping () -> SwitcherDestination
    ) {
        self.previewList = previewList
        self.initialID = initialID
        self.updateInformation = updateInformation
        self.makeContent = content
        self.makeSwitcherDestination = switcherDestination
        self.unavailablePrompt = "Content.unavailable.\(PreviewInformation.singularName)"
    }
    
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var currentID: Int = 0
    @State private var informationLoadPromise: SekaiCache.Promise<Information?>?
    @State private var information: Information?
    @State private var infoIsAvailable = true
    @State private var showSubtitle: Bool = false
    @State private var allPreviewIDs: [Int] = []
    
    var body: some View {
        Group {
            if let information {
                if #available(iOS 26.0, macOS 26.0, *) {
                    NativeDetailSectionScrollView {
                        makeContent(information)
                    }
                    .id(information.id)
                    .scrollDisablesPopover()
                } else {
                    ScrollView {
                        HStack {
                            Spacer(minLength: 0)
                            VStack(spacing: 35) {
                                makeContent(information)
                            }
                            .environment(\.usesNativeDetailSectionHeaders, true)
                            Spacer(minLength: 0)
                        }
                        .padding()
                    }
                    .scrollDisablesPopover()
                }
            } else {
                if infoIsAvailable {
                    ExtendedConstraints {
                        ProgressView()
                    }
                } else {
                    Button(action: {
                        Task {
                            await getInformation(id: currentID)
                        }
                    }, label: {
                        ExtendedConstraints {
                            ContentUnavailableView(unavailablePrompt, systemImage: "photo.badge.exclamationmark", description: Text("Search.unavailable.description"))
                        }
                    })
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle(Text(information?.title.majorValue ?? (platform == .macOS ? String(localized: String.LocalizationValue(PreviewInformation.singularName.key)) : "")))
        .onChange(of: currentID) {
            Task {
                await getInformation(id: currentID)
            }
        }
        .task {
            currentID = initialID
            await getInformation(id: currentID)
            if let previewList {
                allPreviewIDs = previewList.map({ $0.id })
            } else {
                // Extended detail models may not provide a list; load the preview model instead.
                let previews = await PreviewInformation.allWithCache()
                guard !Task.isCancelled else { return }
                allPreviewIDs = previews?.map { $0.id } ?? []
            }
        }
        .toolbar {
            ToolbarItemGroup(content: {
                DetailsIDSwitcher(currentID: $currentID, allIDs: allPreviewIDs, destination: makeSwitcherDestination)
                    .onChange(of: currentID) {
                        information = nil
                    }
                    .onAppear {
                        showSubtitle = (sizeClass == .compact)
                    }
            })
        }
        .withSystemBackground()
    }
    
    private func getInformation(id: Int) async {
        infoIsAvailable = true
        informationLoadPromise?.cancel()
        informationLoadPromise = SekaiCache.withCache(id: "\(String(describing: Information.Type.self))Detail_\(id)", trait: .realTime) {
            await updateInformation(id)
        } .onUpdate { result, _ in
            if let information = result {
                self.information = information
//                infoIsAvailable = true
            } else {
                infoIsAvailable = false
            }
        }
    }
}

// Let the native bar provide header spacing instead of the legacy pinned-stack offsets.
extension EnvironmentValues {
    @Entry var usesNativeDetailSectionHeaders = false
}

struct DetailSectionHeaderLayout: ViewModifier {
    @Environment(\.usesNativeDetailSectionHeaders) private var usesNativeBar

    func body(content: Content) -> some View {
        if usesNativeBar {
            content
        } else {
            content
                .padding(.bottom, -40)
                .offset(y: 5)
        }
    }
}

/// Keeps section bodies mounted while sharing the system scroll edge effect with the toolbar.
@available(iOS 26.0, macOS 26.0, *)
private struct NativeDetailSectionScrollView<Content: View>: View {
    @ViewBuilder var content: Content
    @Namespace private var contentSpace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var headerOffsets: [SectionConfiguration.ID: CGFloat] = [:]
    @State private var scrollOffset: CGFloat = 0

    var body: some View {
        Group(sections: content) { sections in
            let currentSection = sections.last { section in
                !section.header.isEmpty
                    && (headerOffsets[section.id] ?? .infinity) <= scrollOffset
            }

            ScrollView {
                VStack(spacing: 35) {
                    ForEach(sections) { section in
                        VStack(spacing: 12) {
                            if !section.header.isEmpty {
                                HStack {
                                    section.header
                                }
                                .frame(maxWidth: infoContentMaxWidth)
                                .opacity(currentSection?.id == section.id ? 0 : 1)
                                .allowsHitTesting(currentSection?.id != section.id)
                                .accessibilityHidden(currentSection?.id == section.id)
                                .onGeometryChange(for: CGFloat.self) { geometry in
                                    geometry.frame(in: .named(contentSpace)).minY
                                } action: { offset in
                                    headerOffsets[section.id] = offset
                                }
                            }

                            VStack(spacing: 12) {
                                section.content
                            }

                            if !section.footer.isEmpty {
                                HStack {
                                    section.footer
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding()
                .coordinateSpace(name: contentSpace)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in
                scrollOffset = offset
            }
            .safeAreaBar(edge: .top, spacing: 0) {
                pinnedHeader(currentSection)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
        }
        .environment(\.usesNativeDetailSectionHeaders, true)
    }

    private func pinnedHeader(_ section: SectionConfiguration?) -> some View {
        ZStack {
            if let section {
                HStack {
                    section.header
                }
                .frame(maxWidth: infoContentMaxWidth)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .id(section.id)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 4)))
            }
        }
        // Animate header handoffs, without animating the scrolling content.
        .animation(.easeInOut(duration: reduceMotion ? 0.1 : 0.2), value: section?.id)
    }
}

struct SummaryViewBase<Image: View, Detail: View>: View {
    var layout: SummaryLayout
    var title: LocalizableData<String>
    var makeImageView: () -> Image
    var makeDetailView: () -> Detail
    
    init<Source: TitleDescribable>(
        _ layout: SummaryLayout,
        source: Source,
        @ViewBuilder image: @escaping () -> Image,
        @ViewBuilder detail: @escaping () -> Detail
    ) {
        self.layout = layout
        self.title = source.title
        self.makeImageView = image
        self.makeDetailView = detail
    }
    init(
        _ layout: SummaryLayout,
        title: LocalizableData<String>,
        @ViewBuilder image: @escaping () -> Image,
        @ViewBuilder detail: @escaping () -> Detail
    ) {
        self.layout = layout
        self.title = title
        self.makeImageView = image
        self.makeDetailView = detail
    }
    
    var body: some View {
        CustomGroupBox(showGroupBox: layout != .vertical(hidesDetail: true)) {
            CustomStack(axis: layout.axis) {
                makeImageView()
                if layout != .vertical(hidesDetail: true) {
                    if layout != .horizontal {
                        Spacer()
                    } else {
                        Spacer()
                            .frame(maxWidth: 15)
                    }
                    
                    VStack(alignment: layout == .horizontal ? .leading : .center) {
                        HighlightableText(title.majorValue ?? "")
                            .bold()
                            .font(platform == .iOS ? .body : .title3)
                            .layoutPriority(1)
                        makeDetailView()
                            .environment(\.isCompactHidden, layout != .horizontal)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: layout == .horizontal ? .leading : .center)
                    .multilineTextAlignment(layout == .horizontal ? .leading : .center)
                }
                Spacer(minLength: 0)
            }
            .wrapIf(layout != .horizontal) { content in
                HStack {
                    Spacer(minLength: 0)
                    content
                    Spacer(minLength: 0)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

enum SummaryLayout: Hashable {
    case horizontal
    case vertical(hidesDetail: Bool = false)
    
    var axis: Axis {
        switch self {
        case .horizontal: .horizontal
        case .vertical: .vertical
        }
    }
}

extension View {
    func preferHiddenInCompactLayout() -> some View {
        modifier(_CompactHiddenModifier())
    }
    
    func highlightKeyword(_ keyword: Binding<String>?) -> some View {
        environment(\.searchedKeyword, keyword)
    }
}

private struct _CompactHiddenModifier: ViewModifier {
    @Environment(\.isCompactHidden) private var isCompactHidden: Bool
    func body(content: Content) -> some View {
        if !isCompactHidden {
            content
        }
    }
}

extension EnvironmentValues {
    @Entry fileprivate var isCompactHidden: Bool = false
    @Entry var searchedKeyword: Binding<String>? = nil
}

@MainActor let verticalAndHorizontalLayouts: [(LocalizedStringKey, String, SummaryLayout)] = [("Filter.view.list", "list.bullet", SummaryLayout.horizontal), ("Filter.view.grid", "square.grid.2x2", SummaryLayout.vertical(hidesDetail: false))]
@MainActor let bannerLayouts: [(LocalizedStringKey, String, Bool)] = [("Filter.view.banner-and-details", "text.below.rectangle", true), ("Filter.view.banner-only", "rectangle.grid.1x2", false)]

struct SearchViewBase<Element: Identifiable & Sendable & Hashable & SekaiCachable & SekaiFilterable & SekaiSortable & SekaiSearchable & SekaiTypeDescribable, Layout, LayoutPicker: View, Container: View, Content: View, Destination: View>: View {
    var updateList: @Sendable () async -> [Element]?
    var makeLayoutPicker: (Binding<Layout>) -> LayoutPicker
    var makeContainer: (Layout, [Element], AnyView, @escaping (Element) -> AnyView) -> Container
    var makeSomeContent: (Layout, Element) -> Content
    var makeDestination: (Element, [Element]) -> Destination
    @State var currentLayout: Layout
    
    var unavailablePrompt: LocalizedStringResource
    var searchPlaceholder: LocalizedStringResource
    var getResultCountDescription: ((Int) -> LocalizedStringResource)?

    init(
        forType type: Element.Type,
        initialLayout: Layout,
        layoutOptions: [(LocalizedStringKey, String, Layout)],
        @ViewBuilder container: @escaping (_ layout: Layout, _ elements: [Element], _ content: AnyView, _ eachContent: @escaping (Element) -> AnyView) -> Container,
        @ViewBuilder eachContent: @escaping (_ layout: Layout, _ element: Element) -> Content,
        @ViewBuilder destination: @escaping (_ element: Element, _ list: [Element]) -> Destination
    ) where Element: ListGettable, Layout: Hashable, LayoutPicker == GreatSekai.LayoutPicker<Layout> {
        self.init(
            forType: type,
            initialLayout: initialLayout,
            layoutPicker: { layout in
                GreatSekai.LayoutPicker(selection: layout, options: layoutOptions)
            },
            container: container,
            eachContent: eachContent,
            destination: destination
        )
    }
    init(
        initialLayout: Layout,
        updateList: @Sendable @escaping () async -> [Element]?,
        layoutOptions: [(LocalizedStringKey, String, Layout)],
        @ViewBuilder container: @escaping (_ layout: Layout, _ elements: [Element], _ content: AnyView, _ eachContent: @escaping (Element) -> AnyView) -> Container,
        @ViewBuilder eachContent: @escaping (_ layout: Layout, _ element: Element) -> Content,
        @ViewBuilder destination: @escaping (_ element: Element, _ list: [Element]) -> Destination
    ) where Layout: Hashable, LayoutPicker == GreatSekai.LayoutPicker<Layout> {
        self.init(
            initialLayout: initialLayout,
            updateList: updateList,
            layoutPicker: { layout in
                GreatSekai.LayoutPicker(selection: layout, options: layoutOptions)
            },
            container: container,
            eachContent: eachContent,
            destination: destination
        )
    }
    init(
        forType _: Element.Type,
        initialLayout: Layout,
        @ViewBuilder layoutPicker: @escaping (Binding<Layout>) -> LayoutPicker,
        @ViewBuilder container: @escaping (_ layout: Layout, _ elements: [Element], _ content: AnyView, _ eachContent: @escaping (Element) -> AnyView) -> Container,
        @ViewBuilder eachContent: @escaping (_ layout: Layout, _ element: Element) -> Content,
        @ViewBuilder destination: @escaping (_ element: Element, _ list: [Element]) -> Destination
    ) where Element: ListGettable {
        self.init(
            initialLayout: initialLayout,
            updateList: Element.all,
            layoutPicker: layoutPicker,
            container: container,
            eachContent: eachContent,
            destination: destination
        )
    }
    init(
        initialLayout: Layout,
        updateList: @Sendable @escaping () async -> [Element]?,
        @ViewBuilder layoutPicker: @escaping (Binding<Layout>) -> LayoutPicker,
        @ViewBuilder container: @escaping (_ layout: Layout, _ elements: [Element], _ content: AnyView, _ eachContent: @escaping (Element) -> AnyView) -> Container,
        @ViewBuilder eachContent: @escaping (_ layout: Layout, _ element: Element) -> Content,
        @ViewBuilder destination: @escaping (_ element: Element, _ list: [Element]) -> Destination
    ) {
        self.updateList = updateList
        self.makeLayoutPicker = layoutPicker
        self.makeContainer = container
        self.makeSomeContent = eachContent
        self.makeDestination = destination
        self._currentLayout = .init(initialValue: initialLayout)
        self.unavailablePrompt = "Search.unavailable.\(Element.singularName)"
        self.searchPlaceholder = "Search.prompt.\(Element.pluralName)"
        let preferences = ListPreferences(scope: "list.\(Element.singularName.key)")
        self.preferences = preferences
        self._filter = .init(initialValue: preferences.filter(for: Element.filterKeys))
        self._sorter = .init(initialValue: preferences.sorter(for: Element.applicableSortingTypes, fallback: Self.defaultSorter))
    }
    
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var hSizeClass
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var navigationAnimationNamespace
    private static var defaultSorter: SekaiSorter {
        let displayOrder = SekaiSorter.Keyword.displayOrder(in: .primaryLocale)
        if Element.applicableSortingTypes.contains(displayOrder) {
            return SekaiSorter(keyword: displayOrder, direction: .ascending)
        }
        return SekaiSorter(keyword: Element.applicableSortingTypes.contains(.releaseDate(in: .jp)) ? .releaseDate(in: .jp) : .id, direction: .descending)
    }

    private let preferences: ListPreferences
    @State private var filter: SekaiFilter
    @State private var sorter: SekaiSorter
    @State private var elements: [Element]?
    @State private var searchedElements: [Element]?
    @State private var infoIsAvailable = true
    @State private var searchedText = ""
    @State private var showFilterSheet = false
    @State private var presentingElement: Element?
    @State private var elementIDMap: [Element.ID: Int64] = [:]
    @State private var isCustomGroupBoxActive = false
    @State private var searchTask: Task<Void, Never>?
    @State private var searchRevision = 0

    private var songLevels: [Song.Level] {
        let levels = (elements as? [Song] ?? []).flatMap { $0.difficultyLevel.values }
        var choices = Set(levels)
        // Keep a saved selection reachable when switching servers.
        if let id = filter[Song.levelFilterKey.id]?.first ?? nil, let selected = Song.Level(filterID: id) {
            choices.insert(selected)
        }
        return choices.sorted()
    }

    private struct RowIdentity: Hashable {
        let id: Element.ID
        let revision: Int64
    }
    
    var body: some View {
        VStack {
            if let resultElements = searchedElements ?? elements {
                Group {
                    if !resultElements.isEmpty {
                        ScrollView {
                            HStack {
                                Spacer(minLength: 0)
                                makeContainer(currentLayout, resultElements,
                                    AnyView(
                                        ForEach(resultElements) { element in
                                            Group {
                                                // macOS 26 workaround
                                                if #available(macOS 26.0, *) {
                                                    Button(action: {
                                                        showFilterSheet = false
                                                        presentingElement = element
                                                    }, label: {
                                                        makeElementLabel(for: element)
                                                    })
                                                } else {
                                                    NavigationLink {
                                                        makeDestination(element, elements ?? [])
                                                            .onAppear {
                                                                showFilterSheet = false
                                                            }
                                                    } label: {
                                                        makeElementLabel(for: element)
                                                    }
                                                }
                                            }
                                            .buttonStyle(.plain)
                                            .buttonBorderShape(.roundedRectangle(radius: 20))
                                        }
                                    )
                                ) { element in
                                    AnyView(
                                        Group {
                                            // There's a problem that only presents
                                            // on macOS 26.0 below, we use a fallback
                                            // as workaround.
                                            if #available(macOS 26.0, *) {
                                                Button(action: {
                                                    showFilterSheet = false
                                                    presentingElement = element
                                                }, label: {
                                                    makeElementLabel(for: element)
                                                })
                                            } else {
                                                NavigationLink {
                                                    makeDestination(element, elements ?? [])
                                                        .onAppear {
                                                            showFilterSheet = false
                                                        }
                                                } label: {
                                                    makeElementLabel(for: element)
                                                }
                                            }
                                        }
                                        .buttonStyle(.plain)
                                        .buttonBorderShape(.roundedRectangle(radius: 20))
                                    )
                                }
                                .padding()
                                Spacer(minLength: 0)
                            }
                        }
                        .environment(\.highlightedSongLevel, filter[Song.levelFilterKey.id]?.first ?? nil)
                    } else {
                        ContentUnavailableView("Search.no-results", systemImage: "magnifyingglass", description: Text("Search.no-results.description"))
                    }
                }
            } else {
                if infoIsAvailable {
                    ExtendedConstraints {
                        ProgressView()
                            .controlSize(.large)
                    }
                } else {
                    ExtendedConstraints {
                        ContentUnavailableView(label: {
                            Label(title: {
                                Text(unavailablePrompt)
                            }, icon: {
                                Image(_internalSystemName: Element.symbol)
                            })
                        }, description: {
                            Text("Search.unavailable.description")
                                .onTapGesture {
                                    Task {
                                        await getList()
                                    }
                                }
                        })
//                        ContentUnavailableView(unavailablePrompt, systemImage: Element.symbol, description:
                    }
                }
            }
        }
        .navigationTitle(Element.pluralName)
        .navigationDestination(item: $presentingElement) { element in
            makeDestination(element, elements ?? [])
            #if !os(macOS)
                .wrapIf(true) { content in
                    if #available(iOS 18.0, *) {
                        content
                            .navigationTransition(.zoom(sourceID: element.id, in: navigationAnimationNamespace))
                            .onDisappear {
                                elementIDMap.updateValue(
                                    Int64(CFAbsoluteTimeGetCurrent() * 1000),
                                    forKey: element.id
                                )
                            }
                    } else {
                        content
                    }
                }
            #endif
        }
        #if !os(visionOS)
        .wrapIf(true) { content in
            if #available(iOS 26.0, *) {
                content.navigationSubtitle(
                    {
                        if !(searchedElements?.isEmpty ?? true) {
                            if searchedText.isEmpty && !filter.isFiltering(referencing: Element.filterKeys) {
                                return (getResultCountDescription?(searchedElements!.count) ?? "Search.item.\(searchedElements!.count)")
                            } else {
                                return "Search.result.\(searchedElements!.count)"
                            }
                        } else if infoIsAvailable {
                            if searchedText.isEmpty && !filter.isFiltering(referencing: Element.filterKeys) {
                                return "Search.loading"
                            } else {
                                return "Search.result.\(0)"
                            }
                        }
                        return ""
                    }()
                )
            } else {
                content
            }
        }
        #endif
        .toolbar {
            ToolbarItem {
                makeLayoutPicker($currentLayout)
            }
            if #available(iOS 26.0, macOS 26.0, *) {
                ToolbarSpacer()
            }
            ToolbarItemGroup {
                FilterAndSorterPicker(showFilterSheet: $showFilterSheet, sorter: $sorter, isFiltering: filter.isFiltering(referencing: Element.filterKeys), sorterKeywords: Element.applicableSortingTypes, hasEndingDate: Element.hasEndingDate)
            }
        }
        .onDisappear {
            showFilterSheet = false
        }
        .withSystemBackground()
        #if !os(visionOS)
        .wrapIf(hSizeClass == .regular) { content in
            content
                .inspector(isPresented: $showFilterSheet) {
                    FilterView(filter: $filter, keys: Element.filterKeys, songLevels: songLevels)
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                        .presentationBackgroundInteraction(.enabled)
                }
        } else: { content in
            content
                .sheet(isPresented: $showFilterSheet) {
                    FilterView(filter: $filter, keys: Element.filterKeys, songLevels: songLevels)
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                        .presentationBackgroundInteraction(.enabled)
                }
        }
        #else
        .ornament(visibility: showFilterSheet ? .visible : .hidden, attachmentAnchor: .scene(.trailing)) {
            HStack {
                Spacer(minLength: 300)
                FilterView(filter: $filter, includingKeys: Set(Element.applicableFilteringKeys))
                    .padding(.top)
                    .glassBackgroundEffect()
                    .frame(width: 300, height: 600)
            }
            .rotation3DEffect(.degrees(-30), axis: .y)
        }
        #endif
        .searchable(text: $searchedText, placement: .toolbar, prompt: searchPlaceholder)
        .scrollDismissesKeyboard(.interactively)
        .onSubmit {
            updateSearchResults()
        }
        .withSystemBackground() // This modifier MUST be placed BOTH before
                                // and after `inspector` to make it work as expected
        .task {
            await getList()
        }
        .onChange(of: filter) {
            preferences.save(filter)
            updateSearchResults()
        }
        .onChange(of: sorter) {
            preferences.save(sorter)
            updateSearchResults()
        }
        .onChange(of: searchedText, {
            updateSearchResults(debounce: true)
        })
        .onDisappear {
            searchTask?.cancel()
        }
    }
    
    @ViewBuilder
    private func makeElementLabel(for element: Element) -> some View {
        // # Why?
        // After updating CustomGroupBox to 2, some issue occured here.
        //
        // # What happened?
        // the `matchedTransitionSource(id:in:)` constraints a view's
        // viewport to its own frame, that is, our shadows are clipped
        // into the frame of the box itself.
        //
        // # How do we solve it?
        // First we add a preference key for custom group boxes,
        // if there's any active `CustomGroupBox` in the view
        // from `makeSomeContent(_:_:)`, we can receive the info
        // by the `onPreferenceChange` call below.
        // We suppress the group box in content by setting
        // the env value `_suppressCustomGroupBox` to `true`,
        // then add a custom group box
        // after the `matchedTransitionSource(id:in:)` call
        // if needed to solve this problem.
        // That's why codes here seem weird.
        CustomGroupBox(showGroupBox: isCustomGroupBoxActive) {
            makeSomeContent(currentLayout, element)
                .highlightKeyword($searchedText)
                .environment(\._suppressCustomGroupBox, true)
                .onPreferenceChange(CustomGroupBoxActivePreference.self) { isActive in
                    isCustomGroupBoxActive = isActive
                }
                .wrapIf(true) { content in
                    if #available(iOS 18.0, macOS 15.0, *) {
                        content
                            .matchedTransitionSource(id: element.id, in: navigationAnimationNamespace)
                    } else {
                        content
                    }
                }
        }
        .id(RowIdentity(id: element.id, revision: elementIDMap[element.id] ?? 0))
    }
    
    private func updateSearchResults(debounce: Bool = false) {
        searchTask?.cancel()
        searchRevision += 1
        guard let elements else { return }
        let revision = searchRevision
        let filter = filter
        let sorter = sorter
        let text = searchedText
        searchTask = Task {
            if debounce {
                do { try await Task.sleep(for: .milliseconds(150)) }
                catch { return }
            }
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .userInitiated) {
                let filtered = elements.filter(withSekaiFilter: filter)
                guard !Task.isCancelled else { return [Element]() }
                let searched = filtered.search(for: text)
                guard !Task.isCancelled else { return [Element]() }
                return searched.sorted(withSekaiSorter: sorter)
            }
            let result = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, revision == searchRevision else { return }
            searchedElements = result
        }
    }

    private func getList() async {
        infoIsAvailable = true
        
        let cachedList: SekaiCache.Promise<[Element]?> = withSekaiCache(id: "All\(String(describing: Self.Type.self))", trait: .realTime) {
            await updateList()
        }
        cachedList.onUpdate { result, _ in
            if let items = result {
                self.elements = items.sorted(withSekaiSorter: SekaiSorter(keyword: .id, direction: .ascending))
                updateSearchResults()
            } else {
                infoIsAvailable = false
            }
        }
    }
}

extension SearchViewBase {
    func resultCountDescription(content: ((Int) -> LocalizedStringResource)?) -> Self {
        var mutable = self
        mutable.getResultCountDescription = content
        return mutable
    }
}

struct DetailSectionBase<Element: Hashable & SekaiTypeDescribable, Content: View, HeaderAccessory: View>: View {
    var localizedElements: LocalizedData<[Element]>
    var isLoading: Bool
    var showLocalePicker: Bool
    var makeEachContent: (Element) -> Content
    var makeHeaderAccessory: () -> HeaderAccessory
    
    init(
        elements: [Element]?,
        showLocalePicker: Bool = false,
        @ViewBuilder headerAccessory: @escaping () -> HeaderAccessory = { EmptyView() },
        @ViewBuilder eachContent: @escaping (Element) -> Content
    ) {
        if let elements {
            self.localizedElements = .init(repeating: elements)
            self.isLoading = false
        } else {
            self.localizedElements = .init(repeating: [])
            self.isLoading = true
        }
        self.showLocalePicker = showLocalePicker
        self.makeEachContent = eachContent
        self.makeHeaderAccessory = headerAccessory
    }
    init(
        elements: LocalizedData<[Element]>?,
        isLoading: Bool = false,
        showLocalePicker: Bool = true,
        @ViewBuilder headerAccessory: @escaping () -> HeaderAccessory = { EmptyView() },
        @ViewBuilder eachContent: @escaping (Element) -> Content
    ) {
        if let elements {
            self.localizedElements = elements
            self.isLoading = false
        } else {
            self.localizedElements = .init(repeating: [])
            self.isLoading = true
        }
        self.showLocalePicker = showLocalePicker
        self.makeEachContent = eachContent
        self.makeHeaderAccessory = headerAccessory
    }
    
    @State private var locale = SekaiLocale.primaryLocale
    @State private var showAll = false
    
    @Environment(\.appendingView) private var appendingView
    
    var body: some View {
        Section {
            VStack {
                if !isLoading {
                    if !(localizedElements.forLocale(locale)?.isEmpty ?? true) || appendingView != nil {
                        if let elements = localizedElements.forLocale(locale) {
                            ForEach((showAll ? elements : Array(elements.prefix(3))), id: \.self) { item in
                                makeEachContent(item)
                                    .buttonStyle(.plain)
                            }
                        }
                        if let appendingView {
                            appendingView()
                        }
                    } else {
                        DetailUnavailableView(title: "Details.unavailable.\(Element.singularName)", symbol: Element.symbol)
                    }
                } else {
                    CustomGroupBox {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    }
                }
            }
            .frame(maxWidth: infoContentMaxWidth)
        } header: {
            HStack {
                Text(Element.pluralName)
                    .font(.title2)
                    .bold()
                makeHeaderAccessory()
                if showLocalePicker {
                    DetailSectionOptionPicker(selection: $locale, options: SekaiLocale.allCases)
                }
                Spacer()
                if (localizedElements.forLocale(locale)?.count ?? 0) > 3 {
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showAll.toggle()
                        }
                    }, label: {
                        Text(showAll ? "Details.show-less" : "Details.show-all.\(localizedElements.forLocale(locale)?.count ?? 0)")
                            .foregroundStyle(.secondary)
                    })
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: 615)
            .detailSectionHeader()
        }
    }
}

struct DetailSectionSpacer: View {
    var height: CGFloat = 35
    var body: some View {
        Rectangle()
            .opacity(0)
            .frame(width: 0, height: height)
    }
}

struct DetailInfoBase<Head: View>: View {
    var detailInfo: [DetailInfoItem]
    var makeHead: () -> Head
    
    init(
        @DetailInfoBuilder content: () -> [DetailInfoItem],
        @ViewBuilder head: @escaping () -> Head = { EmptyView() }
    ) {
        self.detailInfo = content()
        self.makeHead = head
    }
    
    var body: some View {
        VStack {
            makeHead()
                .padding(.vertical, 2)
            CustomGroupBox(cornerRadius: 20) {
                VStack {
                    ForEach(Array(detailInfo.enumerated()), id: \.element.id) { index, info in
                        info._makeView()
                            .buttonStyle(.plain)
                        if index != detailInfo.count - 1 {
                            Divider()
                        }
                    }
                }
            }
        }
        .frame(maxWidth: infoContentMaxWidth)
    }
}

@MainActor
struct DetailInfoItem: Identifiable {
    var id: UUID = .init()
    var titleKey: LocalizedStringResource
    var makeContent: () -> AnyView
    var showLocaleKey: Bool = false
    
    init<Content: View>(
        _ titleKey: LocalizedStringResource,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.titleKey = titleKey
        self.makeContent = {
            AnyView(content())
        }
    }
    
    init<Content: View>(
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.titleKey = ""
        self.makeContent = {
            AnyView(content())
        }
    }
}

extension DetailInfoItem {
    init<S: StringProtocol>(_ titleKey: LocalizedStringResource, text: S) {
        self.init(titleKey) {
            Text(text)
                .textSelection(.enabled)
        }
    }
    
    init(_ titleKey: LocalizedStringResource, localizableText: LocalizableData<String>, showLocaleKey: Bool = false) {
        self.init(titleKey) {
            LocalizableText(localizableText, showLocaleKey: showLocaleKey)
        }
    }
    
    init(_ titleKey: LocalizedStringResource, date: Date) {
        let df = DateFormatter()
        df.dateStyle = .long
        df.timeStyle = .short
        self.init(titleKey, text: df.string(from: date))
    }
    
    init(_ titleKey: LocalizedStringResource, date: LocalizableData<Date>, showLocaleKey: Bool = true) {
        let df = DateFormatter()
        df.dateStyle = .long
        df.timeStyle = .short
        self.init(titleKey, localizableText: date.map { $0 != nil ? df.string(from: $0!) : nil }, showLocaleKey: showLocaleKey)
    }
    
    init(_ titleKey: LocalizedStringResource = "Release-condition", releaseConditionID: Int) {
        var sentence: LocalizableData<String>? = nil
        self.init(titleKey) {
            Group {
                if let sentence {
                    LocalizableText(sentence)
                } else {
                    Text(verbatim: "Lorem Ipsum")
                        .redacted(reason: .placeholder)
                }
            }
            .onAppear {
                Task {
                    sentence = await ReleaseCondition(id: releaseConditionID)?.title
                }
            }
        }
    }
}

extension DetailInfoItem {
    @ViewBuilder
    func _makeView() -> some View {
        if !titleKey.key.isEmpty {
            ListItem {
                Text(titleKey)
                    .bold()
            } value: {
                makeContent()
            }
        } else {
            makeContent()
        }
    }
}

extension DetailInfoItem {
    func showsLocaleKey(_ showing: Bool = true) -> Self {
        var mutating = self
        mutating.showLocaleKey = showing
        return mutating
    }
}

@resultBuilder
struct DetailInfoBuilder {
    static func buildExpression(_ expression: DetailInfoItem) -> [DetailInfoItem] {
        [expression]
    }
    
    static func buildBlock(_ components: [DetailInfoItem]...) -> [DetailInfoItem] {
        components.flatMap { $0 }
    }
    
    static func buildOptional(_ component: [DetailInfoItem]?) -> [DetailInfoItem] {
        component ?? []
    }
    static func buildEither(first component: [DetailInfoItem]) -> [DetailInfoItem] {
        component
    }
    static func buildEither(second component: [DetailInfoItem]) -> [DetailInfoItem] {
        component
    }
    
    static func buildArray(_ components: [[DetailInfoItem]]) -> [DetailInfoItem] {
        components.flatMap { $0 }
    }
}

extension EnvironmentValues {
    @Entry var appendingView: (() -> AnyView)? = nil
}

struct AppendingViewModifier<Content: View>: ViewModifier {
    let builder: () -> Content

    func body(content: Self.Content) -> some View {
        content.environment(\.appendingView) {
            AnyView(builder())
        }
    }
}

extension View {
    func appendingView<Content: View>(
        @ViewBuilder _ builder: @escaping () -> Content
    ) -> some View {
        modifier(AppendingViewModifier(builder: builder))
    }
}
