//
//  TripDestinationsStepView.swift
//  SmartTrip
//
//  Created by Анастасія on 24.10.2026.
//
import SwiftUI

struct TripDestinationsStepView: View {
    @Binding var budgetAmount: Double?
    let currencyCode: String
    let onAddDestination: () -> Void

    @State private var showBudget = false
    @State private var budgetDraft: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Destinations")
                    .font(.system(size: 18, weight: .semibold))

                VStack(spacing: 16) {
                    destinationIllustration

                    VStack(spacing: 8) {
                        Text("Add destinations")
                            .font(.system(size: 19, weight: .semibold))

                        Text("You can always edit them later.")
                            .font(.system(size: 15))
                            .foregroundStyle(TripStyle.secondary)
                            .multilineTextAlignment(.center)
                    }

                    Button(action: onAddDestination) {
                        HStack(spacing: 12) {
                            Image(systemName: "plus")
                                .font(.system(size: 22, weight: .light))
                            Text("Add destination")
                                .font(.system(size: 16, weight: .medium))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(TripStyle.blue, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 6)
                }
                .padding(16)
                .frame(maxWidth: .infinity)
                .background(TripStyle.panel.opacity(0.65), in: RoundedRectangle(cornerRadius: 18))
            }

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 4) {
                    Text("Additional details")
                        .fontWeight(.semibold)
                    Text("(optional)")
                        .foregroundStyle(TripStyle.secondary)
                }
                .font(.system(size: 17))

                VStack(spacing: 12) {
                    Button {
                        budgetDraft = budgetAmount
                        showBudget = true
                    } label: {
                        detailRow(
                            icon: "wallet.bifold",
                            title: "Budget",
                            value: budgetAmount?.formatted(.currency(code: currencyCode)) ?? "Not set"
                        )
                    }
                    .buttonStyle(.plain)

                    detailRow(
                        icon: "sparkles",
                        title: "Travel style",
                        subtitle: "e.g. Relax, Adventure"
                    )

                    detailRow(
                        icon: "note.text",
                        title: "Notes",
                        subtitle: "Anything to keep in mind?"
                    )
                }
            }
        }
        .padding(.top, 20)
        .foregroundStyle(TripStyle.ink)
        .tint(TripStyle.blue)
        .alert("Budget (\(currencyCode))", isPresented: $showBudget) {
            TextField("Amount", value: $budgetDraft, format: .number)
                .keyboardType(.decimalPad)

            Button("Cancel", role: .cancel) { }
            Button("Save") {
                budgetAmount = budgetDraft
            }
            .disabled(budgetDraft.map { $0 < 0 || !$0.isFinite } ?? false)
        } message: {
            Text("Set a total budget for your trip. Leave the amount empty to remove it.")
        }
    }

    private var destinationIllustration: some View {
        ZStack {
            Image(systemName: "map.fill")
                .font(.system(size: 105, weight: .ultraLight))
                .foregroundStyle(TripStyle.blue.opacity(0.15))
                .rotationEffect(.degrees(-8))

            Image(systemName: "mappin.circle.fill")
                .font(.system(size: 30))
                .foregroundStyle(.white, TripStyle.blue.opacity(0.85))
                .offset(x: -42, y: 20)

            Image(systemName: "mappin.circle.fill")
                .font(.system(size: 30))
                .foregroundStyle(.white, TripStyle.blue.opacity(0.85))
                .offset(x: 44, y: -12)

            Image(systemName: "airplane")
                .font(.system(size: 27))
                .foregroundStyle(TripStyle.blue.opacity(0.55))
                .rotationEffect(.degrees(-25))
                .offset(x: 100, y: -45)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 140)
        .accessibilityHidden(true)
    }

    private func detailRow(
        icon: String,
        title: String,
        subtitle: String? = nil,
        value: String? = nil
    ) -> some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 23))
                .foregroundStyle(TripStyle.blue)
                .frame(width: 26)

            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(size: 16))

                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 14))
                        .foregroundStyle(TripStyle.secondary)
                }
            }

            Spacer(minLength: 8)

            if let value {
                Text(value)
                    .font(.system(size: 15))
                    .foregroundStyle(TripStyle.secondary)
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
        }
        .frame(minHeight: 42)
        .padding(16)
        .background(.white.opacity(0.8), in: RoundedRectangle(cornerRadius: 16))
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }
}

#Preview {
    ScrollView {
        TripDestinationsStepView(
            budgetAmount: .constant(nil),
            currencyCode: "USD",
            onAddDestination: { }
        )
        .padding(24)
    }
    .background(TripStyle.background)
}
