import SwiftUI
import SwiftData

struct MonthNavigation: View {
    @Binding var date: Date
    let payments: [Payment]

    var body: some View {
        let start = SpendingReport.start(of: date)
        let now = SpendingReport.start(of: .now)
        HStack {
            Button { date = SpendingReport.offset(start, by: -1) } label: {
                Image(systemName: "chevron.left").frame(width: 38, height: 40)
            }.accessibilityLabel("Previous month")
            Spacer()
            Menu {
                Button("This month") { date = now }
                let dates = Set(payments.map { SpendingReport.start(of: $0.date) })
                ForEach(dates.filter { $0 < now }.sorted(by: >), id: \.self) { month in
                    Button(SpendingReport.label(month)) { date = month }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(SpendingReport.label(start)).font(.headline).foregroundStyle(.primary)
                    Image(systemName: "chevron.down").font(.caption)
                }
            }
            Spacer()
            Button { date = SpendingReport.offset(start, by: 1) } label: {
                Image(systemName: "chevron.right").frame(width: 38, height: 40)
            }.disabled(start >= now).accessibilityLabel("Next month")
        }
        .buttonStyle(.borderless).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
    }
}
