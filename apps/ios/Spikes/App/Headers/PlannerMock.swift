import BetterRailKit
import SwiftUI
import UIKit

/// `planner-screen.tsx`: RN draws no navigation bar here; its header row (updates, settings) becomes toolbar items.
struct PlannerMock: View {
    let style: HeaderStyle
    let language: AppLanguage
    @State private var showSettings = [.settings, .uiSettings].contains(SpikeConfig.screen)

    var body: some View {
        Themed { palette in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(L("plan.title", language))
                        .font(.spikeHeebo(32, .bold, relativeTo: .largeTitle))
                        .foregroundStyle(palette.text)
                        .padding(.bottom, 3)

                    fieldLabel(L("plan.origin", language), palette)
                    StationPhotoCard(image: "tlv-center", name: MockData.name(MockData.originId, language))
                        .padding(.bottom, 16)

                    // The swap button overlaps the cards' trailing edge, as in RN
                    Button {} label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 56, height: 56)
                    }
                    .glassEffect(.regular.tint(palette.secondary).interactive(), in: .circle)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 10)
                    .padding(.top, -46)
                    .padding(.bottom, -14)
                    .zIndex(1)

                    fieldLabel(L("plan.destination", language), palette)
                    StationPhotoCard(image: "jerusalem-itzhak-navon", name: MockData.name(MockData.destinationId, language))
                        .padding(.bottom, 16)

                    fieldLabel(L("plan.leaveAt", language), palette)
                    Text(L("plan.now", language))
                        .font(.spikeHeebo(17))
                        .foregroundStyle(palette.text)
                        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                        .padding(.horizontal, 16)
                        .background(palette.cardBackground, in: .rect(cornerRadius: 12))
                        .padding(.bottom, 24)

                    Text(L("plan.find", language))
                        .font(.spikeHeebo(17, .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(palette.primary, in: .capsule)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            .background(palette.background)
            .mockHeader(style, palette: palette)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button(L("routes.updates", language), systemImage: "doc.plaintext") {}
                    Button(L("settings.title", language), systemImage: "gearshape") {}
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsSheetMock(
                    style: SpikeConfig.headerStyle, language: language,
                    startOnAppearance: SpikeConfig.screen == .uiSettings)
            }
        }
    }

    private func fieldLabel(_ text: String, _ palette: Palette) -> some View {
        Text(text)
            .font(.spikeHeebo(15, .medium))
            .foregroundStyle(palette.label)
            .padding(.bottom, 4)
    }
}

/// `StationCard`: the station photo with its name.
struct StationPhotoCard: View {
    let image: String
    let name: String

    var body: some View {
        Color.clear
            .frame(height: 120)
            .overlay { BundledImage(name: image) }
            .overlay(alignment: .bottomLeading) {
                Text(name)
                    .font(.spikeHeebo(22, .bold, relativeTo: .title2))
                    .foregroundStyle(.white)
                    .shadow(color: .black, radius: 3, y: 1)
                    .padding(.leading, 12)
                    .padding(.bottom, 8)
            }
            .clipShape(.rect(cornerRadius: 14))
            .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
    }
}

/// A station photo bundled as a loose `.jpg`.
struct BundledImage: View {
    let name: String

    var body: some View {
        if let path = Bundle.main.path(forResource: name, ofType: "jpg"), let image = UIImage(contentsOfFile: path) {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            Color.gray
        }
    }
}
