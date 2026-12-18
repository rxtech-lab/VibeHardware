#if !os(visionOS)
import SwiftUI
import RealityKit
import VibeHardwareCore

/// An opt-in sink for a Mac call. The token changes whenever sharing restarts.
/// Capture only RealityKit's rendered scene, excluding all window chrome and overlays.
public struct ViewportFeed {
    fileprivate let token: UUID
    fileprivate let revision: UInt64
    fileprivate let byteLimit: Int
    fileprivate let receive: @MainActor (Data?, String, Bool) -> Void

    public init(token: UUID, revision: UInt64, byteLimit: Int,
                receive: @escaping @MainActor (Data?, String, Bool) -> Void) {
        self.token = token
        self.revision = revision
        self.byteLimit = byteLimit
        self.receive = receive
    }
}

@MainActor
public struct HardwareViewport {
    let project: HardwareProject
    let state: HardwareState
    @Binding var selection: String?
    let separation: Float
    let showLid: Bool
    let operate: Bool
    let resetCamera: Int
    let visiblePartIDs: Set<String>?
    let feed: ViewportFeed?
    let onShowDetails: ((String) -> Void)?
    let onControl: (String, Bool) -> Void
    @Environment(\.colorScheme) private var colorScheme

    public init(project: HardwareProject, state: HardwareState, selection: Binding<String?>,
                separation: Float, showLid: Bool, operate: Bool = true, resetCamera: Int = 0,
                visiblePartIDs: Set<String>? = nil,
                feed: ViewportFeed? = nil, onShowDetails: ((String) -> Void)? = nil,
                onButton: @escaping (Bool) -> Void = { _ in },
                onControl: ((String, Bool) -> Void)? = nil) {
        self.project = project
        self.state = state
        self._selection = selection
        self.separation = separation
        self.showLid = showLid
        self.operate = operate
        self.resetCamera = resetCamera
        self.visiblePartIDs = visiblePartIDs
        self.feed = feed
        self.onShowDetails = onShowDetails
        self.onControl = onControl ?? { id, down in if id == "button" { onButton(down) } }
    }

    private func update(_ view: ARView) {
        (view as? StudioView)?.present(self, dark: colorScheme == .dark)
    }
}

#if os(macOS)
extension HardwareViewport: NSViewRepresentable {
    public func makeNSView(context: Context) -> ARView {
        let view = StudioView(frame: .zero)
        view.setup()
        return view
    }
    public func updateNSView(_ nsView: ARView, context: Context) { update(nsView) }
    public static func dismantleNSView(_ nsView: ARView, coordinator: ()) {
        (nsView as? StudioView)?.stopSampling()
        (nsView as? StudioView)?.cancel()
    }
}
#else
extension HardwareViewport: UIViewRepresentable {
    public func makeUIView(context: Context) -> ARView {
        let view = StudioView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.setup()
        return view
    }
    public func updateUIView(_ uiView: ARView, context: Context) { update(uiView) }
    public static func dismantleUIView(_ uiView: ARView, coordinator: ()) {
        (uiView as? StudioView)?.cancel()
    }
}
#endif

@MainActor
final class StudioView: ARView {
    let circuit = CircuitScene()
    private let camera = PerspectiveCamera()
    private let key = DirectionalLight()
    private let floorPlate = ModelEntity()
    private let grid = ModelEntity()
    private var isDark: Bool?
    private var viewport: HardwareViewport?
    private var yaw: Float = -0.32
    private var elevation: Float = 0.85
    private var zoom: Float = 1
    private var lastPoint: CGPoint?
    private var dragged = false
    private var pressing: String?
    #if os(macOS)
    private var focusID: String?
    private var samplingTask: Task<Void, Never>?
    private var sampling = false
    private var dirty = true
    private var sampledSelection: String?
    private var lastCapture: ContinuousClock.Instant?
    #endif

    func setup() {
        let anchor = AnchorEntity(world: .zero)
        anchor.addChild(circuit.root)
        camera.camera = .init(near: 0.001, far: 5, fieldOfViewInDegrees: 31, fieldOfViewOrientation: .vertical)
        anchor.addChild(camera)
        key.look(at: .zero, from: [-0.14,0.21,-0.12], relativeTo: nil)
        key.light.intensity = 2_100
        key.shadow = .init(shadowProjection: .fixed(zNear: 0.01, zFar: 0.6, orthographicScale: 0.18), depthBias: 1)
        anchor.addChild(key)
        floorPlate.model = ModelComponent(mesh: .generatePlane(width: 1.6, depth: 1.6), materials: [])
        var lines = HardwareMesh()
        for i in -50...50 {
            let p = Float(i) * 10
            lines.append(.box([1_000,0.02,0.075]), at: [0,0,p])
            lines.append(.box([0.075,0.02,1_000]), at: [p,0,0])
        }
        if let gridMesh = try? lines.resource(named: "10 mm grid") {
            grid.model = ModelComponent(mesh: gridMesh, materials: [])
        }
        anchor.addChild(floorPlate)
        anchor.addChild(grid)
        scene.addAnchor(anchor)
        #if os(macOS)
        setAccessibilityIdentifier("hardwareViewport")
        setAccessibilityLabel("Pico 3D workspace")
        #else
        let contact = UILongPressGestureRecognizer(target: self, action: #selector(press))
        contact.minimumPressDuration = 0
        contact.numberOfTouchesRequired = 1
        contact.delegate = gestureCombiner
        addGestureRecognizer(contact)
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch)))
        NotificationCenter.default.addObserver(self, selector: #selector(cancel),
                                               name: UIApplication.willResignActiveNotification, object: nil)
        #endif
    }

    func present(_ value: HardwareViewport, dark: Bool) {
        if viewport?.operate == true && !value.operate { cancel() }
        let modeChanged = (viewport?.project.product == nil) != (value.project.product == nil)
        let filterChanged = viewport?.visiblePartIDs != value.visiblePartIDs
        let reset = viewport?.resetCamera != value.resetCamera || modeChanged
        if reset || filterChanged {
            #if os(macOS)
            focusID = nil
            #endif
            zoom = 1
        }
        if reset {
            yaw = -0.32
            elevation = 0.85
        }
        #if os(macOS)
        if viewport?.project.product != value.project.product {
            setAccessibilityLabel(value.project.product?.title ?? "Pico 3D workspace")
        }
        #endif
        if dark != isDark {
            isDark = dark
            let floorColor = PlatformColor(rgb: dark ? 0x262930 : 0xDBE0E6)
            environment.background = .color(floorColor)
            floorPlate.model?.materials = [SimpleMaterial(color: floorColor, roughness: 1, isMetallic: false)]
            grid.model?.materials = [SimpleMaterial(color: PlatformColor(rgb: dark ? 0x444B59 : 0xB2BBC8),
                                                   roughness: 1, isMetallic: false)]
        }
        let designChanged = viewport?.project != value.project
        let cameraChanged = viewport?.separation != value.separation || viewport?.showLid != value.showLid
            || reset || designChanged || filterChanged
        #if os(macOS)
        if viewport?.feed?.token != value.feed?.token {
            stopSampling()
            if value.feed != nil {
                samplingTask = Task { [weak self] in
                    while !Task.isCancelled, self != nil {
                        try? await Task.sleep(for: .milliseconds(600))
                        guard !Task.isCancelled else { return }
                        self?.sample()
                    }
                }
            }
        }
        if designChanged || viewport?.state != value.state ||
            viewport?.feed?.revision != value.feed?.revision { dirty = true }
        #endif
        viewport = value
        circuit.update(project: value.project, state: value.state, selection: value.selection,
                       separation: value.separation, showLid: value.showLid, visiblePartIDs: value.visiblePartIDs)
        if cameraChanged {
            let centre = circuit.framingBounds.map { ($0.min + $0.max) / 2 } ?? .zero
            let span = circuit.framingBounds.map { max(0.05, simd_length($0.max - $0.min) * 1.25) } ?? 0.18
            key.look(at: centre, from: centre + Point3(-0.14,0.21,-0.12) * (span / 0.18), relativeTo: nil)
            key.shadow = .init(shadowProjection: .fixed(zNear: 0.01, zFar: 4 * span, orthographicScale: span),
                               depthBias: 1)
        }
        if cameraChanged { placeCamera() }
    }

    private func placeCamera() {
        guard bounds.width > 0, bounds.height > 0, let viewport else { return }
        let separation = viewport.separation
        // The underside of isolated printable parts needs to be inspectable as well.
        let lowestPitch: Float = circuit.framingBounds == nil ? 0.14 : -1.54
        let pitch = min(1.54, max(lowestPitch, elevation - separation * 0.46))
        floorPlate.isEnabled = pitch > 0
        grid.isEnabled = floorPlate.isEnabled
        let up = Point3(-sin(yaw)*sin(pitch), cos(pitch), -cos(yaw)*sin(pitch))
        let offset = Point3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
        let aspect = Float(bounds.width / bounds.height)
        let slope = tan(31 * Float.pi / 360)
        var centre: Point3
        let distance: Float
        if let box = circuit.framingBounds {
            // Fit both edges of the assembly against each pair of perspective
            // frustum planes. Keep space for the HUD even in exploded view.
            let half = (box.max - box.min) / 2
            func fit(_ axis: Point3, slope: Float) -> (shift: Float, distance: Float) {
                let positive = simd_dot(simd_abs(axis + slope * offset), half)
                let negative = simd_dot(simd_abs(axis - slope * offset), half)
                return ((positive - negative) / 2, (positive + negative) / (2 * slope))
            }
            let right = Point3(cos(yaw), 0, -sin(yaw))
            let horizontal = fit(right, slope: slope * aspect * 0.82)
            let vertical = fit(up, slope: slope * 0.72)
            centre = (box.min + box.max) / 2 + right * horizontal.shift + up * vertical.shift
            distance = max(horizontal.distance, vertical.distance) / zoom
            floorPlate.position.y = box.min.y - 0.0001
        } else {
            let expansion: Float = viewport.showLid ? 0.010 + separation * 0.037 : separation * 0.024
            centre = Point3(0, 0.006 + expansion / 2, 0) - (0.008 - separation * 0.006) * up
            distance = max(0.137 / aspect, 0.098 + expansion) / (2 * slope) / zoom
            floorPlate.position.y = -0.0031 - separation * 0.007
        }
        #if os(macOS)
        dirty = true
        if let focusID, let target = circuit.components[focusID]?.position {
            centre += (target - centre) * min(1, max(0, zoom - 1))
        }
        #endif
        // A user can isolate a sub-millimetre part or scale an assembly metres across.
        camera.camera.near = min(0.001, distance / 20)
        camera.camera.far = max(5, distance * 5)
        camera.look(at: centre, from: centre + distance * offset, relativeTo: nil)
        grid.position.y = floorPlate.position.y + 0.00005
    }

    private func resize(by ratio: Float) {
        zoom = min(3.2,max(0.55,zoom * ratio))
        placeCamera()
    }

    func begin(at point: CGPoint) {
        lastPoint = point
        dragged = false
        if viewport?.operate == true, let id = circuit.controlID(at: point, in: self) {
            pressing = id
            viewport?.selection = id
            viewport?.onControl(id, true)
        }
    }

    func move(to point: CGPoint) {
        guard let last = lastPoint else { return }
        if let pressing {
            if !bounds.contains(point) || circuit.controlID(at: point, in: self) != pressing { cancel() }
            return
        }
        let dx = Float(point.x - last.x), dy = Float(point.y - last.y)
        guard dragged || abs(dx) + abs(dy) >= 3 else { return }
        dragged = true
        lastPoint = point
        yaw -= dx * 0.008
        let bias: Float = circuit.framingBounds == nil ? 0 : (viewport?.separation ?? 0) * 0.46
        let minimum: Float = circuit.framingBounds == nil ? 0.14 : -1.54 + bias
        elevation = max(minimum, min(1.54 + bias, elevation + dy * 0.008))
        placeCamera()
    }

    func end(at point: CGPoint) {
        if lastPoint != nil && pressing == nil && !dragged && bounds.contains(point) {
            viewport?.selection = circuit.pick(at: point, in: self)
        }
        cancel()
    }

    @objc func cancel() {
        lastPoint = nil
        if let id = pressing {
            pressing = nil
            viewport?.onControl(id, false)
        }
    }

    #if os(macOS)
    func stopSampling() {
        samplingTask?.cancel()
        samplingTask = nil
        lastCapture = nil
        dirty = true
    }

    private func sample() {
        guard !sampling, let viewport, let feed = viewport.feed,
              window?.occlusionState.contains(.visible) == true, !isHiddenOrHasHiddenAncestor,
              !bounds.isEmpty else { return }
        // Both the previous and current viewport bind to the same selection.
        // Compare with the value in the last snapshot instead.
        let selection = viewport.selection
        let changed = dirty || selection != sampledSelection
        // Refresh an idle view for inspect_design, without filling the voice
        // conversation with repeated copies of the same frame.
        if !changed, let lastCapture, lastCapture.duration(to: .now) < .seconds(4) { return }
        dirty = false
        sampledSelection = selection
        lastCapture = .now
        sampling = true
        let target = circuit.pick(at: CGPoint(x: bounds.midX, y: bounds.midY), in: self)
        let details = "Zoom \(String(format: "%.1f", zoom))×. Center: \(target ?? "none"). Selected: \(selection ?? "none")."
        snapshot(saveToHDR: false) { [weak self] image in
            Task { @MainActor in
                guard let self else { return }
                defer { self.sampling = false }
                let pixels = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                let data = await Task.detached(priority: .utility) {
                    pixels.flatMap { Self.jpeg($0, limit: feed.byteLimit) }
                }.value
                guard self.samplingTask != nil, self.viewport?.feed?.token == feed.token,
                      self.viewport?.feed?.revision == feed.revision else { return }
                feed.receive(data, details, changed)
            }
        }
    }

    nonisolated private static func jpeg(_ image: CGImage, limit: Int) -> Data? {
        for edge in [768, 512, 320] {
            let ratio = min(1, Double(edge) / Double(max(image.width, image.height)))
            let width = max(1, Int(Double(image.width) * ratio))
            let height = max(1, Int(Double(image.height) * ratio))
            guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                         bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            bitmap.interpolationQuality = .high
            bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            if let scaled = bitmap.makeImage(),
               let data = NSBitmapImageRep(cgImage: scaled).representation(using: .jpeg, properties: [.compressionFactor: 0.66]),
               !data.isEmpty, data.count <= limit { return data }
        }
        return nil
    }

    override func layout() {
        super.layout()
        placeCamera()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(cancel),
                                                   name: NSWindow.didResignKeyNotification, object: window)
        } else { cancel() }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard viewport?.onShowDetails != nil else { return super.menu(for: event) }
        cancel()
        let point = convert(event.locationInWindow, from: nil)
        guard let id = circuit.pick(at: point, in: self) else { return nil }

        let menu = NSMenu()
        let item = menu.addItem(withTitle: "Show Details…", action: #selector(showDetails(_:)), keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)
        item.target = self
        item.representedObject = id
        return menu
    }

    @objc private func showDetails(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        viewport?.onShowDetails?(id)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), viewport?.onShowDetails != nil {
            if let menu = menu(for: event) { NSMenu.popUpContextMenu(menu, with: event, for: self) }
            return
        }
        begin(at: convert(event.locationInWindow, from: nil))
    }
    override func mouseDragged(with event: NSEvent) { move(to: convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) { end(at: convert(event.locationInWindow, from: nil)) }
    override func scrollWheel(with event: NSEvent) {
        let speed: Float = event.hasPreciseScrollingDeltas ? 0.004 : 0.08
        resize(by: exp(Float(event.scrollingDeltaY) * speed), toward: event)
    }
    override func magnify(with event: NSEvent) {
        resize(by: 1 + Float(event.magnification), toward: event)
    }
    private func resize(by ratio: Float, toward event: NSEvent) {
        // Lock the pointed-at part for the whole zoom, even as the camera
        // brings it to the center and other parts move under the pointer.
        if zoom <= 1, zoom * ratio > 1 {
            focusID = circuit.pick(at: convert(event.locationInWindow, from: nil), in: self)
        } else if zoom * ratio <= 1 {
            focusID = nil
        }
        resize(by: ratio)
    }
    #else
    override func layoutSubviews() {
        super.layoutSubviews()
        placeCamera()
    }

    private let gestureCombiner = GestureCombiner()

    @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
        cancel()
        resize(by: Float(gesture.scale))
        gesture.scale = 1
    }
    @objc private func press(_ gesture: UILongPressGestureRecognizer) {
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began: begin(at: point)
        case .changed: move(to: point)
        case .ended: end(at: point)
        default: cancel()
        }
    }
    #endif
}

#if os(iOS)
private final class GestureCombiner: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer is UIPinchGestureRecognizer
    }
}
#endif
#endif
