//
//  TripDestinationsStepView.swift
//  SmartTrip
//
//  Created by Анастасія on 24.10.2026.
//
import SwiftUI

struct TripDestinationsStepView: View {
    let destinations: [DestinationPlan]
    let onAddDestination: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Destinations")
                .font(.system(size: 20, weight: .bold))

            if destinations.isEmpty {
                emptyDestinations
            } else {
                VStack(spacing: 12) {
                    ForEach(destinations.indices, id: \.self) { index in
                        DestinationCard(destination: destinations[index], number: index + 1)
                    }
                }

                Button(action: onAddDestination) {
                    addLabel("Add destination")
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 18))
                }
                .buttonStyle(.plain)

                HStack(spacing: 16) {
                    Image(systemName: "pencil")
                        .font(.system(size: 25, weight: .light))
                        .foregroundStyle(TripStyle.blue)

                    Rectangle()
                        .fill(TripStyle.blue.opacity(0.12))
                        .frame(width: 1, height: 34)

                    Text("You can change dates, reorder stops and add more details later.")
                        .font(.system(size: 14))
                        .foregroundStyle(TripStyle.secondary)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 18))
                .padding(.top, 6)
            }
        }
        .padding(.top, 20)
        .foregroundStyle(TripStyle.ink)
        .tint(TripStyle.blue)
    }

    private var emptyDestinations: some View {
        VStack(spacing: 12) {
            destinationIllustration

            Text("Add destinations")
                .font(.system(size: 22, weight: .bold))

            Text("Plan your route, one stop at a time.")
                .font(.system(size: 15))
                .foregroundStyle(TripStyle.secondary)
                .multilineTextAlignment(.center)

            Button(action: onAddDestination) {
                addLabel("Add your first stop")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 22))
    }

    private func addLabel(_ title: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "plus")
                .font(.system(size: 23, weight: .light))
            Text(title)
                .font(.system(size: 16, weight: .semibold))
        }
        .foregroundStyle(TripStyle.blue)
    }

    private var destinationIllustration: some View {
        ZStack {
            Image(systemName: "cloud.fill")
                .font(.system(size: 30))
                .foregroundStyle(TripStyle.blue.opacity(0.12))
                .offset(x: -92, y: -8)

            Image(systemName: "cloud.fill")
                .font(.system(size: 30))
                .foregroundStyle(TripStyle.blue.opacity(0.12))
                .offset(x: -52, y: -54)

            Image(systemName: "cloud.fill")
                .font(.system(size: 27))
                .foregroundStyle(TripStyle.blue.opacity(0.12))
                .offset(x: 98, y: 38)

            Image(systemName: "map.fill")
                .font(.system(size: 124, weight: .ultraLight))
                .foregroundStyle(TripStyle.blue.opacity(0.15))
                .rotationEffect(.degrees(-8))
                .offset(y: 14)

            Path { path in
                path.move(to: CGPoint(x: 82, y: 114))
                path.addCurve(
                    to: CGPoint(x: 228, y: 46),
                    control1: CGPoint(x: 126, y: 65),
                    control2: CGPoint(x: 155, y: 145)
                )
            }
            .stroke(TripStyle.blue.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [4, 5]))
            .frame(width: 260, height: 150)

            Image(systemName: "mappin.circle.fill")
                .font(.system(size: 30))
                .foregroundStyle(.white, TripStyle.blue)
                .offset(x: -44, y: 36)

            Image(systemName: "mappin.circle.fill")
                .font(.system(size: 30))
                .foregroundStyle(.white, TripStyle.blue)
                .offset(x: 18, y: 8)

            Image(systemName: "airplane")
                .font(.system(size: 37))
                .foregroundStyle(TripStyle.blue.opacity(0.55))
                .rotationEffect(.degrees(-25))
                .offset(x: 96, y: -36)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 150)
        .accessibilityHidden(true)
    }
}

#Preview("No destinations") {
    ScrollView {
        TripDestinationsStepView(destinations: [], onAddDestination: { })
            .padding(24)
    }
    .background(TripStyle.background)
}

#Preview("Added destinations") {
    ScrollView {
        TripDestinationsStepView(
            destinations: [
                DestinationPlan(
                    name: "Rome",
                    country: "Italy",
                    arrivalDate: Calendar.current.date(from: DateComponents(year: 2027, month: 6, day: 10)),
                    departureDate: Calendar.current.date(from: DateComponents(year: 2027, month: 6, day: 14)),
                    coverAssetName: "Image 2"
                ),
                DestinationPlan(
                    name: "Santorini",
                    country: "Greece",
                    arrivalDate: Calendar.current.date(from: DateComponents(year: 2027, month: 6, day: 14)),
                    departureDate: Calendar.current.date(from: DateComponents(year: 2027, month: 6, day: 17)),
                    coverAssetName: "Image 1"
                )
            ],
            onAddDestination: { }
        )
        .padding(24)
    }
    .background(TripStyle.background)
}
