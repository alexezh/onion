# Onion

Onion is a lightweight compositor for building scenes out of photos and graphics. It is meant to be small and fast enough to redraw a scene live on a phone as the user moves things around.

A scene is a stack of layers, like the layers of an onion. A layer can be a photo, text, a shape or a group of other layers. Each layer has its own position, size, rotation, opacity and filters. Onion draws the stack from back to front into a single image. It draws quick previews while a scene is being edited, and full-quality images for export.

SVG was the last addition. I first tried to use SVGSig library, but it was very hard. Since I do not need all SVG features; I made a version which supports subset and can be easily extended. 

## Platforms

- iOS: a Swift package in `ios/onion`
