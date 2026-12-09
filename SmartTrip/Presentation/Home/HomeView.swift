//
//  HomeView.swift
//  SmartTrip
//
//  Created by Анастасія on 20.09.2026.
//
import MapKit
import SwiftUI

enum Tabs {
    case home, explore, profile
}

struct HomeView: View {
    let repository: any TripRepository
    let locationSearchService: any LocationSearchService
    var sessionCoordinator: AuthSessionCoordinator?
    @State private var selectedTab: Tabs = .home
    @State private var hideTabBar = false
    @State private var exploreCamera: MapCameraPosition = .automatic

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if selectedTab == .home {
                    MyTripsView(
                        repository: repository,
                        locationSearchService: locationSearchService,
                        profilePhotoURL: profilePhotoURL,
                    ) {
                        selectedTab = .profile
                    }
                } else if selectedTab == .explore {
                    ExploreMapView(camera: $exploreCamera)
                } else if let sessionCoordinator {
                    AccountAccessView(coordinator: sessionCoordinator)
                } else {
                    ContentUnavailableView(L10n.text("Profile"), systemImage: "person.crop.circle")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !hideTabBar {
                HStack(spacing: 0) {
                    tabButton(L10n.text("Trips"), icon: "airplane.up.right", tab: .home)
                    tabButton(L10n.text("Explore"), icon: "safari", tab: .explore)
                    tabButton(L10n.text("Profile"), icon: "person", tab: .profile)
                }
                .padding(.top, 14)
                .padding(.bottom, 8)
                .background(Color.white.opacity(0.95))
                .overlay(alignment: .top) {
                    TripStyle.secondary.opacity(0.12)
                        .frame(height: 1)
                }
            }
        }
        .background(TripStyle.background.ignoresSafeArea())
        .tint(TripStyle.blue)
        .preferredColorScheme(.light)
        .onPreferenceChange(TripTabBarHiddenKey.self) { hideTabBar = $0 }
    }

    private var profilePhotoURL: URL? {
        guard let sessionCoordinator,
              case let .active(.authenticated(user)) = sessionCoordinator.state
        else {
            return nil
        }
        return user.photoURL
    }

    private func tabButton(_ title: String, icon: String, tab: Tabs) -> some View {
        Button {
            selectedTab = tab
        } label: {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 23))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(selectedTab == tab ? TripStyle.blue : TripStyle.secondary)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
    }
}

struct TripTabBarHiddenKey: PreferenceKey {
    static let defaultValue = false

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

#if DEBUG
    #Preview {
        HomeView(repository: PreviewTripRepository(), locationSearchService: PreviewLocationSearchService())
    }
#endif
