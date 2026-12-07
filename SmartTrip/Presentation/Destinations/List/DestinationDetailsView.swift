import SwiftUI

struct DestinationDetailsView: View {
    @Environment(\.dismiss) private var dismiss
    let tripID: UUID
    let destination: DestinationPlan
    let repository: any TripRepository
    let onChange: () -> Void
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    if let country = destination.country { Text(country).font(.system(size: 18, weight: .semibold)) }
                    Label(TripDateFormatting.range(start: destination.arrivalDate, end: destination.departureDate), systemImage: "calendar")
                        .font(.system(size: 15)).foregroundStyle(TripStyle.secondary)
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
                NavigationLink {
                    ChecklistsView(tripID: tripID, repository: repository, initialDestinationID: destination.id, onChange: onChange)
                } label: {
                    HStack {
                        Label("Checklists", systemImage: "checklist")
                        Spacer()
                        Image(systemName: "chevron.right")
                    }.font(.system(size: 17, weight: .semibold)).padding(18)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
                }.buttonStyle(.plain)
            }.padding(20)
        }
        .background(TripStyle.background.ignoresSafeArea()).tint(TripStyle.blue)
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top, spacing: 0) {
            ChecklistHeader(title: destination.name, onBack: { dismiss() }) { EmptyView() }
        }
        .preference(key: TripTabBarHiddenKey.self, value: true)
    }
}
