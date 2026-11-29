import SwiftUI
import MapKit

/// Tap a place — the pill on a post, or a row in "Places you've prayed" —
/// and see where it is (2026-11-28). It shows EXACTLY what the viewer is
/// allowed to know: an exact pin for a masjid or a named saved spot, a ~1 km
/// square for anything fuzzier, and on your own post your own exact spot
/// (with a line saying what friends see instead).
struct PlaceMapCard: View {
    let label: String
    let latitude: Double
    let longitude: Double
    let precise: Bool
    /// Extra line under the map, e.g. what your friends see of your own post.
    var note: String? = nil

    private var pin: PlacePin {
        PlacePin(id: label, emoji: String(label.prefix(1)), label: String(label.dropFirst(2)),
                 latitude: latitude, longitude: longitude, count: 1, isArea: !precise)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(label)
                .font(Theme.sans(19, .bold))
                .foregroundStyle(Theme.inkDeep)
                .lineLimit(2)
            Map(initialPosition: .region(MKCoordinateRegion(
                    center: pin.coordinate,
                    latitudinalMeters: precise ? 900 : 2_600,
                    longitudinalMeters: precise ? 900 : 2_600))) {
                placeMarks(pin)
            }
            .mapStyle(.standard(pointsOfInterest: precise ? .all : .excludingAll))
            .frame(height: 250)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            // One line: your own post's note already says what friends see.
            if note == nil {
                Text(precise ? "Exact location" : "Somewhere in this square, about 1 km across")
                    .font(Theme.sans(13, .semibold))
                    .foregroundStyle(Theme.inkMuted)
            }
            if let note {
                Label(note, systemImage: "lock.fill")
                    .font(Theme.sans(12.5, .semibold))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if precise {
                Button {
                    let item = MKMapItem(placemark: MKPlacemark(coordinate: pin.coordinate))
                    item.name = pin.label
                    item.openInMaps()
                } label: {
                    Label("Directions in Maps", systemImage: "arrow.triangle.turn.up.right.circle.fill")
                        .font(Theme.sans(15, .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Capsule().fill(Theme.green))
                }
                .buttonStyle(.pressable)
            }
        }
    }
}

/// The place pill on a photo, tappable when there is somewhere to show.
struct TappablePlacePill: View {
    let label: String
    var latitude: Double? = nil
    var longitude: Double? = nil
    var precise: Bool = false
    var note: String? = nil
    @Environment(ModalHost.self) private var modalHost

    var body: some View {
        if let latitude, let longitude {
            // A high-priority tap, not a Button: the pill sits on a photo
            // whose own tap (open the viewer / step the story) would
            // otherwise win.
            PlacePill(label: label, showsChevron: true)
                .contentShape(Capsule())
                .highPriorityGesture(TapGesture().onEnded {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    modalHost.present {
                        PlaceMapCard(label: label, latitude: latitude, longitude: longitude,
                                     precise: precise, note: note)
                    }
                })
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Shows it on a map")
        } else {
            PlacePill(label: label)
        }
    }
}
