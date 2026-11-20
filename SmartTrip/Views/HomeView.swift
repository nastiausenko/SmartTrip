//
//  HomeView.swift
//  SmartTrip
//
//  Created by Анастасія on 20.09.2026.
//
import SwiftUI
import SwiftData

enum Tabs {
    case home, explore, profile
}

struct HomeView: View {
    @State private var selectedTab: Tabs = .home
    @State private var hideTabBar = false
    
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if selectedTab == .home {
                    MyTripsView {
                        selectedTab = .profile
                    }
                } else if selectedTab == .explore {
                    ContentUnavailableView("Explore", systemImage: "safari")
                } else {
                    ContentUnavailableView("Profile", systemImage: "person.crop.circle")
                }
            }

            if !hideTabBar {
                HStack(spacing: 0) {
                    tabButton("Trips", icon: "airplane.up.right", tab: .home)
                    tabButton("Explore", icon: "safari", tab: .explore)
                    tabButton("Profile", icon: "person", tab: .profile)
                }
                .padding(.top, 14)
                .padding(.bottom, 8)
                .background(TripStyle.background)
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

#Preview {
    HomeView().modelContainer(for: Trip.self, inMemory: true).onAppear {
        if let url = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first {
            print("Database directory: \(url.path)")
        }
    }
}
