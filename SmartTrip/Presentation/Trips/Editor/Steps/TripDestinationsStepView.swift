//
//  TripDestinationsStepView.swift
//  SmartTrip
//
//  Created by Анастасія on 24.10.2026.
//
import SwiftUI

struct TripDestinationsStepView: View {
    @Bindable var editor: TripEditorViewModel
    let locationSearchService: any LocationSearchService
    @State private var showAddDestination = false
    @State private var destinationToEdit: DestinationPlan?
    @State private var destinationToRemove: DestinationPlan?

    private var destinations: [DestinationPlan] { editor.draft.destinations }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L10n.text("Destinations"))
                .font(.system(size: 20, weight: .bold))

            if destinations.isEmpty {
                emptyDestinations
            } else {
                VStack(spacing: 12) {
                    ForEach(Array(destinations.enumerated()), id: \.element.id) { index, destination in
                        DestinationCard(
                            destination: destination,
                            number: index + 1,
                            onEdit: { destinationToEdit = destination },
                            onRemove: { destinationToRemove = destination },
                            onMoveUp: index > 0 ? { editor.moveDestination(id: destination.id, by: -1) } : nil,
                            onMoveDown: index < destinations.count - 1 ? { editor.moveDestination(
                                id: destination.id,
                                by: 1,
                            ) } : nil,
                        )
                    }
                }

                Button { showAddDestination = true } label: {
                    addLabel(L10n.text("Add destination"))
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 18)).tripShadow()
                }
                .buttonStyle(.plain)

                HStack(spacing: 16) {
                    Image(systemName: "pencil")
                        .font(.system(size: 25, weight: .light))
                        .foregroundStyle(TripStyle.blue)

                    Rectangle()
                        .fill(TripStyle.blue.opacity(0.12))
                        .frame(width: 1, height: 34)

                    Text(
                        L10n
                            .text(
                                "Tap a stop to edit it. Use its menu to move or remove it. Changes are kept when you save the trip.",
                            ),
                    )
                    .font(.system(size: 14))
                    .foregroundStyle(TripStyle.secondary)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 18)).tripShadow()
                .padding(.top, 6)
            }
        }
        .padding(.top, 20)
        .foregroundStyle(TripStyle.ink)
        .tint(TripStyle.blue)
        .sheet(isPresented: $showAddDestination) {
            AddDestinationView(
                searchService: locationSearchService,
                trip: editor.draft,
                onSaveDestination: editor.updateDestination,
            )
        }
        .sheet(item: $destinationToEdit) { destination in
            AddDestinationView(
                searchService: locationSearchService,
                destination: destination,
                trip: editor.draft,
                onSaveDestination: editor.updateDestination,
            )
        }
        .alert(L10n.text("Remove destination?"), isPresented: Binding(
            get: { destinationToRemove != nil },
            set: {
                if !$0 {
                    destinationToRemove = nil
                }
            },
        ), presenting: destinationToRemove) { destination in
            Button(L10n.text("Remove"), role: .destructive) {
                editor.removeDestination(id: destination.id)
                destinationToRemove = nil
            }.foregroundStyle(.red).tint(.red)
            Button(L10n.text("Cancel"), role: .cancel) { destinationToRemove = nil }
        } message: { destination in
            Text(L10n.format(
                "Remove %@ from the route? Its saved places and itinerary will also be removed when you save the trip.",
                String(describing: destination.name),
            ))
        }
    }

    private var emptyDestinations: some View {
        VStack(spacing: 12) {
            destinationIllustration

            Text(L10n.text("Add destinations"))
                .font(.system(size: 22, weight: .bold))

            Text(L10n.text("Plan your route, one stop at a time."))
                .font(.system(size: 15))
                .foregroundStyle(TripStyle.secondary)
                .multilineTextAlignment(.center)

            Button { showAddDestination = true } label: {
                addLabel(L10n.text("Add your first stop"))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 22)).tripShadow()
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
                    control2: CGPoint(x: 155, y: 145),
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

#if DEBUG
    #Preview("Destinations") {
        ScrollView {
            TripDestinationsStepView(
                editor: TripEditorViewModel(
                    trip: TripPlan(
                        name: "Europe",
                        destinations: [DestinationPlan(name: "Rome"), DestinationPlan(name: "Paris")],
                    ),
                    onSave: { _ in },
                ),
                locationSearchService: PreviewLocationSearchService(),
            )
            .padding(24)
        }
        .background(TripStyle.background)
    }
#endif
