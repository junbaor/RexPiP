/**
 * [INPUT]: depends on SwiftUI, UIKit haptics, and RexCanvasTheme from RexAPIClient.swift
 * [OUTPUT]: exports ThemeSwatchStrip — horizontal Apple Books-style visual theme selector
 * [POS]: Reusable appearance picker component in ios/Sources/ used by ContentView
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */

import SwiftUI
import UIKit

struct ThemeSwatchStrip: View {
    @Binding var selectedTheme: RexCanvasTheme
    let onSelect: (RexCanvasTheme) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(RexCanvasTheme.allCases) { item in
                    let selected = selectedTheme == item
                    Button {
                        guard selectedTheme != item else { return }
                        UISelectionFeedbackGenerator().selectionChanged()
                        selectedTheme = item
                        onSelect(item)
                    } label: {
                        VStack(spacing: 7) {
                            miniTerminalCard(for: item, selected: selected)
                            Text(item.title)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? Color.accentColor : .secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
        }
    }

    private func miniTerminalCard(for item: RexCanvasTheme, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 3) {
                Circle()
                    .fill(item.swatchAccent)
                    .frame(width: 5, height: 5)
                Capsule()
                    .fill(item.swatchLineSecondary)
                    .frame(width: 24, height: 3)
                Spacer()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(item.swatchHeader)

            VStack(alignment: .leading, spacing: 3.5) {
                Capsule()
                    .fill(item.swatchAccent)
                    .frame(width: 30, height: 3)
                Capsule()
                    .fill(item.swatchLinePrimary)
                    .frame(width: 48, height: 3)
                Capsule()
                    .fill(item.swatchLineSecondary)
                    .frame(width: 38, height: 3)
            }
            .padding(.horizontal, 7)
            .padding(.top, 2)
            Spacer(minLength: 4)
        }
        .frame(width: 72, height: 50)
        .background(item.swatchBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    selected ? Color.accentColor : Color.primary.opacity(0.14),
                    lineWidth: selected ? 2.5 : 0.8
                )
        )
    }
}
