//
//  MainCreateView.swift
//  SmartTrip
//
//  Created by Анастасія on 24.10.2026.
//
import SwiftUI
import PhotosUI

struct TripDetailsStepView: View {
    @Binding var trip: TripPlan

    @State private var selectedPhoto: PhotosPickerItem?
    private let coverPhotos = ["Image", "Image 1", "Image 2"]

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                fieldLabel("Trip name")

                HStack(spacing: 12) {
                    Image(systemName: "suitcase.rolling")
                        .foregroundStyle(TripStyle.blue)

                    TextField(
                        "",
                        text: $trip.name,
                        prompt: Text("e.g. Summer Europe").foregroundStyle(TripStyle.secondary)
                    )
                    .textInputAutocapitalization(.words)
                    .accessibilityLabel("Trip name")
                }
                .font(.system(size: 15))
                .padding(14)
                .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 14))
            }

            VStack(alignment: .leading, spacing: 8) {
                fieldLabel("Description", optional: true)

                TextField(
                    "",
                    text: Binding(get: { trip.tripDescription ?? "" }, set: { trip.tripDescription = $0 }),
                    prompt: Text("A few words about your trip...").foregroundStyle(TripStyle.secondary),
                    axis: .vertical
                )
                .font(.system(size: 15))
                .lineLimit(3...4)
                .frame(minHeight: 60, alignment: .topLeading)
                .padding(14)
                .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 14))
                .accessibilityLabel("Description (optional)")
            }

            HStack(alignment: .top, spacing: 16) {
                OptionalDateField("Start date", date: $trip.startDate, earliestDate: Calendar.current.startOfDay(for: Date()), latestDate: TripSchedule().limits(for: .tripStart, in: trip).latest ?? .distantFuture)
                OptionalDateField("End date", date: $trip.endDate, earliestDate: max(Calendar.current.startOfDay(for: Date()), TripSchedule().limits(for: .tripEnd, in: trip).earliest ?? .distantPast))
            }

            if let conflict = TripSchedule().conflicts(in: trip).first {
                Label(conflict.localizedDescription, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
            }

            VStack(alignment: .leading, spacing: 12) {
                fieldLabel("Cover photo", optional: true)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        PhotosPicker(selection: $selectedPhoto, matching: .images) {
                            VStack(spacing: 7) {
                                Image(systemName: "plus")
                                    .font(.system(size: 25, weight: .light))
                                    .foregroundStyle(TripStyle.blue)
                                Text("Add")
                                    .font(.system(size: 13))
                                    .foregroundStyle(TripStyle.secondary)
                            }
                            .frame(width: 80, height: 90)
                            .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .accessibilityLabel("Add cover photo")

                        ForEach(coverPhotos, id: \.self) { name in
                            coverPhotoButton(name)
                        }

                        if trip.coverAssetName == nil,
                           let coverPhotoData = trip.coverPhotoData,
                           let image = UIImage(data: coverPhotoData) {
                            Button {
                                trip.coverPhotoData = nil
                                selectedPhoto = nil
                            } label: {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 88, height: 90)
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                                    .overlay(alignment: .topTrailing) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.white, TripStyle.blue)
                                            .padding(5)
                                    }
                            }
                            .accessibilityLabel("Remove uploaded cover photo")
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                fieldLabel("Travelers")

                HStack(spacing: 14) {
                    Image(systemName: "person.2")
                        .foregroundStyle(TripStyle.blue)

                    Text(trip.travelersCount.formatted())
                        .font(.system(size: 16))
                        .monospacedDigit()
                        .accessibilityLabel("\(trip.travelersCount) travelers")

                    Spacer()

                    Button {
                        trip.travelersCount -= 1
                    } label: {
                        Image(systemName: "minus")
                            .frame(width: 42, height: 42)
                            .background(TripStyle.blue.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .foregroundStyle(TripStyle.blue)
                    .disabled(trip.travelersCount <= 1)
                    .accessibilityLabel("Remove traveler")

                    Button {
                        trip.travelersCount += 1
                    } label: {
                        Image(systemName: "plus")
                            .frame(width: 42, height: 42)
                            .background(TripStyle.blue.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .foregroundStyle(TripStyle.blue)
                    .accessibilityLabel("Add traveler")
                }
                .font(.system(size: 20))
                .padding(.leading, 14)
                .padding(.trailing, 4)
                .padding(.vertical, 4)
                .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 14))
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(TripStyle.ink)
        .tint(TripStyle.blue)
        .task(id: selectedPhoto) {
            guard let photo = selectedPhoto,
                  let data = try? await photo.loadTransferable(type: Data.self),
                  !Task.isCancelled, selectedPhoto == photo else { return }

            trip.coverPhotoData = data
            trip.coverAssetName = nil
        }
    }

    private func fieldLabel(_ title: String, optional: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .foregroundStyle(TripStyle.ink)
            if optional {
                Text("(optional)")
                    .foregroundStyle(TripStyle.secondary)
            }
        }
        .font(.system(size: 15))
    }

    private func coverPhotoButton(_ name: String) -> some View {
        Button {
            if trip.coverAssetName == name {
                trip.coverAssetName = nil
                trip.coverPhotoData = nil
            } else {
                trip.coverAssetName = name
                trip.coverPhotoData = nil
            }
            selectedPhoto = nil
        } label: {
            Image(name)
                .resizable()
                .scaledToFill()
                .frame(width: 88, height: 90)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(alignment: .topTrailing) {
                    if trip.coverAssetName == name {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.white, TripStyle.blue)
                            .padding(5)
                    }
                }
        }
        .accessibilityLabel("Cover photo \(name)")
        .accessibilityAddTraits(trip.coverAssetName == name ? .isSelected : [])
    }
}

#if DEBUG
#Preview {
    CreateTripView(locationSearchService: PreviewLocationSearchService(), onCreateTrip: { _ in })
}
#endif
