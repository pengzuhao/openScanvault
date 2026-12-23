import ScanVaultCore
import SwiftUI

/// Interactive 4-corner draggable quadrilateral overlay aligned precisely to an aspect-fit image preview.
struct PerspectiveQuadOverlayView: View {
    let imageSize: CGSize
    @Binding var quad: PerspectiveQuad

    private let handleVisualSize: CGFloat = 28
    private let handleHitSize: CGFloat = 48

    var body: some View {
        GeometryReader { geometry in
            let imageFrame = aspectFitFrame(for: imageSize, in: geometry.size)
            let isValid = quad.isValid
            let strokeColor: Color = isValid ? .accentColor : .red

            ZStack {
                // Dimmed exterior mask highlighting the selected document quadrilateral.
                Path { path in
                    path.addRect(imageFrame)
                    path.addPath(quadPath(in: imageFrame))
                }
                .fill(Color.black.opacity(0.38), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)

                // Polygon outline connecting the 4 corners.
                quadPath(in: imageFrame)
                    .stroke(strokeColor, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                    .allowsHitTesting(false)

                // Subtle edge midpoint tick indicators.
                quadEdgeMidpoints(in: imageFrame)
                    .fill(strokeColor.opacity(0.9))
                    .allowsHitTesting(false)

                // 4 interactive draggable corner handles.
                ForEach(PerspectiveCorner.allCases) { corner in
                    let point = screenPoint(for: quad.point(for: corner), in: imageFrame)
                    cornerHandle(strokeColor: strokeColor)
                        .position(point)
                        .gesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .named("perspectiveCanvas"))
                                .onChanged { value in
                                    guard imageFrame.width > 1, imageFrame.height > 1 else { return }
                                    let nx = (value.location.x - imageFrame.minX) / imageFrame.width
                                    let ny = (value.location.y - imageFrame.minY) / imageFrame.height
                                    quad = quad.updating(corner, to: CGPoint(x: nx, y: ny))
                                }
                        )
                        .accessibilityLabel(accessibilityTitle(for: corner))
                }

                // Floating guidance / validation pill at the top of the canvas.
                VStack {
                    Text(isValid ? "Drag the 4 corners onto the page edges" : "Corners must form a convex quadrilateral")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            Capsule().fill(isValid ? Color.black.opacity(0.65) : Color.red.opacity(0.88))
                        )
                        .foregroundStyle(.white)
                        .padding(.top, 8)
                    Spacer()
                }
                .allowsHitTesting(false)
            }
            .coordinateSpace(name: "perspectiveCanvas")
        }
    }

    private func cornerHandle(strokeColor: Color) -> some View {
        ZStack {
            Circle()
                .fill(Color.clear)
                .frame(width: handleHitSize, height: handleHitSize)
            Circle()
                .fill(Color.white.opacity(0.92))
                .frame(width: handleVisualSize, height: handleVisualSize)
                .overlay(
                    Circle()
                        .stroke(strokeColor, lineWidth: 3)
                )
                .shadow(color: .black.opacity(0.32), radius: 4, y: 1)
            Circle()
                .fill(strokeColor)
                .frame(width: 7, height: 7)
        }
        .contentShape(Circle())
    }

    private func quadPath(in rect: CGRect) -> Path {
        var path = Path()
        let tl = screenPoint(for: quad.topLeft, in: rect)
        let tr = screenPoint(for: quad.topRight, in: rect)
        let br = screenPoint(for: quad.bottomRight, in: rect)
        let bl = screenPoint(for: quad.bottomLeft, in: rect)
        path.move(to: tl)
        path.addLine(to: tr)
        path.addLine(to: br)
        path.addLine(to: bl)
        path.closeSubpath()
        return path
    }

    private func quadEdgeMidpoints(in rect: CGRect) -> Path {
        var path = Path()
        let pts = quad.points.map { screenPoint(for: $0, in: rect) }
        for i in 0..<4 {
            let a = pts[i]
            let b = pts[(i + 1) % 4]
            let mid = CGPoint(x: (a.x + b.x) * 0.5, y: (a.y + b.y) * 0.5)
            path.addEllipse(in: CGRect(x: mid.x - 3, y: mid.y - 3, width: 6, height: 6))
        }
        return path
    }

    private func screenPoint(for normalized: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(
            x: rect.minX + normalized.x * rect.width,
            y: rect.minY + normalized.y * rect.height
        )
    }

    private func aspectFitFrame(for contentSize: CGSize, in containerSize: CGSize) -> CGRect {
        guard contentSize.width > 0, contentSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else {
            return CGRect(origin: .zero, size: containerSize)
        }
        let scale = min(containerSize.width / contentSize.width, containerSize.height / contentSize.height)
        let fittedWidth = contentSize.width * scale
        let fittedHeight = contentSize.height * scale
        let originX = (containerSize.width - fittedWidth) * 0.5
        let originY = (containerSize.height - fittedHeight) * 0.5
        return CGRect(x: originX, y: originY, width: fittedWidth, height: fittedHeight)
    }

    private func accessibilityTitle(for corner: PerspectiveCorner) -> String {
        switch corner {
        case .topLeft: return "Top-left corner handle"
        case .topRight: return "Top-right corner handle"
        case .bottomRight: return "Bottom-right corner handle"
        case .bottomLeft: return "Bottom-left corner handle"
        }
    }
}
