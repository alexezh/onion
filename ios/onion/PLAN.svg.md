# Plan: SvgLayer, a small vector renderer for ECard designs (2026-12-22)

## Why

Designs like Countdown, Deco and Fireworks are drawn in Swift, line by line. Rich artwork is hard to write that way,
so they came out minimal. SVG is a good format for an agent to write and to read back
(`ecard/designs/svg/countdown.html`). But a full SVG runtime (WebKit or SVGKit) was slow on the phone. It parses and
styles a DOM and runs CSS for every frame.

So: one SVG dialect, only what our designs use. It is parsed once into a display list and drawn by Core Graphics
inside Onion, like the other layers. Whatever cannot be drawn fast is refused when the file is loaded, never slowed
down at runtime.

## How Onion works today (what this builds on)

- `OnionRenderer` draws a scene on the CPU with Core Graphics into one `UIImage` (`UIGraphicsImageRenderer`).
- Live cards draw the whole scene again for each value of `values["_time"]` (0–1). The Live Photo has 12 frames a
  second (`ECardLivePhoto`); the editor's preview draws as fast as it can (`ECardEditorView.scheduleRender`).
- `OnionLayerCache` keeps runs of consecutive layers that did not change since the last frame as one picture, so only
  what changes is drawn again. That is what makes the plan cheap: the still parts of an SVG become such a run.

## The dialect ("card SVG")

The same file stays valid SVG and opens in a browser, so the test page and an agent's own check keep working.

Supported (everything else is an error from the loader, with the line, so an agent can fix it):

- **Structure**: `svg` (viewBox, which is the card size), `g`, `defs`, `use` (local `href` only, with transform),
  `symbol`.
- **Shapes**: `path` (the whole `d` syntax: M L H V C S Q T A Z), `rect` (with rx), `circle`, `ellipse`, `line`,
  `polyline`, `polygon`.
- **Paint**: fill and stroke as a colour, `none` or `url(#gradient)`. `linearGradient` and `radialGradient` (stops,
  `gradientUnits` both kinds, `gradientTransform`). Opacity, fill-opacity and stroke-opacity, stroke-width, linecap,
  linejoin and dasharray.
- **Transforms**: matrix, translate, rotate (with a centre), scale, skewX and skewY.
- **Clipping**: `clipPath` made of shapes or text. A **mask** only as "show this paint through this shape or text"
  (the Countdown lettering), which is drawn as a clip. A real luminance mask is refused.
- **Text**: one line per `text`, with a list of font families (the first one installed on iOS is used),
  `font-size`, `font-weight`, `font-style`, `letter-spacing` and `text-anchor`. Drawn with Core Text. Text can be a
  clip (its glyph outlines).
- **Blur**: `filter` with one `feGaussianBlur`, only on still content. It is drawn once into the still picture, never
  per frame. A filter on anything that moves is refused.
- **Not supported**: CSS selectors and `<style>` (except the animation classes below), SMIL, `foreignObject`, scripts,
  external links, embedded fonts, `pattern`, `marker` and other filter effects. If a design needs one of these, it is
  added on purpose, measured, and not by accident.

### What the app fills in

- `data-slot="photo"` on a `rect` or `path`: the photo goes there, under the parts that come after it in the file and
  over the parts before it. The crop is the app's (`ImageContentTransform`), and framing uses the faces: all of them,
  not only the largest (see the end).
- `data-slot="caption"` on a `text`: the user's caption. It shrinks to fit the width given by `data-width`.
- `data-role="background"` on a fill: replaced by the colour the user chose in the editor (`backgroundColors`).
- `data-variant="name"` on groups: only one variant of each set is drawn. The design's control lists the names, for
  example the clock layouts Crown, Lower Left and Lower Right.
- `data-text="year"`: replaced by the coming year (2027), so the card does not age.

### Motion

There is no CSS or SMIL at runtime: a short list of motions, set with attributes, evaluated from `_time`, changes only
the transform and opacity of a group.

```
data-anim="burst|twinkle|spin|tick|drift|pulse|shine"
data-period="3.4"  data-delay="0.2"  data-origin="cx cy"   (+ per motion: data-from, data-to, data-steps)
```

- Each motion is a short Swift function of time (scale and opacity curves for burst, steps for tick, and so on). Any
  number of elements can use it, and each has its own delay.
- `_time` 0–1 maps to the card's loop length (`data-loop` on `svg`). The Live Photo and the preview stay in step.
- So that the same file still moves in a browser, the test page has a short script that turns these attributes into
  CSS animations. That script is only for previews and is never in the app.
- The loop must close: periods divide the loop length, and the loader warns when they don't.

## Inside the app

1. **`CardSVG` loader** (new, `Sources/svg/` of the onion package): `XMLParser` reads the file into a display list once. Shapes become
   `CGPath`s, paints become `CGGradient`s or colours, and `use` is expanded. Styles are inherited and resolved, so
   nothing is looked up while drawing. The result is kept in memory per file. Errors and warnings name the element.
2. **Split into bands**: the display list is cut at the photo slot and at the moving elements. The result is a few
   Onion layers, so `OnionLayerCache` handles them like any other layer:
   - `SvgLayer(band: below)`: still, under the photo (background and sunburst);
   - `ImageLayer`: the photo, clipped to the slot's shape;
   - `SvgLayer(band: above)`: still, over the photo (frame and clock face);
   - `SvgLayer(band: moving)`: only the moving groups (fireworks, hands, sparkles and shine), drawn every frame.

   The still bands do not change between frames, so they are drawn once and copied after that. Each frame draws only
   the moving band.
3. **`SvgLayer: OnionLayer`**: holds the file's id, the band, the values (time, variant, colours) and the slots, and
   implements `render(in:bounds:)` by walking its part of the display list. It is `Codable` like the other layers
   (`AnyOnionLayer`, `LayerType.svg`).
4. **`ECardDesign` from a file**: `ECardDesign.svg("countdown", id:, name:, category:, tags:)` builds the design from
   the file. Layout, controls (from `data-variant`), layers, background colours and `liveMode` come from the file's
   attributes. One Swift line per design in `ECardDesignCatalog`.
5. **Thumbnails**: the same file at small size, still, at the middle of the loop. No second drawing is needed.

## Checks

- **The same as a browser**: a test draws each design with `CardSVG` and with `rsvg-convert` (on this Mac) at the
  middle of the loop, and compares them. Differences beyond antialiasing (mean per pixel and the worst 1%) fail it.
- **Speed**, measured on the phone (a test in `ECardRenderingTests`), at 1080 × 1620:
  - loading a 15 KB file: under 5 ms;
  - the still bands, once: under 30 ms;
  - one frame of the moving band: under 8 ms, so the preview runs at 60 frames a second, far above the Live
    Photo's 12.
- **Lint**: a command-line check (`py/` or a Swift test) lists unsupported features, open loops and slots that are
  missing. It runs on every new design before it is added.

## Steps

1. Loader and display list: shapes, paint, transforms, `use`, gradients and text. Compare Countdown (still) with
   `rsvg-convert`. About a day.
2. Clips, text as a clip, blur baked into the still bands, slots and the split into bands, as Onion layers. Countdown
   in the editor, still. About a day.
3. Motion: the list of motions, `_time`, the browser script for the test page, and the Live Photo. Measure on the
   phone; this is the gate. If one frame is over 8 ms, find out which elements cost it before going on.
4. Countdown replaces `CountdownDesign.swift`, then Deco and Fireworks are redrawn as SVG. Each one is judged
   against the Swift one on the phone.
5. Guide for writing designs (`ecard/designs/svg/README.md`): the dialect, slots, motions, sizes and the check to
   run. This is what an agent reads before making a design.

Paper Weave, Shifted Blocks and Puzzle stay in Swift: they cut the photo itself, which is image work, not artwork
around it.

## Faces (separately, small)

`PaperWeaveDesign.initialCrop` frames the largest face only; Shifted Blocks uses it too. It should frame the box
around all the faces, as large as the photo allows, and the SVG photo slot should use the same function.
