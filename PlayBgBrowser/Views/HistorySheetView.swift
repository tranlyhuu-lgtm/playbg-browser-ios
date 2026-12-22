import SwiftUI

struct HistorySheetView: View {
    @ObservedObject var tabManager: BrowserTabManager
    let onOpenInCurrentTab: (URL) -> Void
    let onOpenInNewTab: (URL, String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var searchQuery: String = ""
    @State private var confirmClear: Bool = false

    private let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    var body: some View {
        let grouped = tabManager.groupedHistory(query: searchQuery)

        NavigationStack {
            List {
                if grouped.isEmpty {
                    Text(searchQuery.isEmpty ? "Chưa có lịch sử duyệt web nào.\n(Tab ẩn danh không lưu lịch sử)" : "Không tìm thấy kết quả cho \"\(searchQuery)\"")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 32)
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(grouped, id: \.0) { section, items in
                        Section(section.rawValue) {
                            ForEach(items) { item in
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.title)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        HStack(spacing: 6) {
                                            Text(timeFormatter.string(from: item.visitedAt))
                                                .font(.caption2)
                                                .foregroundStyle(Color(red: 0.96, green: 0.26, blue: 0.44))
                                            Text(BrowserTabItem.hostLabel(for: item.url))
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if let url = URL(string: item.url) {
                                            onOpenInCurrentTab(url)
                                            dismiss()
                                        }
                                    }

                                    Spacer()

                                    Button {
                                        if let url = URL(string: item.url) {
                                            onOpenInNewTab(url, item.title)
                                            dismiss()
                                        }
                                    } label: {
                                        Image(systemName: "plus.square.on.square")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.borderless)
                                }
                                .swipeActions {
                                    Button(role: .destructive) {
                                        tabManager.removeHistoryItem(id: item.id)
                                    } label: {
                                        Label("Xóa", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(red: 0.05, green: 0.06, blue: 0.09))
            .searchable(text: $searchQuery, prompt: "Tìm theo tiêu đề hoặc tên miền...")
            .navigationTitle("Lịch sử (\(tabManager.history.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Đóng") { dismiss() }
                }
                if !tabManager.history.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Xóa tất cả", role: .destructive) {
                            confirmClear = true
                        }
                        .foregroundStyle(.red)
                    }
                }
            }
            .alert("Xóa toàn bộ lịch sử?", isPresented: $confirmClear) {
                Button("Xóa tất cả", role: .destructive) {
                    tabManager.clearHistory()
                }
                Button("Hủy", role: .cancel) {}
            } message: {
                Text("Thao tác này sẽ xóa toàn bộ \(tabManager.history.count) trang đã lưu.")
            }
        }
    }
}
