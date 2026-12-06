//
//  MainCreateView.swift
//  SmartTrip
//
//  Created by Анастасія on 24.10.2026.
//
import SwiftUI
import PhotosUI

struct TripDetailsStepView: View {
    @Binding var tripName: String
    @Binding var tripDescription: String
    @Binding var startDate: Date?
    @Binding var endDate: Date?
    @Binding var coverPhotoData: Data?
    @Binding var selectedCoverPhoto: String?
    @Binding var travelers: Int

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
                        text: $tripName,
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
                    text: $tripDescription,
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
                dateField("Start date", selection: $startDate, earliestDate: .distantPast)
                dateField("End date", selection: $endDate, earliestDate: startDate ?? .distantPast)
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

                        if selectedCoverPhoto == nil,
                           let coverPhotoData,
                           let image = UIImage(data: coverPhotoData) {
                            Button {
                                self.coverPhotoData = nil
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

                    Text(travelers.formatted())
                        .font(.system(size: 16))
                        .monospacedDigit()
                        .accessibilityLabel("\(travelers) travelers")

                    Spacer()

                    Button {
                        travelers -= 1
                    } label: {
                        Image(systemName: "minus")
                            .frame(width: 42, height: 42)
                            .background(TripStyle.blue.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .foregroundStyle(TripStyle.blue)
                    .disabled(travelers <= 1)
                    .accessibilityLabel("Remove traveler")

                    Button {
                        travelers += 1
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
        .onChange(of: startDate) {
            if let startDate, let endDate, !TripSchedule().isValid(startDate: startDate, endDate: endDate) {
                self.endDate = startDate
            }
        }
        .onChange(of: selectedPhoto) {
            Task {
                guard let photo = selectedPhoto,
                      let data = try? await photo.loadTransferable(type: Data.self),
                      selectedPhoto == photo else { return }

                coverPhotoData = data
                selectedCoverPhoto = nil
            }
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

    private func dateField(_ title: String, selection: Binding<Date?>, earliestDate: Date) -> some View {
        let defaultDate = max(Calendar.current.startOfDay(for: Date()), earliestDate)
        let date = Binding<Date>(
            get: { selection.wrappedValue ?? defaultDate },
            set: { selection.wrappedValue = $0 }
        )
        return VStack(alignment: .leading, spacing: 8) {
            fieldLabel(title)

            HStack(spacing: 6) {
                Image(systemName: "calendar")
                    .font(.system(size: 19))
                    .foregroundStyle(TripStyle.blue)

                if selection.wrappedValue == nil {
                    Button("Set date") { selection.wrappedValue = defaultDate }
                        .font(.system(size: 13))
                        .accessibilityLabel("Set \(title.lowercased())")
                } else {
                    DatePicker(title, selection: date, in: earliestDate..., displayedComponents: .date)
                        .labelsHidden()
                        .datePickerStyle(.compact)
                        .font(.system(size: 13))
                    Button {
                        selection.wrappedValue = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                    }
                    .accessibilityLabel("Clear \(title.lowercased())")
                }
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(TripStyle.panel, in: RoundedRectangle(cornerRadius: 14))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func coverPhotoButton(_ name: String) -> some View {
        Button {
            if selectedCoverPhoto == name {
                selectedCoverPhoto = nil
                coverPhotoData = nil
            } else {
                selectedCoverPhoto = name
                coverPhotoData = nil
            }
            selectedPhoto = nil
        } label: {
            Image(name)
                .resizable()
                .scaledToFill()
                .frame(width: 88, height: 90)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(alignment: .topTrailing) {
                    if selectedCoverPhoto == name {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.white, TripStyle.blue)
                            .padding(5)
                    }
                }
        }
        .accessibilityLabel("Cover photo \(name)")
        .accessibilityAddTraits(selectedCoverPhoto == name ? .isSelected : [])
    }
}

#if DEBUG
#Preview {
    CreateTripView(locationSearchService: PreviewLocationSearchService(), onCreateTrip: { _ in })
}
#endif
