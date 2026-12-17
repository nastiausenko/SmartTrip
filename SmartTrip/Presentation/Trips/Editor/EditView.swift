//
//  EditView.swift
//  SmartTrip
//
//  Created by Анастасія on 20.11.2026.
//
import SwiftUI

struct EditView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var editor: TripEditorViewModel
    let locationSearchService: any LocationSearchService

    init(
        trip: TripPlan,
        locationSearchService: any LocationSearchService,
        onSaveTrip: @escaping (TripPlan) throws -> Void,
    ) {
        self.locationSearchService = locationSearchService
        _editor = State(initialValue: TripEditorViewModel(trip: trip, onSave: onSaveTrip))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(L10n.text("Edit Trip"))
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(TripStyle.ink)
                TripDetailsStepView(trip: $editor.draft, earliestStartDate: editor.earliestStartDate, earliestEndDate: editor.earliestEndDate)
                TripDestinationsStepView(editor: editor, locationSearchService: locationSearchService)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(TripStyle.background.ignoresSafeArea())
        .tint(TripStyle.blue)
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Button(L10n.text("Cancel")) { dismiss() }
                Spacer()
                Text(L10n.text("Edit Trip"))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(TripStyle.ink)
                Spacer()
                Button(L10n.text("Save")) {
                    if editor.save() {
                        dismiss()
                    }
                }
                .fontWeight(.semibold)
                .disabled(!editor.canSave)
            }
            .padding(.horizontal, 24)
            .frame(minHeight: 54)
            .background(TripStyle.background)
        }
        .preference(key: TripTabBarHiddenKey.self, value: true)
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
}
