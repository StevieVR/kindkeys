import CoreML
import Photos
import UIKit
import Vision

/// Photo Checks on a child's iPhone: new pictures are checked for nudity here, on the iPhone, with an open model
/// (GantMan's nsfw_model, MIT; made small by checks/photo/convert.py). If one may show nudity, the parent gets an alert
/// saying only that. The picture is never sent anywhere, and nothing about the others is kept.
/// Only while the parent has Photo Checks on and the child allowed ReThink to see all their photos. iOS lets ReThink look
/// only while it's open or when iOS gives it a little time in the background, so pictures are checked then.
enum PhotoCheck {
    /// The model's chances that a picture is a pornographic photo or drawing, together, from which the parent is told.
    static let nudity: Float = 0.8
    /// Pictures checked each time; the rest wait for the next time.
    private static let batch = 40
    private static let tokenKey = "photo_check_token"
    private static let waitingKey = "photo_check_waiting"
    private static var running = false

    static var wanted: Bool {
        let store = SharedStore.shared
        return store.isLinkedChild && (store.policy?.keyboard.photos ?? false)
    }

    /// Whether ReThink may see all the photos ("Limited Access" only shows the ones chosen, so new ones can't be checked).
    static var allowed: Bool { PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized }

    static var undecided: Bool { PHPhotoLibrary.authorizationStatus(for: .readWrite) == .notDetermined }

    @discardableResult
    static func ask() async -> Bool {
        await PHPhotoLibrary.requestAuthorization(for: .readWrite) == .authorized
    }

    /// Checks the pictures added since the last time.
    @MainActor
    static func run() async {
        let defaults = UserDefaults.standard
        guard wanted else {
            // Turned off: next time it's turned on, only pictures from then are checked.
            defaults.removeObject(forKey: tokenKey)
            defaults.removeObject(forKey: waitingKey)
            return
        }
        guard allowed, !running else { return }
        running = true
        defer { running = false }
        let library = PHPhotoLibrary.shared()
        var waiting = defaults.stringArray(forKey: waitingKey) ?? []
        if let saved = defaults.data(forKey: tokenKey),
           let token = try? NSKeyedUnarchiver.unarchivedObject(ofClass: PHPersistentChangeToken.self, from: saved),
           let changes = try? library.fetchPersistentChanges(since: token) {
            for change in changes {
                if let details = try? change.changeDetails(for: .asset) { waiting += details.insertedLocalIdentifiers }
            }
        }
        if let now = try? NSKeyedArchiver.archivedData(withRootObject: library.currentChangeToken, requiringSecureCoding: true) {
            defaults.set(now, forKey: tokenKey)
        }
        waiting = Array(waiting.suffix(500))
        defaults.set(waiting, forKey: waitingKey)
        guard !waiting.isEmpty, let model = loadModel() else { return }

        let ids = Array(waiting.prefix(batch))
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var found: [PHAsset] = []
        assets.enumerateObjects { a, _, _ in if a.mediaType == .image { found.append(a) } }
        for asset in found {
            guard let image = await picture(asset), let chances = classify(image, model: model) else { continue }
            // drawings, hentai, neutral, porn, sexy
            let score = chances[1] + chances[3]
            if score >= nudity {
                let when = (asset.creationDate ?? Date()).timeIntervalSince1970 * 1000
                SharedStore.shared.enqueue([
                    "clientId": "ph-" + String(asset.localIdentifier.prefix(60)),
                    "kind": "photo",
                    "level": "alert",
                    "score": Double(min(1, max(0, score))),
                    "reason": "nudity",
                    "message": "A picture that may show nudity",
                    "occurredAt": min(when, Date().timeIntervalSince1970 * 1000).rounded(),
                ])
            }
        }
        defaults.set(Array(waiting.dropFirst(ids.count)), forKey: waitingKey)
    }

    private static func loadModel() -> MLModel? {
        guard let url = Bundle.main.url(forResource: "PhotoCheck", withExtension: "mlmodelc") else { return nil }
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        return try? MLModel(contentsOf: url, configuration: config)
    }

    /// A small copy of the picture, from the iPhone itself (not downloaded from iCloud).
    private static func picture(_ asset: PHAsset) async -> CGImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        return await withCheckedContinuation { done in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 448, height: 448),
                                                  contentMode: .aspectFit, options: options) { image, _ in
                done.resume(returning: image?.cgImage)
            }
        }
    }

    /// The model's five chances, the picture squashed to 224 by 224 as the model was trained.
    private static func classify(_ image: CGImage, model: MLModel) -> [Float]? {
        guard let input = model.modelDescription.inputDescriptionsByName.first,
              let constraint = input.value.imageConstraint,
              let value = try? MLFeatureValue(cgImage: image, constraint: constraint,
                                              options: [.cropAndScale: VNImageCropAndScaleOption.scaleFill.rawValue]),
              let features = try? MLDictionaryFeatureProvider(dictionary: [input.key: value]),
              let result = try? model.prediction(from: features),
              let name = model.modelDescription.outputDescriptionsByName.keys.first,
              let array = result.featureValue(for: name)?.multiArrayValue,
              array.count >= 5 else { return nil }
        return (0..<5).map { array[$0].floatValue }
    }
}
