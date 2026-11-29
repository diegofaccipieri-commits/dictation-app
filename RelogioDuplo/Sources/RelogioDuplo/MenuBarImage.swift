import AppKit
import RelogioDuploCore

/// Texto da barra em "negativo": uma placa preenchida por trecho (data, cada cidade, contagem),
/// com o texto vazado.
enum MenuBarImage {
    private static let height: CGFloat = 18
    private static let padding: CGFloat = 5
    private static let gap: CGFloat = 3

    private struct Plate {
        let cutout = NSMutableAttributedString()   // o que é vazado da placa
        let overlay = NSMutableAttributedString()  // o que é escrito em vermelho por cima
        var isEmpty: Bool { cutout.length == 0 }
    }

    /// Sem trecho vermelho, a imagem é template: o sistema pinta as placas de branco na barra escura
    /// e de preto na clara. Com o domingo em vermelho a imagem precisa de cor própria, então as
    /// placas são pintadas aqui, conforme `darkBar`, e o domingo é escrito em vermelho sobre elas.
    static func make(pieces: [MenuBarText.Piece], darkBar: Bool) -> NSImage {
        let mainFont = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
        let smallFont = NSFont.systemFont(ofSize: 9, weight: .bold)
        var plates = [Plate()]
        var hasAlert = false

        // As duas camadas têm o mesmo texto e as mesmas fontes, então as letras caem no mesmo lugar.
        func add(_ text: String, _ font: NSFont, isAlert: Bool) {
            guard !text.isEmpty, let plate = plates.last else { return }
            plate.cutout.append(NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: isAlert ? NSColor.clear : NSColor.black,
            ]))
            plate.overlay.append(NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: isAlert ? NSColor.systemRed : NSColor.clear,
            ]))
        }

        for piece in pieces {
            switch piece {
            case .small(let text): add(text, smallFont, isAlert: false)
            case .alert(let text):
                hasAlert = true
                add(text, mainFont, isAlert: true)
            case .main(let text):
                // Cada separador do texto corrido abre uma placa nova.
                let parts = text.components(separatedBy: MenuBarText.separator)
                    .flatMap { $0.components(separatedBy: MenuBarText.extraSeparator) }
                for (index, part) in parts.enumerated() {
                    if index > 0 { plates.append(Plate()) }
                    add(part, mainFont, isAlert: false)
                }
            }
        }
        plates.removeAll(where: \.isEmpty)

        let sizes = plates.map { $0.cutout.size() }
        let widths = sizes.map { ceil($0.width) + padding * 2 }
        let total = widths.reduce(0, +) + gap * CGFloat(max(0, plates.count - 1))
        let fill: NSColor = hasAlert ? (darkBar ? .white : .black) : .black

        let image = NSImage(size: NSSize(width: max(total, 1), height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for (index, plate) in plates.enumerated() {
                let rect = NSRect(x: x, y: 0, width: widths[index], height: height)
                let origin = NSPoint(
                    x: rect.minX + (rect.width - sizes[index].width) / 2, y: (height - sizes[index].height) / 2)
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                fill.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 4.5, yRadius: 4.5).fill()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                plate.cutout.draw(at: origin)
                if hasAlert {
                    NSGraphicsContext.current?.compositingOperation = .sourceOver
                    plate.overlay.draw(at: origin)
                }
                x += widths[index] + gap
            }
            return true
        }
        image.isTemplate = !hasAlert
        return image
    }
}
