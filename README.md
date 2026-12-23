# Onion

Onion is a lightweight compositor for building scenes out of photos and graphics. It is meant to be small and fast enough to redraw a scene live on a phone as the user moves things around.

A scene is a stack of layers, like the layers of an onion. A layer can be a photo, text, a shape or a group of other layers. Each layer has its own position, size, rotation, opacity and filters. Onion draws the stack from back to front into a single image. It draws quick previews while a scene is being edited, and full-quality images for export.

SVG was the last addition. I first tried to use SVGSig library, but it was very hard. Since I do not need all SVG features; I made a version which supports subset and can be easily extended. 

I am planning add Android version once I get to port my app from iOS to Android.

## Why not use …

**SwiftUI (views or `Canvas`, saved with `ImageRenderer`).** SwiftUI draws for the screen. A card has to be the same
picture in the editor, in a thumbnail and as a 3000-pixel export, and it has to be saved and opened again. In Onion a
scene is plain data (layers you can encode and decode), sized in its own units and drawn at any scale, off the main
thread. SwiftUI stays the editor around it.

**Core Animation (`CALayer` trees).** Core Animation is made to animate layers on screen, and the render server does
the drawing. Getting a still image out at a size other than the screen's, away from the main thread, is awkward, and
`CALayer`s can't be saved. Onion keeps the layer idea and draws with Core Graphics, which it controls.

**Core Image.** Core Image is very good at filtering an image, and Onion uses it for that. It's not made for
laying out text, shapes and photos in a scene and changing them one at a time.

**SVG libraries (SVGKit, WebKit).** They were tried for the SVG cards and were too slow to redraw a card on a phone as
it animates and as the user moves the photo. Onion reads only the part of SVG that cards need, once, and draws it with
Core Graphics like its other layers. What it can't draw fast is refused when the file is loaded, not drawn slowly.

## Usage

A Polaroid-style card, as Koukii's e-cards build it: a photo with a wide bottom margin and a caption under it.

```swift
import onion

func polaroid(photo: Data, photoSize: CGSize, caption: String) async throws -> UIImage {
    // The photo fills the card but for a margin, wider at the bottom for the caption
    let unit = min(photoSize.width, photoSize.height)
    let photoFrame = CGRect(x: 0.06 * unit, y: 0.06 * unit, width: photoSize.width, height: photoSize.height)
    let scene = OnionScene(name: "Polaroid",
                           size: CGSize(width: photoFrame.maxX + 0.06 * unit, height: photoFrame.maxY + 0.24 * unit))
    scene.backgroundColor = "#F7F0E3"

    var image = ImageLayer(name: "Photo", transform: LayerTransform(position: photoFrame.origin, size: photoFrame.size))
    image.imageData = photo
    image.contentMode = .scaleAspectFill
    image.cornerRadius = 0.006 * unit
    image.zOrder = 0
    scene.addLayerImmediately(image)

    let captionFrame = CGRect(x: photoFrame.minX, y: photoFrame.maxY + 0.05 * unit,
                              width: photoFrame.width, height: 0.14 * unit)
    var text = TextLayer(name: "Caption", transform: LayerTransform(position: captionFrame.origin, size: captionFrame.size))
    text.text = caption
    text.fontName = "Noteworthy-Light"
    text.fontSize = 0.08 * unit
    text.textColor = "#4A4540"
    text.textAlignment = .center
    text.zOrder = 1
    scene.addLayerImmediately(text)

    // A quick preview while editing, or the full-quality image to share
    let config = OnionRenderConfig(scene: scene, quality: .standard)
    return try await OnionRenderer.shared.render(scene: scene, config: config).image
}
```

Cards designed as SVG load into the same kind of scene. The design marks where the photo goes, and the app makes the
photo layer for that frame:

```swift
let design = try CardSVG.load(named: "countdown")   // countdown.svg in the app bundle
let size = CGSize(width: 1000, height: 1400)
let scene = OnionScene(name: "Countdown", size: size)
scene.backgroundColor = design.defaultBackground() ?? "#FFFFFF"

let layers = design.layers(size: size, values: ["_time": 0.5], photoLayer: { frame in
    var photo = ImageLayer(name: "Photo", transform: LayerTransform(position: frame.origin, size: frame.size))
    photo.imageData = photoData
    photo.contentMode = .scaleAspectFill
    return photo
}, caption: "Happy New Year")
for var layer in layers {
    layer.zOrder = scene.layers.count
    scene.addLayerImmediately(layer)
}
let preview = try await OnionRenderer.shared.renderPreview(scene: scene)
```

`_time` is how far an animated design is into its motion, from 0 to 1.

## Platforms

- iOS: a Swift package in `ios/onion`
