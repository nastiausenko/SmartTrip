//
//  StepProgressView.swift
//  SmartTrip
//
//  Created by Анастасія on 24.10.2026.
//
import SwiftUI

struct StepProgressView: View {
    let currentStep: Int
    let totalSteps: Int

    var body: some View {
        HStack(spacing: 40) {
            HStack(spacing: 6) {
                ForEach(1 ... totalSteps, id: \.self) { step in
                    Capsule()
                        .fill(
                            step <= currentStep
                                ? TripStyle.blue
                                : TripStyle.secondary.opacity(0.12),
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: 4)
                }
            }

            Text("\(currentStep)/\(totalSteps)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        .frame(maxWidth: .infinity)
    }
}
