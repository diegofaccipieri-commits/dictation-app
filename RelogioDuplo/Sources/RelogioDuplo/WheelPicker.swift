import AppKit
import SwiftUI

/// Seletor de número em roda, como o do timer do iPhone: gira sem fim (depois do último volta o primeiro).
/// Aceita rolagem do trackpad ou do mouse, arrastar e clique no número de cima ou de baixo.
struct WheelPicker: View {
    @Binding var value: Int
    /// Quantidade de valores: a roda vai de 0 a `count - 1`.
    let count: Int
    let name: String
    /// Posição contínua, em linhas. Não tem limite: o valor é o resto da divisão por `count`.
    @State private var position = 0.0

    static let rowHeight: CGFloat = 22
    static let height: CGFloat = rowHeight * 3

    var body: some View {
        WheelRows(position: position, count: count)
            .frame(width: 34, height: Self.height)
            .clipped()
            .overlay(
                WheelInput(
                    onMove: { position += $0 },
                    onStep: { step in withAnimation(.snappy(duration: 0.18)) { position = position.rounded() + Double(step) } },
                    onRest: { withAnimation(.snappy(duration: 0.2)) { position = position.rounded() } }
                )
            )
            .onAppear { position = Double(value) }
            .onChange(of: position) { value = Self.wrap(Int(position.rounded()), count) }
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityValue("\(value)")
            .accessibilityAdjustableAction { direction in
                position = position.rounded() + (direction == .increment ? 1 : -1)
            }
    }

    static func wrap(_ value: Int, _ count: Int) -> Int {
        ((value % count) + count) % count
    }
}

/// As linhas visíveis. `Animatable` para o encaixe no número ser desenhado quadro a quadro.
private struct WheelRows: View, Animatable {
    var position: Double
    let count: Int

    nonisolated var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        let base = Int(position.rounded())
        let fraction = position - Double(base)
        ZStack {
            ForEach(-2...2, id: \.self) { row in
                let distance = Double(row) - fraction
                Text("\(WheelPicker.wrap(base + row, count))")
                    .font(.system(size: 19))
                    .monospacedDigit()
                    .opacity(max(0, 1 - abs(distance) * 0.62))
                    .scaleEffect(1 - min(abs(distance), 2) * 0.14)
                    .offset(y: distance * WheelPicker.rowHeight)
            }
        }
    }
}

/// Camada invisível que recebe rolagem, arrasto e clique (o SwiftUI não entrega a rolagem).
private struct WheelInput: NSViewRepresentable {
    /// Movimento contínuo, em linhas.
    let onMove: (Double) -> Void
    /// Um passo inteiro (roda de mouse comum ou clique).
    let onStep: (Int) -> Void
    /// O movimento parou: encaixar no número mais próximo.
    let onRest: () -> Void

    func makeNSView(context: Context) -> InputView { InputView() }

    func updateNSView(_ view: InputView, context: Context) {
        view.onMove = onMove
        view.onStep = onStep
        view.onRest = onRest
    }

    final class InputView: NSView {
        var onMove: (Double) -> Void = { _ in }
        var onStep: (Int) -> Void = { _ in }
        var onRest: () -> Void = {}
        private var rest: DispatchWorkItem?
        private var dragged = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func scrollWheel(with event: NSEvent) {
            let delta = event.scrollingDeltaY
            guard delta != 0 else { return }
            if event.hasPreciseScrollingDeltas {
                // Dedos para cima sobem a roda e trazem os números maiores, como no iPhone.
                onMove(-delta / WheelPicker.rowHeight)
                scheduleRest()
            } else {
                onStep(delta > 0 ? -1 : 1)
            }
        }

        override func mouseDown(with event: NSEvent) { dragged = false }

        override func mouseDragged(with event: NSEvent) {
            guard event.deltaY != 0 else { return }
            dragged = true
            onMove(-event.deltaY / WheelPicker.rowHeight)
        }

        override func mouseUp(with event: NSEvent) {
            if dragged { return onRest() }
            // Clique sem arrastar: o número de cima volta um, o de baixo avança um.
            let y = convert(event.locationInWindow, from: nil).y
            let fromTop = isFlipped ? y : bounds.height - y
            if fromTop < bounds.height / 3 { onStep(-1) } else if fromTop > bounds.height * 2 / 3 { onStep(1) }
        }

        /// A rolagem não avisa com segurança quando acaba (inércia, mouses diferentes): encaixa após uma pausa curta.
        private func scheduleRest() {
            rest?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.onRest() }
            rest = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
    }
}
