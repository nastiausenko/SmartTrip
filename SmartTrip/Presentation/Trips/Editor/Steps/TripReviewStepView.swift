//
//  ResultView.swift
//  SmartTrip
//
//  Created by Анастасія on 24.10.2026.
//
import SwiftUI
import UIKit

struct TripReviewStepView: View {
    let trip: TripPlan

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L10n.text("Review your trip"))
                .font(.system(size: 20, weight: .bold))

            if let data = trip.coverPhotoData, let image = UIImage(data: data) {
                cover(Image(uiImage: image))
            } else if let asset = trip.coverAssetName {
                cover(Image(asset))
            }

            VStack(alignment: .leading, spacing: 12) {
                Text(trip.name.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.system(size: 22, weight: .bold))
                if let description = trip.tripDescription,
                   !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                {
                    Text(description)
                        .font(.system(size: 15))
                        .foregroundStyle(TripStyle.secondary)
                }
                Label(
                    TripDateFormatting
                        .range(
                            start: TripSchedule().availableRange(for: trip).start,
                            end: TripSchedule().availableRange(for: trip).end,
                        ),
                    systemImage: "calendar",
                )
                Label(L10n.count("%lld travelers", trip.travelersCount), systemImage: "person.2")
                if let days = TripSchedule().days(for: trip) {
                    Label(L10n.count("%lld days", days), systemImage: "clock")
                }
            }
            .font(.system(size: 15))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 20)).tripShadow()

            Text(L10n.text("Destinations"))
                .font(.system(size: 18, weight: .semibold))
            if trip.destinations.isEmpty {
                Text(L10n.text("No destinations yet. You can add them later."))
                    .font(.system(size: 15))
                    .foregroundStyle(TripStyle.secondary)
            } else {
                ForEach(Array(trip.destinations.enumerated()), id: \.element.id) { index, destination in
                    DestinationCard(destination: destination, number: index + 1)
                }
            }
            Text(L10n.text("You can continue planning and update these details after creating your trip."))
                .font(.system(size: 14))
                .foregroundStyle(TripStyle.secondary)
        }
        .foregroundStyle(TripStyle.ink)
    }

    private func cover(_ image: Image) -> some View {
        image.resizable()
            .scaledToFill()
            .frame(maxWidth: .infinity)
            .frame(height: 150)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 20))
    }
}
