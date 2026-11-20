import CoreGraphics
import CoreML
import Foundation

/// Experimental Bayer-domain denoiser: 1-channel 512x512 Core ML model trained on real camera
/// Bayer planes. Used only by the `--raw-bayer` CLI path while the LibRaw integration matures.
final class BayerDenoiser {
    static let shared = BayerDenoiser()
    private var model: MLModel?
    private var loaded = false

    private init() {}

    var isAvailable: Bool {
        if loaded { return model != nil }
        loaded = true
        model = Self.load()
        return model != nil
    }

    private static func load() -> MLModel? {
        let names = ["BayerDenoiser"]
        var candidates: [URL] = []
        for name in names {
            if let url = Bundle.module.url(forResource: name, withExtension: "mlmodelc") {
                candidates.append(url)
            }
            if let url = Bundle.main.url(forResource: name, withExtension: "mlmodelc") {
                candidates.append(url)
            }
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        for url in candidates {
            if let model = try? MLModel(contentsOf: url, configuration: configuration) {
                return model
            }
        }
        return nil
    }

    /// Denoises a full Bayer plane. Values are normalised with `black`/`white` into 0...1.
    func denoise(plane: [UInt16], width: Int, height: Int, black: Int, white: Int) -> [UInt16]? {
        guard isAvailable, let model, width >= 8, height >= 8 else { return nil }
        let tile = 512
        let overlap = 64
        let step = tile - overlap
        let scale = Double(max(white - black, 1))
        var input = [Float](repeating: 0, count: width * height)
        for index in 0..<(width * height) {
            input[index] = Float(max(0, min(1, (Double(plane[index]) - Double(black)) / scale)))
        }
        var output = [Float](repeating: 0, count: width * height)
        var weight = [Float](repeating: 0, count: width * height)

        func positions(_ total: Int) -> [Int] {
            var result = Array(stride(from: 0, through: max(0, total - tile), by: step))
            if result.isEmpty { result = [0] }
            if result.last != max(0, total - tile) { result.append(max(0, total - tile)) }
            return result
        }
        let columns = positions(width)
        let rows = positions(height)
        let inputShape: [NSNumber] = [1, 1, NSNumber(value: tile), NSNumber(value: tile)]

        for rowTop in rows {
            for columnLeft in columns {
                guard let array = try? MLMultiArray(shape: inputShape, dataType: .float16) else { return nil }
                let pointer = array.dataPointer.bindMemory(to: Float16.self, capacity: tile * tile)
                for y in 0..<tile {
                    let sourceRow = min(max(rowTop + y, 0), height - 1)
                    for x in 0..<tile {
                        let sourceColumn = min(max(columnLeft + x, 0), width - 1)
                        pointer[y * tile + x] = Float16(input[sourceRow * width + sourceColumn])
                    }
                }
                guard let provider = try? MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(multiArray: array)]),
                      let result = try? model.prediction(from: provider),
                      let outputArray = result.featureValue(for: "denoised")?.multiArrayValue else { return nil }
                let resultPointer = outputArray.dataPointer.bindMemory(to: Float16.self, capacity: tile * tile)
                for y in 0..<tile {
                    let targetRow = rowTop + y
                    guard targetRow < height else { break }
                    for x in 0..<tile {
                        let targetColumn = columnLeft + x
                        guard targetColumn < width else { break }
                        let index = targetRow * width + targetColumn
                        let featherX = Float(min(min(x + 1, tile - x), overlap)) / Float(overlap)
                        let featherY = Float(min(min(y + 1, tile - y), overlap)) / Float(overlap)
                        let w = max(0, min(1, featherX * featherY))
                        output[index] += Float(resultPointer[y * tile + x]) * w
                        weight[index] += w
                    }
                }
            }
        }
        var result = [UInt16](repeating: 0, count: width * height)
        for index in 0..<(width * height) {
            let denoised = weight[index] > 0.0001 ? output[index] / weight[index] : input[index]
            // Keep a little of the raw sensor signal: the prototype model smooths fine feather
            // texture; blending 35% of the original restores it at the cost of some residual grain.
            let value = denoised * (1-0.5) + input[index] * 0.5
            result[index] = UInt16(max(0, min(Double(white), Double(value) * scale + Double(black))))
        }
        return result
    }
}
