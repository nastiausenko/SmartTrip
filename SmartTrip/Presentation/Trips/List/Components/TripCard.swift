import SwiftUI
import UIKit

struct TripCard: View {
    let trip: TripPlan

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            coverImage
                .resizable()
                .scaledToFill()
                .frame(width: 82, height: 82)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .tripShadow()

            VStack(alignment: .leading, spacing: 6) {
                Text(trip.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(TripStyle.ink)
                    .lineLimit(1)

                if let description = trip.tripDescription,
                   !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(description).font(.system(size: 13)).lineLimit(2)
                }

                if TripSchedule().availableRange(for: trip).start != nil || TripSchedule().availableRange(for: trip)
                    .end != nil
                {
                    Text(TripDateFormatting.range(
                        start: TripSchedule().availableRange(for: trip).start,
                        end: TripSchedule().availableRange(for: trip).end,
                    ))
                    .font(.system(size: 12))
                }
            }
            .foregroundStyle(TripStyle.secondary)

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(TripStyle.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var coverImage: Image {
        if let data = trip.coverPhotoData, let image = UIImage(data: data) {
            return Image(uiImage: image)
        }

        return Image(trip.coverAssetName ?? "Image")
    }
}
