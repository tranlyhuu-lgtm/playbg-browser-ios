import SwiftUI

struct TabSwitcherSheetView: View {
    @ObservedObject var tabManager: BrowserTabManager
    @ObservedObject var coordinator: PlaybackCoordinator
    let onOpenHistory: () -> Void
    @Environment(\.dismiss) private var dismiss

    private let brandGradient = LinearGradient(
        colors: [Color(red: 0.95, green: 0.25, blue: 0.42), Color(red: 0.49, green: 0.23, blue: 0.93)],
        startPoint: .leading,
        endPoint: .trailing
    )

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    Button {
                        tabManager.openNewTab(urlString: "https://www.google.com", isIncognito: false)
                        dismiss()
                    } label: {
                        Label("Tab mới", systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(brandGradient)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }

                    Button {
                        tabManager.openNewTab(urlString: "https://www.google.com", isIncognito: true)
                        dismiss()
                    } label: {
                        Label("Tab ẩn danh", systemImage: "eye.slash.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(Color.purple.opacity(0.45))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .stroke(Color.purple.opacity(0.65), lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
                .padding(.horizontal, 14)

                if !coordinator.bookmarks.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(coordinator.bookmarks.prefix(6)) { bm in
                                Button {
                                    tabManager.openNewTab(urlString: bm.url, title: bm.title, isIncognito: false)
                                    dismiss()
                                } label: {
                                    Text("+ \(bm.title)")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Color.white.opacity(0.10))
                                        .clipShape(Capsule())
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                    }
                }

                ScrollView {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(tabManager.tabs) { tab in
                            let isActive = tab.id == tabManager.activeTabID
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 6) {
                                    Image(systemName: tab.isIncognito ? "eye.slash.fill" : "globe")
                                        .font(.caption)
                                        .foregroundStyle(
                                            tab.isIncognito
                                                ? Color.purple
                                                : (isActive ? Color(red: 0.96, green: 0.26, blue: 0.44) : .secondary)
                                        )
                                    Text(tab.isIncognito ? "Ẩn danh" : (isActive ? "Đang xem" : BrowserTabItem.hostLabel(for: tab.urlString)))
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(tab.isIncognito ? Color.purple : (isActive ? Color(red: 0.96, green: 0.26, blue: 0.44) : .secondary))
                                        .lineLimit(1)
                                    Spacer()
                                    Button {
                                        tabManager.closeTab(tab.id)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white.opacity(0.8))
                                            .frame(width: 22, height: 22)
                                            .background(Color.white.opacity(0.12))
                                            .clipShape(Circle())
                                    }
                                }

                                Text(tab.title.isEmpty ? BrowserTabItem.hostLabel(for: tab.urlString) : tab.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                    .frame(minHeight: 36, alignment: .topLeading)

                                Text(BrowserTabItem.hostLabel(for: tab.urlString))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .padding(12)
                            .background(tab.isIncognito ? Color(red: 0.14, green: 0.09, blue: 0.24) : Color(red: 0.10, green: 0.12, blue: 0.18))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16)
                                    .stroke(
                                        isActive
                                            ? AnyShapeStyle(brandGradient)
                                            : AnyShapeStyle(Color.white.opacity(0.10)),
                                        lineWidth: isActive ? 1.8 : 1
                                    )
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .onTapGesture {
                                tabManager.switchTab(to: tab.id)
                                dismiss()
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 20)
                }
            }
            .padding(.top, 8)
            .background(Color(red: 0.05, green: 0.06, blue: 0.09).ignoresSafeArea())
            .navigationTitle("Các Tab đang mở (\(tabManager.tabs.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                        onOpenHistory()
                    } label: {
                        Label("Lịch sử", systemImage: "clock.arrow.circlepath")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if tabManager.tabs.count > 1 {
                        Button("Đóng tất cả", role: .destructive) {
                            tabManager.closeAllTabs()
                        }
                        .foregroundStyle(.red)
                    } else {
                        Button("Đóng") { dismiss() }
                    }
                }
            }
        }
    }
}
