import SwiftUI
import MapKit

extension PlacePin {
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// A home area's grid square: the 0.01° cell the rounded point stands for.
    var square: [CLLocationCoordinate2D] {
        let h = 0.005
        return [CLLocationCoordinate2D(latitude: latitude - h, longitude: longitude - h),
                CLLocationCoordinate2D(latitude: latitude - h, longitude: longitude + h),
                CLLocationCoordinate2D(latitude: latitude + h, longitude: longitude + h),
                CLLocationCoordinate2D(latitude: latitude + h, longitude: longitude - h)]
    }
}

/// One place on a map: a pin, or — for a home area — a soft square with the
/// emoji in its middle, so nothing points at a house.
@MapContentBuilder
func placeMarks(_ pin: PlacePin) -> some MapContent {
    if pin.isArea {
        MapPolygon(coordinates: pin.square)
            .foregroundStyle(Theme.green.opacity(0.16))
            .stroke(Theme.green.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
        Annotation(pin.label, coordinate: pin.coordinate, anchor: .center) {
            PinBubble(pin: pin)
        }
        .tag(pin.id)
    } else {
        Annotation(pin.label, coordinate: pin.coordinate, anchor: .bottom) {
            PinBubble(pin: pin)
        }
        .tag(pin.id)
    }
}

/// `.automatic` frames the pins tightly, so a single pin landed at street
/// level. One pin gets a neighbourhood-sized view instead.
func placesCamera(_ pins: [PlacePin]) -> MapCameraPosition {
    guard pins.count == 1, let only = pins.first else { return .automatic }
    return .region(MKCoordinateRegion(center: only.coordinate,
                                      latitudinalMeters: 3_000, longitudinalMeters: 3_000))
}

/// A real map (2026-11-27) — it replaced a drawing whose pins sat at made-up
/// positions and whose labels ran into each other.
///
/// In a card it is a still preview: a map that pans inside a scrolling page
/// fights the scroll. Tapping it opens the same pins full screen, where it
/// pans and zooms. Pin titles are MapKit's own, so colliding labels hide
/// themselves instead of overlapping.
struct PlacesMapView: View {
    let pins: [PlacePin]
    var height: CGFloat = 200
    var title: String = "Places"
    @Environment(ModalHost.self) private var modalHost

    var body: some View {
        Map(initialPosition: placesCamera(pins), interactionModes: []) {
            ForEach(pins) { pin in placeMarks(pin) }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(alignment: .topTrailing) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Theme.inkDeep)
                .frame(width: 30, height: 30)
                .background(Circle().fill(.regularMaterial))
                .padding(8)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            modalHost.presentFullScreen {
                FullScreenPlacesMap(pins: pins, title: title) { modalHost.dismissFullScreen() }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Map of \(pins.count) places. Opens full screen.")
        .accessibilityAddTraits(.isButton)
    }
}

/// The emoji in a white circle, a little larger the more you've prayed there.
struct PinBubble: View {
    let pin: PlacePin

    var body: some View {
        let size = 30 + min(14, CGFloat(pin.count - 1) * 2)
        ZStack(alignment: .topTrailing) {
            Text(pin.emoji)
                .font(.system(size: size * 0.5))
                .frame(width: size, height: size)
                .background(Circle().fill(.white))
                .overlay(Circle().strokeBorder(Theme.green.opacity(0.5), lineWidth: 1.5))
                .shadow(color: .black.opacity(0.18), radius: 3, y: 2)
            if pin.count > 1 {
                Text("\(pin.count)")
                    .font(Theme.sans(10, .heavy))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 18, minHeight: 18)
                    .background(Capsule().fill(Theme.green))
                    .offset(x: 6, y: -6)
            }
        }
    }
}

/// Full screen: pan, zoom, and a list of the places under the map.
private struct FullScreenPlacesMap: View {
    let pins: [PlacePin]
    let title: String
    let onClose: () -> Void
    @State private var selected: String?

    var body: some View {
        ZStack(alignment: .top) {
            Map(initialPosition: placesCamera(pins), selection: $selected) {
                ForEach(pins) { pin in placeMarks(pin) }
            }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            .ignoresSafeArea()

            HStack {
                Text(title)
                    .font(Theme.sans(17, .bold))
                    .foregroundStyle(Theme.inkDeep)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(.regularMaterial))
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Theme.inkDeep)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(.regularMaterial))
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .overlay(alignment: .bottom) {
            if let id = selected, let pin = pins.first(where: { $0.id == id }) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(pin.emoji) \(pin.label)")
                        .font(Theme.sans(16, .bold))
                        .foregroundStyle(Theme.inkDeep)
                    Text(detail(pin))
                        .font(Theme.sans(13, .semibold))
                        .foregroundStyle(Theme.inkMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.regularMaterial))
                .padding(16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Theme.spring, value: selected)
        .transition(.opacity)
    }

    private func detail(_ pin: PlacePin) -> String {
        let times = pin.count == 1 ? "Once" : "\(pin.count) times"
        guard !pin.people.isEmpty else { return times }
        return "\(times), by \(ListFormatter.localizedString(byJoining: pin.people))"
    }
}
