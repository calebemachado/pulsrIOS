#if DEBUG
import SwiftUI
import WidgetKit

/// DEBUG only: draws the Home Screen widget's views for every state, at the iPhone 16 Pro Max sizes,
/// so they can be checked in the Simulator without a signed build (no App Group there). Launch with
/// `-widgetGallery small|medium`, optionally `-widgetGalleryPage 1` and `-widgetGalleryLargeText YES`.
/// The real widget adds the system's margins and container background; this screen imitates both.
struct WidgetGalleryView: View {
    static var requestedFamily: WidgetFamily? {
        switch UserDefaults.standard.string(forKey: "widgetGallery") {
        case "small": return .systemSmall
        case "medium": return .systemMedium
        default: return nil
        }
    }

    var family: WidgetFamily
    private let page = UserDefaults.standard.integer(forKey: "widgetGalleryPage")
    private let largeText = UserDefaults.standard.bool(forKey: "widgetGalleryLargeText")

    private var size: CGSize { family == .systemMedium ? CGSize(width: 364, height: 170) : CGSize(width: 170, height: 170) }
    private var perPage: Int { family == .systemMedium ? 4 : 6 }

    var body: some View {
        let samples = SmartWidgetSamples.all()
        let shown = Array(samples.dropFirst(page * perPage).prefix(perPage))
        let columns = Array(repeating: GridItem(.fixed(size.width), spacing: 20), count: family == .systemMedium ? 1 : 2)
        ZStack {
            LinearGradient(colors: [Color(hex: 0x3B2C74), Color(hex: 0x0F5363)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(shown, id: \.name) { sample in
                    VStack(spacing: 4) {
                        SmartWidgetView(content: sample.content, family: family)
                            .padding(16)
                            .frame(width: size.width, height: size.height)
                            .background(SmartWidgetBackground())
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        Text(sample.name).font(.caption2.weight(.semibold)).foregroundStyle(.white)
                    }
                }
            }
            .dynamicTypeSize(largeText ? .accessibility1 : .large)
        }
    }
}
#endif
