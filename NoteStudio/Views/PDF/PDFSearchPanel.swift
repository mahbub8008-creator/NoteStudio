import Foundation
import PDFKit
import SwiftUI
import UIKit

struct PDFSearchMatch: Identifiable, Equatable, Sendable {
    let id: Int
    let pageIndex: Int
    let pageLabel: String
    let snippet: String
}

enum PDFSearchEngine {
    // ponytail: capped at 500 matches to prevent memory/UI lag on 1-char queries in huge PDFs; paginate if unbounded counts are ever needed.
    static let maxMatches = 500

    static let passiveHighlightColor = UIColor.systemYellow.withAlphaComponent(0.42)
    static let activeHighlightColor = UIColor.systemOrange.withAlphaComponent(0.58)

    static func normalizedSnippet(from raw: String, maxLength: Int = 140) -> String {
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard collapsed.count > maxLength, maxLength > 1 else {
            return collapsed
        }
        return String(collapsed.prefix(maxLength - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    static func snippet(for selection: PDFSelection) -> String {
        let fallback = selection.string ?? ""
        guard let extended = selection.copy() as? PDFSelection else {
            return normalizedSnippet(from: fallback)
        }
        extended.extend(atStart: 28)
        extended.extend(atEnd: 44)
        let text = extended.string ?? fallback
        return normalizedSnippet(from: text.isEmpty ? fallback : text)
    }

    static func initialMatchIndex(pageIndices: [Int], currentPageIndex: Int) -> Int? {
        guard !pageIndices.isEmpty else { return nil }
        return pageIndices.firstIndex { $0 >= currentPageIndex } ?? 0
    }

    static func steppedMatchIndex(current: Int?, delta: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let current else {
            return delta >= 0 ? 0 : count - 1
        }
        return ((current + delta) % count + count) % count
    }

    static func highlightedSnippet(_ snippet: String, query: String) -> AttributedString {
        var attr = AttributedString(snippet)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return attr }

        var searchStart = attr.startIndex
        while searchStart < attr.endIndex,
              let range = attr[searchStart..<attr.endIndex].range(
                  of: trimmed,
                  options: [.caseInsensitive, .diacriticInsensitive]
              ) {
            guard range.lowerBound < range.upperBound else { break }
            attr[range].foregroundColor = StudioTheme.accent
            attr[range].font = Font.caption.weight(.bold)
            searchStart = range.upperBound
        }
        return attr
    }
}

struct PDFSearchPanel: View {
    let bridge: PaneBridge
    let onClose: () -> Void

    @FocusState private var isFieldFocused: Bool
    @State private var showResultsList: Bool = true

    private var trimmedQuery: String {
        bridge.pdfSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var matchCounterText: String? {
        guard !trimmedQuery.isEmpty else { return nil }
        if !bridge.pdfSearchMatches.isEmpty {
            let current = (bridge.activePDFSearchIndex ?? 0) + 1
            let suffix = bridge.pdfSearchResultCapped ? "+" : ""
            return "\(current)/\(bridge.pdfSearchMatches.count)\(suffix)"
        }
        return bridge.isSearchingPDF ? nil : "0/0"
    }

    var body: some View {
        @Bindable var bindableBridge = bridge

        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Group {
                    if bridge.isSearchingPDF {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(StudioTheme.textSecondary)
                    }
                }
                .frame(width: 16, height: 16)

                TextField("Search in PDF...", text: $bindableBridge.pdfSearchQuery)
                    .font(.subheadline)
                    .foregroundStyle(StudioTheme.textPrimary)
                    .textFieldStyle(.plain)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($isFieldFocused)
                    .onSubmit {
                        if bridge.pdfSearchMatches.isEmpty {
                            bridge.runPDFSearchAction?(bridge.pdfSearchQuery)
                        } else {
                            bridge.stepPDFSearchAction?(1)
                        }
                    }

                if !bridge.pdfSearchQuery.isEmpty {
                    Button {
                        bridge.pdfSearchQuery = ""
                        bridge.clearPDFSearchAction?()
                        isFieldFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(StudioTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear Search")
                }

                if let counter = matchCounterText {
                    Text(counter)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(bridge.pdfSearchMatches.isEmpty ? StudioTheme.textSecondary : StudioTheme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            bridge.pdfSearchMatches.isEmpty ? StudioTheme.surfaceWell : StudioTheme.accentSoft,
                            in: Capsule()
                        )
                        .fixedSize()
                }

                Button {
                    bridge.stepPDFSearchAction?(-1)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(bridge.pdfSearchMatches.isEmpty ? StudioTheme.textSecondary.opacity(0.4) : StudioTheme.textPrimary)
                        .frame(width: 24, height: 24)
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .disabled(bridge.pdfSearchMatches.isEmpty)
                .accessibilityLabel("Previous Match")

                Button {
                    bridge.stepPDFSearchAction?(1)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(bridge.pdfSearchMatches.isEmpty ? StudioTheme.textSecondary.opacity(0.4) : StudioTheme.textPrimary)
                        .frame(width: 24, height: 24)
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .disabled(bridge.pdfSearchMatches.isEmpty)
                .accessibilityLabel("Next Match")

                if !bridge.pdfSearchMatches.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showResultsList.toggle()
                        }
                    } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(showResultsList ? StudioTheme.accent : StudioTheme.textSecondary)
                            .frame(width: 24, height: 24)
                            .background(showResultsList ? StudioTheme.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showResultsList ? "Hide Results List" : "Show Results List")
                }

                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(StudioTheme.textSecondary)
                        .frame(width: 24, height: 24)
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close Search")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            if !bridge.pdfSearchMatches.isEmpty && showResultsList {
                Rectangle()
                    .fill(StudioTheme.border)
                    .frame(height: 1)

                if bridge.pdfSearchMatches.count <= 5 {
                    VStack(spacing: 4) {
                        ForEach(bridge.pdfSearchMatches) { match in
                            matchRow(for: match)
                        }
                    }
                    .padding(6)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 4) {
                                ForEach(bridge.pdfSearchMatches) { match in
                                    matchRow(for: match)
                                }
                            }
                            .padding(6)
                        }
                        .frame(height: 250)
                        .onChange(of: bridge.activePDFSearchIndex) { _, activeIndex in
                            if let activeIndex {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    proxy.scrollTo(activeIndex, anchor: .center)
                                }
                            }
                        }
                    }
                }
            } else if !trimmedQuery.isEmpty && !bridge.isSearchingPDF && bridge.pdfSearchMatches.isEmpty {
                Rectangle()
                    .fill(StudioTheme.border)
                    .frame(height: 1)
                Text("No matches found")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
        }
        .studioFloatingSurface(cornerRadius: 16, shadowRadius: 10)
        .onAppear {
            isFieldFocused = true
        }
        .onChange(of: bridge.pdfSearchQuery) { _, newValue in
            bridge.runPDFSearchAction?(newValue)
        }
    }

    private func matchRow(for match: PDFSearchMatch) -> some View {
        let isActive = (bridge.activePDFSearchIndex == match.id)
        return Button {
            bridge.selectPDFSearchMatchAction?(match.id)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Text("p. \(match.pageIndex + 1)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(isActive ? StudioTheme.accentOn : StudioTheme.textSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(isActive ? StudioTheme.accent : StudioTheme.surfaceWell, in: Capsule())
                    .fixedSize()

                Text(PDFSearchEngine.highlightedSnippet(match.snippet, query: bridge.pdfSearchQuery))
                    .font(.caption)
                    .foregroundStyle(StudioTheme.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isActive ? StudioTheme.accentSoft : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(isActive ? StudioTheme.accentBorder : Color.clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .id(match.id)
    }
}
