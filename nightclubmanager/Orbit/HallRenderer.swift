import Combine
@preconcurrency import SceneKit
import SwiftUI

/// The decoder hands off one immutable template. Only the main actor makes clones.
nonisolated struct HallAsset: @unchecked Sendable {
    let root: SCNNode

    @concurrent static func load(_ url: URL) async throws -> HallAsset {
        let scene = try SCNScene(url: url, options: [.convertToYUp: true])
        return HallAsset(root: scene.rootNode)
    }
}

final class HallLibrary: ObservableObject {
    static let shared = HallLibrary()
    @Published private(set) var asset: HallAsset?
    @Published private(set) var failed = false
    private var loading: Task<Void, Never>?

    func prepare() async {
        guard asset == nil else { return }
        // The launch task and the first viewport can request the same model.
        // Both must wait until the validated template has been published.
        if let loading { return await loading.value }
        let task = Task { @MainActor in
            defer { loading = nil }
            failed = false
            do {
                guard let url = Bundle.main.url(forResource: "SolarHall", withExtension: "usdz") else {
                    throw CocoaError(.fileNoSuchFile)
                }
                let model = try await HallAsset.load(url)
                let required = HallArea.allCases.flatMap(\.nodes) + ["Guest", "GuestFar", "Building"]
                guard required.allSatisfy({ model.root.childNode(withName: $0, recursively: true) != nil }) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                asset = model
            } catch { failed = true }
        }
        loading = task
        await task.value
    }
}

/// A host owns its camera, selection and cloned materials. The USD vertices
/// and image resources are shared even when an editor covers the night desk.
final class HallRenderer: SCNView, UIGestureRecognizerDelegate {
    private let eye = SCNNode()
    private var parts: [String: SCNNode] = [:]
    private var guests: [SCNNode] = []
    private var audience: [ObjectIdentifier: HallArea] = [:]
    private var previousState: HallState?
    private var yaw = HallStyle.idleYaw
    private var zoom: CGFloat = 1
    private var startYaw: Float = 0
    private var startZoom: CGFloat = 1
    private var motion = false
    private var lastBounds = CGSize.zero
    private var lastReset = 0
    private(set) var selection: HallArea?
    var onSelect: ((HallArea) -> Void)?

    init(asset: HallAsset) {
        super.init(frame: .zero, options: nil)
        let model = SCNScene()
        let club = asset.root.clone()
        model.rootNode.addChildNode(club)
        let names = HallArea.allCases.flatMap(\.nodes) + ["Guest", "GuestFar", "Building"]
        for name in names {
            guard let part = club.childNode(withName: name, recursively: true) else { continue }
            parts[name] = part
            part.enumerateChildNodes { child, _ in
                guard let geometry = child.geometry?.copy() as? SCNGeometry else { return }
                geometry.materials = geometry.materials.compactMap { original in
                    guard let m = original.copy() as? SCNMaterial else { return nil }
                    m.lightingModel = .lambert
                    m.isDoubleSided = true
                    if m.name == "RTSolar" {
                        m.lightingModel = .constant
                        m.diffuse.contents = UIImage(named: "SolarWall")
                        m.emission.contents = UIColor.black
                    }
                    return m
                }
                child.geometry = geometry
            }
        }
        parts["Guest"]?.isHidden = true
        parts["GuestFar"]?.isHidden = true
        scene = model
        eye.camera = SCNCamera()
        eye.camera?.usesOrthographicProjection = true
        eye.camera?.zNear = 0.1
        eye.camera?.zFar = 90
        model.rootNode.addChildNode(eye)
        pointOfView = eye
        backgroundColor = .clear
        isOpaque = false
        preferredFramesPerSecond = HallStyle.targetFPS
        antialiasingMode = .multisampling2X
        addLight(.ambient, color: HallStyle.fillLight, intensity: 810)
        addLight(.directional, color: HallStyle.keyLight, intensity: 940)
        let turn = UIPanGestureRecognizer(target: self, action: #selector(orbit(_:)))
        turn.maximumNumberOfTouches = 1
        turn.delegate = self
        addGestureRecognizer(turn)
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:))))
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(selectPart(_:))))
    }

    required init?(coder: NSCoder) { nil }

    private func addLight(_ kind: SCNLight.LightType, color: UIColor, intensity: CGFloat) {
        let lamp = SCNNode()
        lamp.light = SCNLight()
        lamp.light?.type = kind
        lamp.light?.color = color
        lamp.light?.intensity = intensity
        lamp.simdPosition = [-6, 11, 6]
        lamp.look(at: SCNVector3Zero)
        scene?.rootNode.addChildNode(lamp)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != lastBounds else { return }
        lastBounds = bounds.size
        frameSelection()
    }

    func apply(_ state: HallState, focus: HallArea?, reset: Int, animate: Bool, active: Bool) {
        let didFocus = selection != focus || lastReset != reset
        let didChange = previousState != state
        let moving = animate && active
        if didFocus {
            selection = focus
            lastReset = reset
            yaw = focus == .bar ? 0.73 : HallStyle.idleYaw
            zoom = 1
            frameSelection(animated: moving && previousState != nil)
        }
        if didFocus || state.plan != previousState?.plan {
            dress(state)
        }
        if didChange || didFocus { placeGuests(state) }
        if motion != moving || didChange || didFocus {
            motion = moving
            updateMotion(state)
        }
        previousState = state
        isPlaying = moving
        scene?.isPaused = !active
    }

    private func dress(_ state: HallState) {
        let accent = HallStyle.gel(state.plan.lighting)
        for area in HallArea.allCases {
            let open = area.zone.map { state.plan.zones.contains($0) } ?? true
            for name in area.nodes {
                guard let part = parts[name] else { continue }
                if area == .floor && name != "Floor" { part.isHidden = state.floor != name }
                part.opacity = open ? 1 : (area == selection ? 0.58 : 0.24)
                let selected = area == selection
                part.enumerateChildNodes { child, _ in
                    for m in child.geometry?.materials ?? [] {
                        switch m.name {
                        case "RTBeam":
                            m.diffuse.contents = accent
                            m.emission.contents = accent
                        case "RTSolar", "RTLight", "RTRose", "RTVolt", "RTLaser", "RTIce": break
                        default:
                            m.emission.contents = selected ? HallStyle.glow : UIColor.black
                        }
                    }
                }
            }
        }
    }

    private func placeGuests(_ state: HallState) {
        let count = state.occupants + state.waiting
        let template = selection == nil && count > 23 ? "GuestFar" : "Guest"
        if guests.first?.name != template || guests.count != count {
            guests.forEach { $0.removeFromParentNode() }
            guests.removeAll(keepingCapacity: true)
            audience.removeAll(keepingCapacity: true)
            guard let source = parts[template] else { return }
            for _ in 0..<count {
                let guest = source.clone()
                guest.isHidden = false
                guest.simdOrientation = source.simdWorldOrientation
                scene?.rootNode.addChildNode(guest)
                guests.append(guest)
            }
        }
        for (i, guest) in guests.enumerated() {
            let spot = state.position(i)
            audience[ObjectIdentifier(guest)] = spot.area
            guest.simdPosition = spot.point
            guest.simdScale = SIMD3(repeating: 0.82 + Float(i % 5) * 0.044)
            let angle = spot.area == .bar ? -Float.pi / 2 : Float.pi + sin(Float(i)) * 0.57
            if let source = parts[template] {
                guest.simdOrientation = simd_quatf(angle: angle, axis: [0,1,0]) * source.simdWorldOrientation
            }
        }
    }

    private func updateMotion(_ state: HallState) {
        let animated = guests + [parts["Performer"]].compactMap { $0 }
        for (index, node) in animated.enumerated() {
            node.removeAction(forKey: "beat")
            let isDJ = node === parts["Performer"]
            if isDJ { node.position.z = 0.91 }
            else {
                // Restart each beat at its ground level, even after an interrupted rise.
                let spot = state.position(index)
                node.simdPosition = spot.point
                guard spot.area == .floor else { continue }
            }
            guard motion else { continue }
            let delta = isDJ ? SCNVector3(0,0,0.095) : SCNVector3(0,0.085,0)
            let rise = SCNAction.move(by: delta, duration: 0.23 + Double(index % 4) * 0.018)
            rise.timingMode = .easeInEaseOut
            node.runAction(.repeatForever(.sequence([rise, rise.reversed()])), forKey: "beat")
        }
    }

    private func frameSelection(animated: Bool = false) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let target = selection?.framing.target ?? SIMD3(0, 1.48, 0)
        let width = selection?.framing.width ?? 24.2
        let aspect = Double(bounds.width / bounds.height)
        let height = max(selection == nil ? 15.4 : 7.7, width / aspect)
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? HallStyle.cameraDuration : 0
        // SceneKit uses half of the vertical span for an orthographic camera.
        eye.camera?.orthographicScale = height / (2 * zoom)
        eye.simdPosition = target + SIMD3(sin(yaw) * 27, selection == .stage ? 10 : 21, cos(yaw) * 27)
        eye.simdLook(at: target)
        SCNTransaction.commit()
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        let v = pan.velocity(in: self)
        return abs(v.x) > abs(v.y)
    }

    @objc private func orbit(_ gesture: UIPanGestureRecognizer) {
        if gesture.state == .began { startYaw = yaw }
        let progress = gesture.translation(in: self).x / max(1, bounds.width)
        yaw = startYaw - Float(progress) * .pi
        frameSelection()
    }

    @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
        if gesture.state == .began { startZoom = zoom }
        zoom = min(HallStyle.maxZoom, max(HallStyle.minZoom, startZoom * gesture.scale))
        frameSelection()
    }

    func area(at point: CGPoint) -> HallArea? {
        for hit in hitTest(point, options: [.ignoreHiddenNodes: true, .backFaceCulling: false]) {
            var next: SCNNode? = hit.node
            while let node = next {
                if let area = audience[ObjectIdentifier(node)] { return area }
                if let name = node.name, let area = HallArea.resolve(name) { return area }
                next = node.parent
            }
        }
        return nil
    }

    @objc private func selectPart(_ gesture: UITapGestureRecognizer) {
        if let area = area(at: gesture.location(in: self)) { onSelect?(area) }
    }

    func detach() {
        stop(nil)
        isPlaying = false
        onSelect = nil
        scene?.isPaused = true
        scene?.rootNode.enumerateChildNodes { node, _ in node.removeAllActions() }
        gestureRecognizers = nil
        guests.removeAll()
        parts.removeAll()
        audience.removeAll()
        scene = nil
        pointOfView = nil
    }
}
