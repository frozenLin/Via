import AppKit
import SceneKit
import simd

/// The renderer only receives checked vertex and index buffers, never an asset URL or external materials.
@MainActor
final class ViaGeometryView: SCNView {
    private let object = SCNNode()
    private let camera = SCNCamera()
    private var pitch: Float = 0.53
    private var yaw: Float = -0.56
    private var scale: Double = 1

    init(geometry: ViaGeometry) {
        super.init(frame:.zero, options:nil)
        let scene = SCNScene()
        let eye = SCNNode()
        eye.camera = camera
        eye.position = SCNVector3(0,0,6)
        camera.usesOrthographicProjection = true
        scene.rootNode.addChildNode(eye)
        object.geometry = Self.surface(geometry)
        scene.rootNode.addChildNode(object)
        self.scene = scene
        pointOfView = eye
        if !geometry.isCloud {
            // Keep edges readable when a model rotates away from the key light.
            let fill = SCNLight()
            fill.type = .ambient
            fill.intensity = 340
            eye.light = fill
            let key = SCNNode()
            key.light = SCNLight()
            key.light?.type = .directional
            key.light?.intensity = 810
            key.eulerAngles = SCNVector3(-0.6, -0.45, 0)
            scene.rootNode.addChildNode(key)
        }
        antialiasingMode = .multisampling4X
        rendersContinuously = false
        backgroundColor = NSColor.windowBackgroundColor
        toolTip = L10n.via("Drag to rotate · Scroll or pinch to zoom · Double-click to reset", "拖动旋转 · 滚动或捏合缩放 · 双击还原")
        setAccessibilityLabel(geometry.isCloud ? L10n.via("3D point cloud", "三维点云") : L10n.via("3D mesh", "三维网格"))
        updateCamera()
    }

    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }

    private static func surface(_ mesh: ViaGeometry) -> SCNGeometry {
        typealias Point = ViaGeometry.Point
        func source(_ values:[Point], semantic:SCNGeometrySource.Semantic) -> SCNGeometrySource {
            SCNGeometrySource(data:values.withUnsafeBytes { Data($0) }, semantic:semantic, vectorCount:values.count,
                              usesFloatComponents:true, componentsPerVector:3, bytesPerComponent:4,
                              dataOffset:0, dataStride:MemoryLayout<Point>.stride)
        }
        var sources = [source(mesh.vertices,semantic:.vertex)]
        let element: SCNGeometryElement
        let material = SCNMaterial()
        if mesh.isCloud {
            let colors = mesh.vertices.map { p in
                let t = p.z*0.5+0.5
                return Point(0.16+0.73*t,0.54+0.37*t,1-0.47*t)
            }
            sources.append(source(colors, semantic:.color))
            element = SCNGeometryElement(indices:Array(0..<UInt32(mesh.vertices.count)),primitiveType:.point)
            let radius: CGFloat = mesh.vertices.count < 100 ? 7 : mesh.vertices.count < 10000 ? 3 : 1.5
            element.pointSize = 0.02
            element.minimumPointScreenSpaceRadius = radius
            element.maximumPointScreenSpaceRadius = radius*2
            material.lightingModel = .constant
            material.diffuse.contents = NSColor.white
        } else {
            var normals = Array(repeating:Point.zero,count:mesh.vertices.count)
            for i in stride(from:0,to:mesh.indices.count,by:3) {
                let a = Int(mesh.indices[i]), b = Int(mesh.indices[i+1]), c = Int(mesh.indices[i+2])
                let n = simd_cross(mesh.vertices[b]-mesh.vertices[a],mesh.vertices[c]-mesh.vertices[a])
                normals[a] += n
                normals[b] += n
                normals[c] += n
            }
            sources.append(source(normals.map { simd_length_squared($0)>1e-20 ? simd_normalize($0) : Point(0,0,1) },semantic:.normal))
            element = SCNGeometryElement(indices:mesh.indices,primitiveType:.triangles)
            material.diffuse.contents = NSColor(srgbRed:0.46,green:0.73,blue:0.92,alpha:1)
            material.isDoubleSided = true
            material.lightingModel = .lambert
        }
        let result = SCNGeometry(sources:sources,elements:[element])
        result.materials = [material]
        return result
    }

    override func layout() { super.layout(); updateCamera() }
    private func updateCamera() {
        let vertical = max(1,bounds.height/max(1,bounds.width))
        camera.orthographicScale = 1.72 * vertical / scale
        let zUp = simd_quatf(angle:-.pi/2, axis:[1,0,0])
        object.simdOrientation = simd_quatf(angle:pitch,axis:[1,0,0]) * simd_quatf(angle:yaw,axis:[0,1,0]) * zUp
        needsDisplay = true
    }

    func setScale(_ value: Double) { scale = min(32,max(0.12,value)); updateCamera() }
    override func mouseDown(with event:NSEvent) {
        window?.makeFirstResponder(self)
        if event.clickCount == 2 { pitch = 0.53; yaw = -0.56; setScale(1) }
    }
    override func mouseDragged(with event:NSEvent) {
        pitch += Float(event.deltaY)*0.009
        yaw += Float(event.deltaX)*0.009
        updateCamera()
    }
    override func scrollWheel(with event:NSEvent) {
        guard event.momentumPhase.isEmpty else { return }
        let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.002 : 0.055)
        setScale(scale * exp(min(0.18, max(-0.18, delta))))
    }
    override func magnify(with event:NSEvent) { setScale(scale * (1+event.magnification)) }
}
