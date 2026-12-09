//
//  CreateTripView.swift
//  SmartTrip
//
//  Created by Анастасія on 18.09.2026.
//

import SwiftUI

struct CreateTripView: View {
    @Environment(\.dismiss) private var dismiss
    let locationSearchService: any LocationSearchService
    @State private var editor: TripEditorViewModel

    @State private var currentStep = 1
    private let totalSteps = 3

    init(locationSearchService: any LocationSearchService, onCreateTrip: @escaping (TripPlan) throws -> Void) {
        self.locationSearchService = locationSearchService
        _editor = State(initialValue: TripEditorViewModel(
            trip: TripPlan(name: "", travelersCount: 2),
            onSave: onCreateTrip,
        ))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                navigationHeader

                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L10n.text("Create a Trip"))
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(TripStyle.ink)

                            Text(
                                currentStep == 1 ? L10n.text("Let's plan your next adventure") : L10n
                                    .text("What's the plan?"),
                            )
                            .font(.system(size: 16))
                            .foregroundStyle(TripStyle.secondary)
                        }

                        if currentStep == 1 {
                            TripDetailsStepView(trip: $editor.draft)
                        } else if currentStep == 2 {
                            TripDestinationsStepView(editor: editor, locationSearchService: locationSearchService)
                        } else {
                            TripReviewStepView(trip: editor.draft)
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
            .alert(L10n.text("Couldn't save trip"), isPresented: Binding(
                get: { editor.errorMessage != nil },
                set: {
                    if !$0 {
                        editor.errorMessage = nil
                    }
                },
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(editor.errorMessage ?? "")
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
            .accessibilityLabel(currentStep == 1 ? L10n.text("Close") : L10n.text("Back"))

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
            } else if editor.save() {
                dismiss()
            }
        } label: {
            Text(currentStep == totalSteps ? L10n.text("Create Trip") : L10n.text("Next"))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .background(TripStyle.blue, in: Capsule()).tripShadow()
        }
        .buttonStyle(.plain)
        .disabled(!editor.canSave)
        .opacity(editor.canSave ? 1 : 0.55)
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(TripStyle.background)
    }
}

#if DEBUG
    #Preview {
        CreateTripView(locationSearchService: PreviewLocationSearchService(), onCreateTrip: { _ in })
    }
#endif
