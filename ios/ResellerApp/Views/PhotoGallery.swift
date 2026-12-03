import SwiftUI

/// Fotos in der Detailansicht: seitlich wischen, antippen öffnet das Vollbild.
struct PhotoPager: View {
    let urls: [URL?]
    @Binding var selection: Int
    var onOpen: () -> Void

    var body: some View {
        TabView(selection: $selection) {
            ForEach(urls.indices, id: \.self) { index in
                PhotoView(url: urls[index], maxPixel: 1400, contentMode: .fit)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onOpen)
                    .accessibilityLabel("Foto \(index + 1) von \(urls.count)")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Öffnet das Foto im Vollbild")
                    .tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: urls.count > 1 ? .always : .never))
        .indexViewStyle(.page(backgroundDisplayMode: .always))
    }
}

/// Vollbild: wischen zum nächsten Foto, mit zwei Fingern oder Doppeltippen zoomen.
struct PhotoViewer: View {
    let urls: [URL?]
    @State var selection: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            TabView(selection: $selection) {
                ForEach(urls.indices, id: \.self) { index in
                    ZoomablePhoto(url: urls[index]).tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: urls.count > 1 ? .always : .never))
            .ignoresSafeArea()

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(12)
                    .background(.black.opacity(0.5), in: Circle())
            }
            .padding()
            .accessibilityLabel("Schließen")
        }
        .statusBarHidden()
    }
}

/// Ein Foto, das sich zoomen und im gezoomten Zustand verschieben lässt. Ungezoomt bleibt das Wischen zum
/// nächsten Foto frei.
private struct ZoomablePhoto: View {
    let url: URL?

    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var drag: CGSize = .zero

    private let maxScale: CGFloat = 5

    var body: some View {
        PhotoView(url: url, maxPixel: 2400, contentMode: .fit)
            .scaleEffect(scale * pinch)
            .offset(x: offset.width + drag.width, y: offset.height + drag.height)
            .contentShape(Rectangle())
            .gesture(
                MagnifyGesture()
                    .updating($pinch) { value, state, _ in state = value.magnification }
                    .onEnded { value in
                        scale = min(max(scale * value.magnification, 1), maxScale)
                        if scale == 1 { offset = .zero }
                    }
            )
            .simultaneousGesture(
                DragGesture()
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        offset.width += value.translation.width
                        offset.height += value.translation.height
                    },
                including: scale > 1 ? .all : .subviews
            )
            .onTapGesture(count: 2) {
                withAnimation(.spring(duration: 0.3)) {
                    if scale > 1 {
                        scale = 1
                        offset = .zero
                    } else {
                        scale = 2.5
                    }
                }
            }
            .accessibilityAddTraits(.isImage)
            .accessibilityHint("Doppeltippen zum Zoomen")
    }
}
