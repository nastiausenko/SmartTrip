import SwiftUI

struct DestinationCard: View {
    let destination: DestinationPlan
    let number: Int

    var body: some View {
        HStack(spacing: 12) {
            Text(number.formatted())
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(TripStyle.blue, in: Circle())

            coverPhoto
                .frame(width: 68, height: 68)
                .clipShape(RoundedRectangle(cornerRadius: 13))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                Text(destination.name)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(TripStyle.ink)
                    .lineLimit(1)

                if let country = destination.country, !country.isEmpty {
                    Text(country)
                        .font(.system(size: 14))
                        .lineLimit(1)
                }

                Label(dateText, systemImage: "calendar")
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(TripStyle.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "line.3.horizontal")
                .font(.system(size: 19))
                .foregroundStyle(TripStyle.secondary)
                .accessibilityHidden(true)
        }
        .padding(12)
        .background(.white.opacity(0.95), in: RoundedRectangle(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }

    private var coverPhoto: some View {
        Group {
            if let name = destination.coverAssetName {
                Image(name)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    TripStyle.panel
                    Image(systemName: "mappin.and.ellipse")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(TripStyle.blue)
                }
            }
        }
    }

    private var dateText: String {
        if let arrival = destination.arrivalDate, let departure = destination.departureDate {
            return "\(arrival.formatted(.dateTime.day().month(.abbreviated))) – \(departure.formatted(.dateTime.day().month(.abbreviated)))"
        } else if let arrival = destination.arrivalDate {
            return arrival.formatted(.dateTime.day().month(.abbreviated))
        } else if let departure = destination.departureDate {
            return departure.formatted(.dateTime.day().month(.abbreviated))
        } else {
            return "Dates not set"
        }
    }
}
