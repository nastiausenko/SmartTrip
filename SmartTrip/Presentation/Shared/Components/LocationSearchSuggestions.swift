import SwiftUI

struct LocationSearchSuggestions: View {
    let results: [LocationCandidate]
    let error: String?
    let emptyMessage: String
    let retry: () -> Void
    let select: (LocationCandidate) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let error {
                HStack(alignment: .top, spacing: 12) {
                    Text(error).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button(L10n.text("Retry"), action: retry)
                }
                .font(.system(size: 14))
                .padding(14)
            } else if results.isEmpty {
                Text(emptyMessage)
                    .font(.system(size: 14))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(results) { item in
                            Button { select(item) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.name)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(TripStyle.ink)
                                        .lineLimit(1)
                                    if let address = item.address ?? item.country.map({ L10n.countryName($0) }) {
                                        Text(address)
                                            .font(.system(size: 13))
                                            .foregroundStyle(TripStyle.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .frame(minHeight: 64)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
                .frame(height: min(CGFloat(results.count) * 76, 240))
                .scrollDismissesKeyboard(.never)
            }
        }
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(TripStyle.secondary.opacity(0.2), lineWidth: 1)
        }
        .tripShadow()
    }
}
