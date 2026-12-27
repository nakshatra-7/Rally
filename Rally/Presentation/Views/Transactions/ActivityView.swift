import SwiftUI
import SwiftData

struct ActivityView: View {
    @Environment(\.categoryCatalog) private var catalog
    @Environment(\.returnBook) private var returns
    let payments: [Payment]
    @Binding var review: Bool
    @State private var search = ""
    @State private var filters = ActivityFilters()
    @State private var filtering = false
    @State private var batch = false

    var body: some View {
        let model = ActivityViewModel(payments: payments, catalog: catalog, returns: returns,
                                      review: review, search: search, filters: filters)
        let matches = model.matches
        let days = model.days
        List {
            HStack {
                Button(filters.active ? "Filters on" : "Filters", systemImage: "line.3.horizontal.decrease.circle") { filtering = true }
                Spacer()
                Button("Batch edit") { batch = true }.disabled(matches.isEmpty)
            }.buttonStyle(.borderless)
            Toggle("Needs review only", isOn: $review)
            if days.isEmpty { Text(review ? "Nothing to review" : "No matching payments").foregroundStyle(.secondary) }
            ForEach(days.keys.sorted(by: >), id: \.self) { day in
                Section(day.formatted(date: .abbreviated, time: .omitted)) {
                    ForEach(days[day] ?? []) { PaymentLink(item: $0) }
                }
            }
        }.searchable(text: $search, prompt: "Payee, category, wallet or reference")
            .navigationTitle("Activity")
            .sheet(isPresented: $filtering) { FilterForm(filters: $filters) }
            .sheet(isPresented: $batch) { BatchReview(items: matches) }
    }
}
