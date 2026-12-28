import SwiftUI

struct WidgetGuide: View {
    // Freeze the values for a fair side-by-side comparison as the dashboard keeps sampling.
    @State private var snapshot: Reading?
    @State private var disconnected: Bool
    @State private var selected: MediumStyle = .current
    @State private var small = false
    @State private var saveFailed = false
    @Environment(\.dismiss) private var dismiss

    init(reading: Reading?, offline: Bool) {
        _snapshot = State(initialValue: reading)
        _disconnected = State(initialValue: offline && reading != nil)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Widget size", selection: $small) {
                    Text("Medium").tag(false)
                    Text("Small").tag(true)
                }
                .pickerStyle(.segmented).padding(.horizontal, 20).padding(.vertical, 10)
                ScrollView {
                    LazyVStack(spacing: 23) {
                        if small {
                            smallPreview
                        } else {
                            Text("Tap a design to use it on your Home Screen.")
                                .font(.subheadline).foregroundStyle(.secondary)
                            ForEach(MediumStyle.allCases) { style in
                                tile(style)
                            }
                        }
                        instructions
                    }.padding(.horizontal, 16).padding(.vertical, 10)
                }.id(small).accessibilityIdentifier("design-gallery")
            }
            .background(Color(white: 0.055))
            .navigationTitle("Widgets")
            .navigationSubtitle(snapshot == nil ? "Sample readings" : disconnected ? "Last saved snapshot" : "Mac snapshot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
            .alert("Couldn’t save this design", isPresented: $saveFailed) {
                Button("OK", role: .cancel) {}
            } message: { Text("Unlock your iPhone and try again.") }
        }
    }

    private var instructions: some View {
        VStack(alignment: .leading,spacing: 9) {
            Text("Add to Home Screen").font(.headline)
            Text("Touch and hold the Home Screen, then choose Edit → Add Widget. Search for Mac Monitor and pick \(small ? "Small" : "Medium").")
            Text("The clock shows the age of the reading. Tap the arrow for a fresh sample or the widget for live stats. iOS schedules updates. Mac Monitor asks more often after you check and slows down to save power.").foregroundStyle(.secondary)
        }.font(.subheadline).frame(maxWidth: 354, alignment: .leading).padding(.bottom, 26)
    }

    private var smallPreview: some View {
        MonitorFace(reading: snapshot ?? .example, small: true, offline: disconnected) { RefreshSymbol() }
            .padding(16).frame(width: 166,height: 166)
            .background { Face() }.clipShape(.rect(cornerRadius: 29))
            .overlay { RoundedRectangle(cornerRadius: 29).stroke(.white.opacity(0.13), lineWidth: 0.5) }
            .accessibilityElement(children: .ignore).accessibilityLabel("Small widget preview")
    }

    private func tile(_ style: MediumStyle) -> some View {
        let active = selected == style
        let reading = snapshot ?? .example
        return Button {
            guard !active else { return }
            do {
                try style.choose()
                selected = style
            } catch { saveFailed = true }
        } label: {
            VStack(spacing: 8) {
                MediumPreview(style: style, reading: reading, disconnected: disconnected)
                    .overlay {
                        RoundedRectangle(cornerRadius: 29,style: .continuous)
                            .strokeBorder(active ? Color.seafoam : .white.opacity(0.16),lineWidth: active ? 2 : 0.65)
                    }
                HStack(spacing: 7) {
                    Text(style.name).font(.headline)
                    Text(style.focus).font(.subheadline).foregroundStyle(.secondary)
                    Spacer(minLength: 2)
                    Image(systemName: active ? "checkmark.circle.fill" : "circle")
                        .font(.title3).foregroundStyle(active ? Color.seafoam : .white.opacity(0.4))
                }.padding(.horizontal, 6)
            }.frame(maxWidth: 354).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("design-" + style.rawValue)
        .accessibilityLabel("\(style.name), \(style.focus)")
        .accessibilityValue(active ? "Selected" : "Available")
        .accessibilityHint("Apply to Medium widgets")
        .sensoryFeedback(.selection, trigger: active) { _, new in new }
    }
}

struct MediumPreview: View {
    let style: MediumStyle
    let reading: Reading
    let disconnected: Bool
    var body: some View {
        Group {
            if style == .original {
                MonitorFace(reading: reading, small: false, offline: disconnected) { RefreshSymbol() }
            } else {
                MediumFace(style: style, sample: reading, offline: disconnected) { RefreshSymbol() }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity).frame(height: 166)
        .background { WidgetSurface(style: style) }
        .clipShape(.rect(cornerRadius: 29,style:.continuous))
    }
}
