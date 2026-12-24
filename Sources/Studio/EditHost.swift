import CoreGraphics
import Foundation
import SwiftUI

// Chi ha una ricetta da regolare: la foto aperta nello Studio o la clip scelta in Video Studio.
// Gli stessi pannelli (Look, HSL, curve, ritaglio, maschere) lavorano per tutti e due
@MainActor
protocol RecipeHost: ObservableObject {
    var recipe: Recipe { get }
    var canvas: Double { get }              // larghezza / altezza dopo le rotazioni di 90°
    func commit()
    func update(_ change: (inout Recipe) -> Void)
    func perform(_ change: (inout Recipe) -> Void)
    func set(_ p: Param, _ value: Double)

    // Look
    var applied: LumioPreset? { get }
    var strength: Double { get }
    var adapts: Bool { get set }
    var thumbnails: [String: CGImage] { get }
    func apply(_ preset: LumioPreset, strength: Double)
    func drawThumbnails(_ presets: [LumioPreset])
    func makePreset(name: String, note: String, collection: String, cover: Data?) -> LumioPreset
    func coverFromPhoto() async -> Data?
}

extension RecipeHost {
    func setAspect(_ a: Aspect) {
        let canvas = self.canvas
        perform {
            $0.aspect = a
            $0.crop = a == .original ? .full : CropMath.fit(a.ratio(canvas: canvas), canvas: canvas, around: $0.crop)
        }
    }

    func rotate() {
        perform {
            // sempre in senso orario per chi guarda, anche se la foto è riflessa
            $0.turns += $0.flipped ? 3 : 1
            // il ritaglio gira insieme alla foto
            $0.aspect = $0.aspect.turned
            $0.crop = Box(x: 1 - $0.crop.y - $0.crop.height, y: $0.crop.x, width: $0.crop.height, height: $0.crop.width)
        }
    }

    func flip() {
        perform {
            $0.flipped.toggle()
            $0.crop.x = 1 - $0.crop.x - $0.crop.width
        }
    }
}

@MainActor
protocol MaskHost: RecipeHost {
    var busy: Bool { get }
    var maskKinds: [MaskKind] { get }
    func maskTitle(_ k: MaskKind) -> String
    var selected: String? { get set }
    var revealing: Bool { get set }
    var maskTool: StudioModel.MaskTool { get set }
    var brushSize: Double { get set }
    var brushHardness: Double { get set }
    var brushFlow: Double { get set }
    var sourceRatio: Double { get }
    var mask: Mask? { get }
    func addMask(_ kind: MaskKind) async
    func updateMask(_ change: (inout Mask) -> Void)
    func performMask(_ change: (inout Mask) -> Void)
    func setMask(_ p: Param, _ value: Double)
    func paint(_ points: [CurvePoint])
    func duplicateMask()
    func deleteMask()
}

extension MaskHost {
    var maskKinds: [MaskKind] { MaskKind.allCases }
    func maskTitle(_ k: MaskKind) -> String { k.title }
}

extension StudioModel: MaskHost {}
