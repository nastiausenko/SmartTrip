//
//  NewTrip.swift
//  SmartTrip
//
//  Created by Анастасія on 18.09.2026.
//

import SwiftUI
import SwiftData

struct NewTripView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var currentStep = 1
    @State private var tripName = ""
    @State private var tripDescription = ""
    @State private var startDate = Date()
    @State private var endDate = Date()
    @State private var coverPhotoData: Data?
    @State private var selectedCoverPhoto: String?
    @State private var travelers = 2
    @State private var addDestination = false
    @State private var showSaveError = false
    @State private var saveErrorMessage = ""
    private let totalSteps = 3

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                navigationHeader

                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Create a Trip")
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(TripStyle.ink)

                            Text(currentStep == 1 ? "Let's plan your next adventure" : "What's the plan?")
                                .font(.system(size: 16))
                                .foregroundStyle(TripStyle.secondary)
                        }

                        if currentStep == 1 {
                            TripDetailsStepView(
                                tripName: $tripName,
                                tripDescription: $tripDescription,
                                startDate: $startDate,
                                endDate: $endDate,
                                coverPhotoData: $coverPhotoData,
                                selectedCoverPhoto: $selectedCoverPhoto,
                                travelers: $travelers
                            )
                        } else if currentStep == 2{
                            AddDestinationView()
                        } else {
                            TripReviewStepView()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.top, 12)
                    .padding(.bottom, 20)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
            .background(TripStyle.background.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                nextButton
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $addDestination) {
                AddDestinationView()
            }
            .alert("Couldn't save trip", isPresented: $showSaveError) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(saveErrorMessage)
            }
        }
        .tint(TripStyle.blue)
    }

    private var navigationHeader: some View {
        HStack(spacing: 24) {
            Button {
                if currentStep == 1 {
                    dismiss()
                } else {
                    currentStep -= 1
                }
            } label: {
                Image(systemName: currentStep == 1 ? "xmark" : "arrow.left")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(TripStyle.secondary)
                    .frame(width: 44, height: 44, alignment: .leading)
            }
            .accessibilityLabel(currentStep == 1 ? "Close" : "Back")

            StepProgressView(currentStep: currentStep, totalSteps: totalSteps)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.top, 6)
    }

    private var nextButton: some View {
        Button {
            if currentStep < totalSteps {
                currentStep += 1
            } else {
                createTrip()
            }
        } label: {
            Text(currentStep == totalSteps ? "Create Trip" : "Next")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .background(TripStyle.blue, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(tripName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .opacity(tripName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.55 : 1)
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(TripStyle.background)
    }

    private var destinations: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Destinations")
                    .font(.title3)
                    .bold()

                Spacer()

                Button("Add", systemImage: "plus") {
                    addDestination = true
                }
                .buttonStyle(.borderedProminent)
            }

            ContentUnavailableView(
                "No destinations",
                systemImage: "map",
                description: Text("Add your first destination to start planning your trip.")
            )
            .frame(maxWidth: .infinity)
        }
    }

    private func createTrip() {
        let newTrip = Trip(
            name: tripName.trimmingCharacters(in: .whitespacesAndNewlines),
            tripDescription: tripDescription.isEmpty ? nil : tripDescription,
            startDate: startDate,
            endDate: endDate,
            travelersCount: travelers,
            coverAssetName: selectedCoverPhoto,
            coverPhotoData: coverPhotoData
        )

        context.insert(newTrip)
        do {
            try context.save()
            dismiss()
        } catch {
            context.delete(newTrip)
            saveErrorMessage = error.localizedDescription
            showSaveError = true
        }
    }
}

#Preview {
    NewTripView()
        .modelContainer(for: Trip.self, inMemory: true)
}
