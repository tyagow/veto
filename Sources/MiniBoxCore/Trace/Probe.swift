import SwiftUI

package enum VetoRegion: Hashable, Sendable { case header, left, place, original, footer }

@MainActor
package final class VetoProbeLog {
    package struct Sample: Equatable, Sendable {
        package let frame: CGRect
        package let visible: CGRect
        package let region: VetoRegion
        package let role: VetoTextRole?
        package let points: CGFloat?
        package let source: String?
    }

    package private(set) var samples: [String: Sample] = [:]
    package init() {}

    fileprivate func record(_ frames: [VetoFrameProbe]) {
        let clips = frames.filter(\.isViewport)
        samples.removeAll(keepingCapacity: true)
        var counts: [String: Int] = [:]
        for frame in frames where !frame.isViewport {
            let clip = clips.first { $0.id == frame.viewport }
            let visible = clip.map { frame.rect.intersection($0.rect) } ?? frame.rect
            // A new chart in one proof must not take the identity of a caption in another scroll view.
            let key = "\(frame.viewport ?? String(describing: frame.region)).\(frame.id)"
            counts[key, default: 0] += 1
            samples["\(key).\(counts[key, default: 0])"] = Sample(frame: frame.rect, visible: visible, region: frame.region,
                                                                role: frame.role, points: frame.points, source: frame.source)
        }
    }
}

package extension EnvironmentValues {
    @Entry var vetoProbe: VetoProbeLog? = nil
    @Entry var vetoRegion: VetoRegion = .left
    @Entry var vetoViewport: String? = nil
    @Entry var vetoLayout: VetoSheetLayout? = nil
}

struct VetoFrameProbe: Equatable, Sendable, PreferenceKey {
    let id: String
    let rect: CGRect
    let region: VetoRegion
    let viewport: String?
    let isViewport: Bool
    let role: VetoTextRole?
    let points: CGFloat?
    var source: String? = nil

    static let defaultValue: [Self] = []
    static func reduce(value: inout [Self], nextValue: () -> [Self]) { value += nextValue() }
}

private struct VetoMeasurement: ViewModifier {
    @Environment(\.vetoProbe) var log
    @Environment(\.vetoViewport) var viewport
    let id: String
    let region: VetoRegion
    let isViewport: Bool
    let role: VetoTextRole?
    let points: CGFloat?
    var source: String? = nil

    func body(content: Content) -> some View {
        content.background {
            if log != nil {
                GeometryReader { proxy in
                    Color.clear.preference(key: VetoFrameProbe.self, value: [
                        VetoFrameProbe(id: id, rect: proxy.frame(in: .named("veto.folha")), region: region,
                                       viewport: viewport, isViewport: isViewport, role: role, points: points, source: source)
                    ])
                }
            }
        }
    }
}

package extension View {
    func vetoProbe(_ id: String, region: VetoRegion, role: VetoTextRole? = nil, points: CGFloat? = nil, source: String? = nil) -> some View {
        modifier(VetoMeasurement(id: id, region: region, isViewport: false, role: role, points: points, source: source))
    }

    func vetoScrollViewport(_ id: String, region: VetoRegion) -> some View {
        environment(\.vetoViewport, id)
            .modifier(VetoMeasurement(id: id, region: region, isViewport: true, role: nil, points: nil))
    }

    func vetoMeasurements(_ log: VetoProbeLog?) -> some View {
        coordinateSpace(name: "veto.folha")
            .overlayPreferenceValue(VetoFrameProbe.self) { frames in
                if let log {
                    Color.clear.allowsHitTesting(false).onChange(of: frames, initial: true) { _, values in log.record(values) }
                }
            }
    }
}
