import AppKit

enum DemoMaterial: CaseIterable {
    case sidebar, toolbar, composer

    var radius: CGFloat {
        switch self {
        case .sidebar: 18
        case .toolbar: 24
        case .composer: 20
        }
    }
}

struct DemoCanvas {
    let size: CGSize
    let scale: CGFloat

    init?(viewport: CGSize) {
        guard viewport.width > 0, viewport.height > 0 else { return nil }
        scale = min(1, viewport.width / 1100, viewport.height / 860)
        size = CGSize(width: viewport.width / scale, height: viewport.height / scale)
    }
}

private final class MaterialCanvas: NSView {
    let material: DemoMaterial
    var state = DemoState()
    var canvas: DemoCanvas?

    init(material: DemoMaterial) {
        self.material = material
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let canvas else { return }
        let design = Design(state, size: canvas.size)
        let rect = design.materialRect(material)
        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext.current?.cgContext {
            context.scaleBy(x: canvas.scale, y: canvas.scale)
            context.translateBy(x: -rect.minX, y: -rect.minY)
            design.drawMaterial(material)
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

final class DemoMaterialHost: NSView {
    private struct Surface {
        let material: DemoMaterial
        let view: NSView
        let painter: MaterialCanvas
        let leading: NSLayoutConstraint
        let top: NSLayoutConstraint
        let width: NSLayoutConstraint
        let height: NSLayoutConstraint
    }

    private var surfaces: [Surface] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let lane = NSView()
        if #available(macOS 26, *) {
            let group = NSGlassEffectContainerView()
            group.spacing = 0
            group.contentView = lane
            fill(with: group)
        } else {
            fill(with: lane)
        }

        for material in DemoMaterial.allCases {
            let painter = MaterialCanvas(material: material)
            let view: NSView
            if #available(macOS 26, *) {
                let glass = NSGlassEffectView()
                glass.style = .regular
                glass.cornerRadius = material.radius
                glass.contentView = painter
                view = glass
            } else {
                let effect = NSVisualEffectView()
                effect.material = material == .sidebar ? .sidebar : .popover
                effect.blendingMode = .withinWindow
                effect.state = .active
                effect.wantsLayer = true
                effect.layer?.cornerRadius = material.radius
                effect.layer?.masksToBounds = true
                effect.fill(with: painter)
                view = effect
            }
            lane.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
            let surface = Surface(material: material, view: view, painter: painter,
                                  leading: view.leadingAnchor.constraint(equalTo: lane.leadingAnchor),
                                  top: view.topAnchor.constraint(equalTo: lane.topAnchor),
                                  width: view.widthAnchor.constraint(equalToConstant: 0),
                                  height: view.heightAnchor.constraint(equalToConstant: 0))
            NSLayoutConstraint.activate([surface.leading, surface.top, surface.width, surface.height])
            surfaces.append(surface)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(state: DemoState, canvas: DemoCanvas) {
        let design = Design(state, size: canvas.size)
        for surface in surfaces {
            let rect = design.materialRect(surface.material)
            surface.leading.constant = rect.minX * canvas.scale
            surface.top.constant = rect.minY * canvas.scale
            surface.width.constant = rect.width * canvas.scale
            surface.height.constant = rect.height * canvas.scale
            surface.view.isHidden = surface.material == .composer && state.page != "chat"
            let radius = surface.material.radius * canvas.scale
            if #available(macOS 26, *), let glass = surface.view as? NSGlassEffectView {
                glass.cornerRadius = radius
            } else {
                surface.view.layer?.cornerRadius = radius
            }
            surface.painter.state = state
            surface.painter.canvas = canvas
            surface.painter.needsDisplay = true
        }
    }

    static func verifyLayout() {
        let sizes = [CGSize(width: 1010, height: 720), CGSize(width: 1440, height: 900),
                     CGSize(width: 1920, height: 1080)]
        for viewport in sizes {
            guard let canvas = DemoCanvas(viewport: viewport) else { preconditionFailure("Invalid test viewport") }
            let host = DemoMaterialHost(frame: CGRect(origin: .zero, size: viewport))
            let state = DemoState(page: "chat")
            host.update(state: state, canvas: canvas)
            host.layoutSubtreeIfNeeded()
            precondition(host.surfaces.count == DemoMaterial.allCases.count)
            for surface in host.surfaces {
                let glass = surface.view
                precondition(!glass.isHidden && glass.bounds.width > 0)
                precondition(surface.painter.bounds.size == glass.bounds.size)
                let logical = Design(state, size: canvas.size).materialRect(surface.material)
                let rect = host.convert(glass.bounds, from: glass)
                precondition(abs(rect.minX - logical.minX * canvas.scale) < 1)
                precondition(abs(rect.minY - (viewport.height - logical.maxY * canvas.scale)) < 1)

                if #available(macOS 26, *) {
                    precondition((glass as? NSGlassEffectView)?.contentView === surface.painter)
                } else {
                    precondition(glass is NSVisualEffectView)
                }
            }
            host.update(state: DemoState(), canvas: canvas)
            precondition(host.surfaces.first { $0.material == .composer }?.view.isHidden == true)
        }
    }
}

extension NSView {
    fileprivate func fill(with view: NSView) {
        addSubview(view)
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }
}
