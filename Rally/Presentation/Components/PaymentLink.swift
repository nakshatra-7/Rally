import SwiftUI
import SwiftData

struct PaymentLink: View {
    @Bindable var item: Payment
    @Environment(\.categoryCatalog) private var catalog
    @Environment(\.returnBook) private var returns

    var body: some View {
        NavigationLink {
            PaymentDetail(item: item)
        } label: {
            HStack(spacing: 11) {
                Image(systemName: symbol)
                    .frame(width: 36, height: 36).background(tint.opacity(0.11), in: Circle())
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name).font(.body.weight(.medium)).lineLimit(1)
                    Text([catalog.title(item.label), item.method, item.account?.name ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 2)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(item.amount.money).font(.callout.weight(.semibold)).monospacedDigit()
                    if item.kind == .purchase && (item.groupID != nil || returns.returned(item) > 0) {
                        Text("Mine \(returns.cost(item).money)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.padding(.vertical, 4)
        }
    }

    private var tint: Color {
        item.kind == .purchase && !returns.needsReview(item) ? catalog[item.category]?.tint ?? .jade : .jade
    }

    private var symbol: String {
        if returns.needsReview(item) { return "questionmark" }
        if item.kind != .purchase { return "arrow.left.arrow.right" }
        return catalog[item.category]?.icon ?? "tag"
    }
}
