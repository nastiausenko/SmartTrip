//
//  SmartTripApp.swift
//  SmartTrip
//
//  Created by Анастасія on 10.09.2026.
//

import SwiftUI

@main
struct SmartTripApp: App {
    @State private var coordinator = AppDependencies.makeAuthCoordinator()

    private var session: LocalDataSession { coordinator.dataSession }

    var body: some Scene {
        WindowGroup {
            Group {
                if coordinator.state == .welcome {
                    SignInView(coordinator: coordinator)
                } else if let dependencies = session.dependencies {
                    HomeView(
                        repository: dependencies.tripRepository,
                        locationSearchService: dependencies.locationSearchService,
                        sessionCoordinator: coordinator
                    )
                    .id(session.identity)
                    .environment(\.accommodationRepository, dependencies.accommodationRepository)
                    .environment(\.accommodationSearchService, dependencies.accommodationSearchService)
                    .environment(\.itineraryGenerationService, dependencies.itineraryGenerationService)
                    .environment(\.itineraryDirectionsService, dependencies.itineraryDirectionsService)
                    .environment(\.itineraryRepository, dependencies.itineraryRepository)
                    .environment(\.budgetRepository, dependencies.budgetRepository)
                    .environment(\.exchangeRateService, dependencies.exchangeRateService)
                    .environment(\.weatherService, dependencies.weatherService)
                    .environment(\.packingListGenerationService, dependencies.packingListGenerationService)
                    .environment(\.placeEnrichmentRepository, dependencies.placeEnrichmentRepository)
                    .environment(\.placeImageLoader, dependencies.imageLoader)
                    .environment(\.placesRepository, dependencies.placesRepository)
                    .environment(\.placeSearchService, dependencies.placeSearchService)
                    #if DEBUG
                    .task {
                        await dependencies.backendHealthCheck.runIfRequested(using: dependencies.backendHTTPClient)
                    }
                    #endif
                } else if let storageError = session.error {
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
            .task { coordinator.start() }
            .onOpenURL { coordinator.handleURL($0) }
        }
    }

    private func openStorage() {
        session.retry()
    }
}
