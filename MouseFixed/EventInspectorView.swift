#if DEBUG
import SwiftUI

/// One event as the tap saw it, copied out so it can leave the tap thread.
struct EventSample: Sendable {
    let type: CGEventType
    let button: Int64
    let isContinuous: Bool
    let lines: SIMD2<Int64>
    let fixedPoint: SIMD2<Double>
    let pixels: SIMD2<Int64>
    let scrollPhase: Int64
    let momentumPhase: Int64

    /// Vertical is axis 1, horizontal is axis 2.
    init(type: CGEventType, event: CGEvent) {
        self.type = type
        button = event.getIntegerValueField(.mouseEventButtonNumber)
        isContinuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        lines = SIMD2(
            event.getIntegerValueField(.scrollWheelEventDeltaAxis1),
            event.getIntegerValueField(.scrollWheelEventDeltaAxis2))
        fixedPoint = SIMD2(
            event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1),
            event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2))
        pixels = SIMD2(
            event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1),
            event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
        scrollPhase = event.getIntegerValueField(.scrollWheelEventScrollPhase)
        momentumPhase = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
    }

    var name: String {
        switch type {
        case .scrollWheel: "Scroll"
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: "Button \(button) down"
        case .leftMouseUp, .rightMouseUp, .otherMouseUp: "Button \(button) up"
        default: "Button \(button) drag"
        }
    }

    var isDrag: Bool {
        [.leftMouseDragged, .rightMouseDragged, .otherMouseDragged].contains(type)
    }

    var details: String {
        guard type == .scrollWheel else { return "" }
        return """
            lines \(lines.x),\(lines.y)  fixed \(fixedPoint.x.formatted()),\(fixedPoint.y.formatted())  \
            pixels \(pixels.x),\(pixels.y)  isContinuous \(isContinuous ? 1 : 0)  \
            phase \(scrollPhase)  momentum \(momentumPhase)
            """
    }
}

@MainActor
@Observable
final class EventLog {
    struct Row: Identifiable {
        let id: Int
        let sample: EventSample
        var count = 1

        var text: String {
            "\(sample.name)\(count > 1 ? " x\(count)" : "")  \(sample.details)"
        }
    }

    private(set) var rows: [Row] = []
    private var nextID = 0

    func append(_ sample: EventSample) {
        // A drag sends hundreds of events a second, so keep one row per drag.
        if sample.isDrag, let last = rows.last, last.sample.type == sample.type, last.sample.button == sample.button {
            rows[rows.count - 1].count += 1
            return
        }
        rows.append(Row(id: nextID, sample: sample))
        nextID += 1
        if rows.count > 500 {
            rows.removeFirst(100)
        }
    }

    func clear() {
        rows = []
    }
}

struct EventInspectorView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Toggle("Enabled", isOn: $model.isEnabled)
                Text(model.status.message)
                Text("Debug builds stop after 60 seconds.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(
                        model.eventLog.rows.map(\.text).joined(separator: "\n"), forType: .string)
                }
                Button("Clear") { model.eventLog.clear() }
            }
            .padding()

            Divider()

            List(model.eventLog.rows.reversed()) { row in
                Text(row.text)
                    .monospaced()
                    .textSelection(.enabled)
            }
        }
        .frame(minWidth: 760, minHeight: 360)
    }
}
#endif
