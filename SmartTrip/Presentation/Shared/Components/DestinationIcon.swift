import SwiftUI

struct DestinationIcon: View {
    var body: some View {
        Image(systemName: "mappin.and.ellipse")
            .font(.title3)
            .foregroundStyle(TripStyle.blue)
            .frame(width: 26)
    }
}
