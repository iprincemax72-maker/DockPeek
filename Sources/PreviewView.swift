import SwiftUI

// MARK: - Observable state

class PreviewState: ObservableObject {
    @Published var appName: String = ""
    @Published var windows: [WindowInfo] = []
    var onClose: ((WindowInfo) -> Void)?
    var onRaise: ((WindowInfo) -> Void)?
}

// MARK: - Main preview view

struct PreviewView: View {
    @ObservedObject var state: PreviewState

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text(state.appName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("\(state.windows.count) window\(state.windows.count == 1 ? "" : "s")")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .layoutPriority(1)
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)

            HStack(spacing: 10) {
                ForEach(state.windows) { window in
                    WindowCard(window: window)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
    }
}

// MARK: - Close button (turns red on hover)

struct CloseButton: View {
    @State private var hovering = false

    var body: some View {
        Image(systemName: "xmark.circle.fill")
            .font(.system(size: 18))
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, hovering ? Color.red : Color.gray.opacity(0.7))
            .shadow(color: .black.opacity(0.4), radius: 2)
            .onHover { h in hovering = h }
    }
}

// MARK: - Window card (display only — clicks handled at AppKit level)

struct WindowCard: View {
    let window: WindowInfo
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let thumb = window.thumbnail {
                        Image(nsImage: thumb)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 240)
                    } else {
                        Rectangle()
                            .fill(Color.secondary.opacity(0.15))
                            .frame(width: 240, height: 140)
                            .overlay(
                                Text("No Preview")
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                            )
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(
                            hovering ? Color.accentColor : Color.white.opacity(0.1),
                            lineWidth: hovering ? 2 : 1
                        )
                )

                if hovering {
                    CloseButton()
                        .padding(4)
                }
            }

            Text(window.title.isEmpty ? "Untitled" : window.title)
                .font(.system(size: 11))
                .foregroundColor(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 240)
        }
        .onHover { h in hovering = h }
    }
}
