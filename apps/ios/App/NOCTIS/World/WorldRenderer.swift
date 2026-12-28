import Metal
import QuartzCore
import UIKit
import simd

/// Draws the world. The sky is one layer and everything standing in front of it another, so the clock can stand between them.
@MainActor
final class WorldRenderer {
    static let shared = WorldRenderer()

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let sky, lakeOver, rock, rockMirror, body, bodyMirror, glass, glassMirror, rockShadow, bodyShadow: MTLRenderPipelineState
    private let writes, reads: MTLDepthStencilState
    private let noise, speck: MTLTexture
    private let caseVertices, caseIndices: MTLBuffer
    private let caseCount: Int
    private let shadow: MTLTexture
    private var art: MTLTexture?
    private var artWords = ""

    private struct Targets {
        var width = 0, height = 0
        var color, depth: MTLTexture?
        var mirror, mirrorColor, mirrorDepth: MTLTexture?
    }
    private var targets = Targets()
    /// Two frames on their way at most, so a finger is never followed late.
    private let room = DispatchSemaphore(value: 2)

    private static let samples = 4
    private static let shadowSize = 1024

    init?() {
        guard let device = World.shared.ranges.device, let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary(),
              let shell = Self.shell(device), let noise = Self.noise(device), let speck = Self.speck(device, queue) else { return nil }
        self.device = device
        self.queue = queue
        self.noise = noise
        self.speck = speck
        (caseVertices, caseIndices, caseCount) = shell

        func pipeline(_ vertex: String, _ fragment: String?, color: MTLPixelFormat = .bgra8Unorm, depth: MTLPixelFormat = .invalid,
                      samples: Int = 1) throws -> MTLRenderPipelineState {
            let p = MTLRenderPipelineDescriptor()
            p.label = fragment ?? vertex
            p.vertexFunction = library.makeFunction(name: vertex)
            p.fragmentFunction = fragment.flatMap { library.makeFunction(name: $0) }
            p.colorAttachments[0].pixelFormat = color
            p.depthAttachmentPixelFormat = depth
            p.rasterSampleCount = samples
            return try device.makeRenderPipelineState(descriptor: p)
        }
        let many = Self.samples
        do {
            sky = try pipeline("flatVertex", "skyFragment")
            lakeOver = try pipeline("flatVertex", "lakeFragment", depth: .depth32Float, samples: many)
            rock = try pipeline("rockVertex", "rockFragment", depth: .depth32Float, samples: many)
            body = try pipeline("caseVertex", "caseFragment", depth: .depth32Float, samples: many)
            glass = try pipeline("faceVertex", "faceFragment", depth: .depth32Float, samples: many)
            rockMirror = try pipeline("rockVertex", "rockFragment", color: .rgba16Float, depth: .depth32Float, samples: many)
            bodyMirror = try pipeline("caseVertex", "caseFragment", color: .rgba16Float, depth: .depth32Float, samples: many)
            glassMirror = try pipeline("faceVertex", "faceFragment", color: .rgba16Float, depth: .depth32Float, samples: many)
            rockShadow = try pipeline("rockShadow", nil, color: .invalid, depth: .depth32Float)
            bodyShadow = try pipeline("caseShadow", nil, color: .invalid, depth: .depth32Float)
        } catch {
            assertionFailure("The world’s shaders did not build: \(error)")
            return nil
        }

        let depth = MTLDepthStencilDescriptor()
        depth.depthCompareFunction = .less
        depth.isDepthWriteEnabled = true
        let flat = MTLDepthStencilDescriptor()
        flat.depthCompareFunction = .always
        let map = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: Self.shadowSize, height: Self.shadowSize, mipmapped: false)
        map.usage = [.renderTarget, .shaderRead]
        map.storageMode = .private
        guard let writes = device.makeDepthStencilState(descriptor: depth), let reads = device.makeDepthStencilState(descriptor: flat),
              let shadow = device.makeTexture(descriptor: map) else { return nil }
        self.writes = writes
        self.reads = reads
        self.shadow = shadow
    }

    // MARK: - One frame

    /// - Parameter wait: hold on until the picture is on the glass, for a first frame that must not flash.
    /// - Returns: false when nothing was sent to the screen, so a still picture knows to try again.
    @discardableResult
    func draw(_ frame: WorldFrame, sky skyLayer: CAMetalLayer, stage: CAMetalLayer) -> Bool {
        guard stage.drawableSize.width > 1, room.wait(timeout: .now() + .milliseconds(20)) == .success else { return false }
        guard let front = stage.nextDrawable(), let back = skyLayer.nextDrawable(), let buffer = queue.makeCommandBuffer() else {
            room.signal()
            return false
        }
        guard encode(frame, sky: back.texture, stage: front.texture, on: buffer) else {
            room.signal()
            return false
        }
        let room = self.room
        buffer.addCompletedHandler { _ in room.signal() }
        buffer.present(back)
        buffer.present(front)
        buffer.commit()
        return true
    }

    /// Everything one frame draws, into these two pictures.
    private func encode(_ frame: WorldFrame, sky back: MTLTexture, stage front: MTLTexture, on buffer: MTLCommandBuffer) -> Bool {
        prepare(front.width, front.height)
        guard let color = targets.color, let depth = targets.depth, let mirror = targets.mirror,
              let mirrorColor = targets.mirrorColor, let mirrorDepth = targets.mirrorDepth else { return false }
        let page = Double(frame.numbers[12].z)
        func numbers(_ width: Int) -> [SIMD4<Float>] {
            var n = frame.numbers
            n[12].x = Float(Double(width) / page)
            return n
        }

        // Shadows.
        let lampPass = MTLRenderPassDescriptor()
        lampPass.depthAttachment.texture = shadow
        lampPass.depthAttachment.loadAction = .clear
        lampPass.depthAttachment.storeAction = .store
        if let e = buffer.makeRenderCommandEncoder(descriptor: lampPass) {
            e.setDepthStencilState(writes)
            e.setDepthBias(1.5, slopeScale: 2.5, clamp: 0.01)
            set(numbers(Self.shadowSize), at: 0, on: e)
            for item in frame.rocks where item.castsShadow {
                e.setRenderPipelineState(rockShadow)
                e.setVertexBuffer(item.mesh.vertices, offset: 0, index: 1)
                set(item.object.numbers, at: 2, on: e)
                e.drawIndexedPrimitives(type: .triangle, indexCount: item.mesh.coarseCount, indexType: .uint32, indexBuffer: item.mesh.coarse, indexBufferOffset: 0)
            }
            if !frame.hidden {
                e.setRenderPipelineState(bodyShadow)
                e.setVertexBuffer(caseVertices, offset: 0, index: 1)
                set(object(frame.body), at: 2, on: e)
                e.drawIndexedPrimitives(type: .triangle, indexCount: caseCount, indexType: .uint32, indexBuffer: caseIndices, indexBufferOffset: 0)
            }
            e.endEncoding()
        }

        // The world upside down, for the lake.
        if let e = buffer.makeRenderCommandEncoder(descriptor: pass(mirrorColor, mirrorDepth, into: mirror)) {
            set(numbers(mirror.width), at: 0, on: e)
            world(frame, on: e, mirrored: true)
            e.endEncoding()
        }

        // The lake, and everything on it.
        if let e = buffer.makeRenderCommandEncoder(descriptor: pass(color, depth, into: front)) {
            set(numbers(front.width), at: 0, on: e)
            e.setDepthStencilState(reads)
            e.setRenderPipelineState(lakeOver)
            e.setFragmentTexture(mirror, index: 0)
            e.setFragmentTexture(noise, index: 1)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            world(frame, on: e, mirrored: false)
            e.endEncoding()
        }

        // The sky.
        let skyPass = MTLRenderPassDescriptor()
        skyPass.colorAttachments[0].texture = back
        skyPass.colorAttachments[0].loadAction = .dontCare
        skyPass.colorAttachments[0].storeAction = .store
        if let e = buffer.makeRenderCommandEncoder(descriptor: skyPass) {
            set(numbers(back.width), at: 0, on: e)
            e.setRenderPipelineState(sky)
            e.setFragmentTexture(noise, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
        }
        return true
    }

    // MARK: - A picture, for the widgets

    private var pictureTargets = Targets()

    /// Draws a frame away from the screen. The app has to be in front: iOS lets nobody draw from the background.
    func picture(_ frame: WorldFrame, width: Int, height: Int) async -> CGImage? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .shared
        guard let back = device.makeTexture(descriptor: d), let front = device.makeTexture(descriptor: d),
              let buffer = queue.makeCommandBuffer() else { return nil }
        // The screen keeps what it draws into; pictures have their own.
        let live = targets
        targets = pictureTargets
        let drawn = encode(frame, sky: back, stage: front, on: buffer)
        pictureTargets = targets
        targets = live
        guard drawn else { return nil }
        let done = await withCheckedContinuation { (after: CheckedContinuation<Bool, Never>) in
            buffer.addCompletedHandler { after.resume(returning: $0.status == .completed) }
            buffer.commit()
        }
        guard done, let under = Self.image(back, opaque: true), let over = Self.image(front, opaque: false),
              let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: width, height: height)
        c.draw(under, in: all)
        c.draw(over, in: all)
        return c.makeImage()
    }

    /// Lets go of what pictures are drawn into.
    func picturesDone() { pictureTargets = Targets() }

    private static func image(_ texture: MTLTexture, opaque: Bool) -> CGImage? {
        let w = texture.width, h = texture.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        texture.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        guard let data = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        let alpha = opaque ? CGImageAlphaInfo.noneSkipFirst : .premultipliedFirst
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: data,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private func world(_ frame: WorldFrame, on e: MTLRenderCommandEncoder, mirrored: Bool) {
        e.setDepthStencilState(writes)
        set([SIMD4<Float>(mirrored ? 1 : 0, 0, 0, 0)], at: 3, on: e)
        if !frame.hidden {
            e.setRenderPipelineState(mirrored ? bodyMirror : body)
            e.setVertexBuffer(caseVertices, offset: 0, index: 1)
            set(object(frame.body), at: 2, on: e)
            e.setFragmentTexture(speck, index: 0)
            e.setFragmentTexture(shadow, index: 1)
            e.drawIndexedPrimitives(type: .triangle, indexCount: caseCount, indexType: .uint32, indexBuffer: caseIndices, indexBufferOffset: 0)

            e.setRenderPipelineState(mirrored ? glassMirror : glass)
            set(object(frame.glass), at: 2, on: e)
            set(frame.face, at: 1, on: e)
            e.setFragmentTexture(alarmArt(), index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        e.setRenderPipelineState(mirrored ? rockMirror : rock)
        e.setFragmentTexture(noise, index: 0)
        e.setFragmentTexture(shadow, index: 1)
        // Nearest first, so what is hidden is never worked out.
        for item in frame.rocks.reversed() {
            e.setVertexBuffer(item.mesh.vertices, offset: 0, index: 1)
            set(item.object.numbers, at: 2, on: e)
            e.drawIndexedPrimitives(type: .triangle, indexCount: mirrored ? item.mesh.coarseCount : item.mesh.count, indexType: .uint32,
                                    indexBuffer: mirrored ? item.mesh.coarse : item.mesh.indices, indexBufferOffset: 0)
        }
    }

    private func object(_ model: float4x4) -> [SIMD4<Float>] {
        [model.columns.0, model.columns.1, model.columns.2, model.columns.3, SIMD4(repeating: 0), SIMD4(repeating: 0)]
    }

    private func set(_ numbers: [SIMD4<Float>], at index: Int, on e: MTLRenderCommandEncoder) {
        let length = numbers.count * MemoryLayout<SIMD4<Float>>.stride
        // Slot 1 of the vertex side holds the mesh.
        if index != 1 { e.setVertexBytes(numbers, length: length, index: index) }
        e.setFragmentBytes(numbers, length: length, index: index)
    }

    // MARK: - What it draws into

    private func pass(_ color: MTLTexture, _ depth: MTLTexture, into: MTLTexture) -> MTLRenderPassDescriptor {
        let p = MTLRenderPassDescriptor()
        p.colorAttachments[0].texture = color
        p.colorAttachments[0].resolveTexture = into
        p.colorAttachments[0].loadAction = .clear
        p.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        p.colorAttachments[0].storeAction = .multisampleResolve
        p.depthAttachment.texture = depth
        p.depthAttachment.loadAction = .clear
        p.depthAttachment.clearDepth = 1
        p.depthAttachment.storeAction = .dontCare
        return p
    }

    private func prepare(_ width: Int, _ height: Int) {
        guard targets.width != width || targets.height != height else { return }
        func make(_ format: MTLPixelFormat, _ w: Int, _ h: Int, many: Bool) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
            d.usage = many ? .renderTarget : [.renderTarget, .shaderRead]
            d.storageMode = .private
            if many {
                d.textureType = .type2DMultisample
                d.sampleCount = Self.samples
                #if !targetEnvironment(simulator)
                // Never leaves the chip: no memory is spent on it.
                d.storageMode = .memoryless
                #endif
            }
            return device.makeTexture(descriptor: d)
        }
        // The lake never holds a sharp picture, so its mirror is half the size.
        let w = max(1, width / 2), h = max(1, height / 2)
        targets = Targets(width: width, height: height, color: make(.bgra8Unorm, width, height, many: true),
                          depth: make(.depth32Float, width, height, many: true), mirror: make(.rgba16Float, w, h, many: false),
                          mirrorColor: make(.rgba16Float, w, h, many: true), mirrorDepth: make(.depth32Float, w, h, many: true))
    }

    // MARK: - What it draws with

    /// The printed case, from `Resources/Model/noctis-body.bin`.
    private static func shell(_ device: MTLDevice) -> (MTLBuffer, MTLBuffer, Int)? {
        guard let url = Bundle.main.url(forResource: "noctis-body", withExtension: "bin"), let data = try? Data(contentsOf: url),
              let mesh = caseMesh(data),
              let a = device.makeBuffer(bytes: mesh.vertices, length: mesh.vertices.count * 4, options: .storageModeShared),
              let b = device.makeBuffer(bytes: mesh.order, length: mesh.order.count * 4, options: .storageModeShared) else { return nil }
        return (a, b, mesh.order.count)
    }

    /// Reads the case: "NCM1", then vertex count, index count and index size (UInt32), positions (3 Float), normals (3 Int8) with how
    /// open each spot is to the light (UInt8), and the indices. Gives nine numbers a vertex: place, normal, plastic grain, openness.
    nonisolated static func caseMesh(_ data: Data) -> (vertices: [Float], order: [UInt32])? {
        guard data.count > 16, data.prefix(4) == Data("NCM1".utf8) else { return nil }
        return data.withUnsafeBytes { raw -> (vertices: [Float], order: [UInt32])? in
            func u32(_ at: Int) -> Int { Int(raw.loadUnaligned(fromByteOffset: at, as: UInt32.self)) }
            func place(_ at: Int) -> Float { raw.loadUnaligned(fromByteOffset: at, as: Float.self) }
            func small(_ at: Int) -> Float { Float(raw.load(fromByteOffset: at, as: Int8.self)) }
            let count = u32(4), indices = u32(8), size = u32(12)
            guard count > 0, indices > 0, size == 2 || size == 4, data.count == 16 + count * 16 + indices * size else { return nil }
            var v: [Float] = []
            v.reserveCapacity(count * 9)
            for i in 0..<count {
                let at = 16 + i * 12, o = 16 + count * 12 + i * 4
                let x = place(at), y = place(at + 4), z = place(at + 8)
                let n = simd_normalize(SIMD3<Float>(small(o), small(o + 1), small(o + 2)) + 1e-6)
                let a = simd_abs(n)
                let uv: SIMD2<Float> = a.x >= a.y && a.x >= a.z ? SIMD2(z, y) : a.y >= a.z ? SIMD2(x, z) : SIMD2(x, y)
                let open = 0.1 + 0.9 * Float(raw.load(fromByteOffset: o + 3, as: UInt8.self)) / 255
                v.append(contentsOf: [x, y, z, n.x, n.y, n.z, uv.x / 4, uv.y / 4, open])
            }
            let start = 16 + count * 16
            var order: [UInt32] = []
            order.reserveCapacity(indices)
            for i in 0..<indices {
                order.append(size == 2 ? UInt32(raw.loadUnaligned(fromByteOffset: start + i * 2, as: UInt16.self))
                                       : raw.loadUnaligned(fromByteOffset: start + i * 4, as: UInt32.self))
            }
            return (v, order)
        }
    }

    private static func noise(_ device: MTLDevice) -> MTLTexture? {
        let n = 32
        let d = MTLTextureDescriptor()
        d.textureType = .type3D
        d.pixelFormat = .r16Unorm
        d.width = n
        d.height = n
        d.depth = n
        d.usage = .shaderRead
        var q = 7
        let values = (0..<n * n * n).map { _ -> UInt16 in
            q = q * 16807 % 2147483647
            return UInt16(Double(q) / 2147483647 * 65535)
        }
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        t.replace(region: MTLRegionMake3D(0, 0, 0, n, n, n), mipmapLevel: 0, slice: 0, withBytes: values, bytesPerRow: n * 2, bytesPerImage: n * n * 2)
        return t
    }

    /// The speckled plastic of the case, a tile of 4 cm.
    private static func speck(_ device: MTLDevice, _ queue: MTLCommandQueue) -> MTLTexture? {
        let n = 1024
        var bytes = [UInt8](repeating: 0, count: n * n * 4)
        guard let c = CGContext(data: &bytes, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.setFillColor(red: 0.871, green: 0.871, blue: 0.855, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: n, height: n))
        var s = 11
        func r() -> Double {
            s = s * 16807 % 2147483647
            return Double(s) / 2147483647
        }
        for i in 0..<2200 {
            let x = r() * 1024, y = r() * 1024, q = i < 1400 ? 1.2 + r() * 2.2 : 3 + r() * r() * 8, k = floor(80 + r() * 50) / 255
            c.setFillColor(red: k, green: k, blue: k + 0.012, alpha: 1)
            c.beginPath()
            for j in 0..<6 {
                let a = Double(j) + r() * 0.6, p = CGPoint(x: x + cos(a) * q * (0.5 + r() * 0.6), y: y + sin(a) * q * (0.4 + r() * 0.5))
                if j == 0 { c.move(to: p) } else { c.addLine(to: p) }
            }
            c.fillPath()
        }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: n, height: n, mipmapped: true)
        d.usage = [.shaderRead, .renderTarget]
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: bytes, bytesPerRow: n * 4)
        if let b = queue.makeCommandBuffer(), let e = b.makeBlitCommandEncoder() {
            e.generateMipmaps(for: t)
            e.endEncoding()
            b.commit()
        }
        return t
    }

    /// The alarm's time in light, for NOCTIS's screen.
    private func alarmArt() -> MTLTexture? {
        let words = World.shared.alarmWords
        if art != nil, words == artWords { return art }
        artWords = words
        let n = 512
        var bytes = [UInt8](repeating: 0, count: n * n)
        if let c = CGContext(data: &bytes, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(),
                             bitmapInfo: CGImageAlphaInfo.none.rawValue) {
            UIGraphicsPushContext(c)
            c.translateBy(x: 0, y: CGFloat(n))
            c.scaleBy(x: 1, y: -1)
            let text = NSAttributedString(string: words, attributes: [.font: UIFont.systemFont(ofSize: 168, weight: .light), .foregroundColor: UIColor.white])
            let size = text.size(), k = min(1, 440 / max(size.width, 1))
            c.translateBy(x: 256, y: 216)
            c.scaleBy(x: k, y: k)
            text.draw(at: CGPoint(x: -size.width / 2, y: -size.height / 2))
            UIGraphicsPopContext()
        }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: n, height: n, mipmapped: false)
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: bytes, bytesPerRow: n)
        art = t
        return t
    }
}
