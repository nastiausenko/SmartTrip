//
//  SmartTripApp.swift
//  SmartTrip
//
//  Created by Анастасія on 10.09.2026.
//

import SwiftUI

@main
struct SmartTripApp: App {
    @State private var dependencies: AppDependencies?
    @State private var storageError: String?

    var body: some Scene {
        WindowGroup {
            Group {
                if let dependencies {
                    HomeView(
                        repository: dependencies.tripRepository,
                        locationSearchService: dependencies.locationSearchService
                    )
                    .environment(\.weatherService, dependencies.weatherService)
                    .environment(\.packingListGenerationService, dependencies.packingListGenerationService)
                    #if DEBUG
                    .task {
                        await dependencies.backendHealthCheck.runIfRequested(using: dependencies.backendHTTPClient)
                    }
                    #endif
                } else if let storageError {
                    ContentUnavailableView {
                        Label("Couldn't open trips", systemImage: "externaldrive.badge.exclamationmark")
                    } description: {
                        Text(storageError)
                    } actions: {
                        Button("Try Again", action: openStorage)
                    }
                } else {
                    ProgressView("Opening trips…")
                }
            }
            .task {
                if dependencies == nil && storageError == nil { openStorage() }
            }
        }
    }

    private func openStorage() {
        do {
            dependencies = try AppDependencies.live()
            storageError = nil
        } catch {
            storageError = error.localizedDescription
        }
    }
}
