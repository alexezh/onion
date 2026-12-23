# Card SVG: implementation spec

Why and the overall plan: [PLAN.svg.md](PLAN.svg.md). This file is what to build. Where it and the plan differ,
this file wins.

**In one sentence:** read a design's SVG file once into a display list; draw it with Core Graphics as a few Onion
layers (still parts under the photo, the photo, still parts over it, moving parts); support only the subset below,
and refuse the rest when loading.

Do not use SVGKit (removed from the project 2026-12-22), WebKit or any SVG library: they were tried and were too slow. Use
`XMLParser`, Core Graphics and Core Text only.

---

## 1. Files

All new code goes in `Sources/svg/` of the onion package (was `ios/koukii/onion/svg/` in Koukii):

| File | What it holds |
|---|---|
| `CardSVG.swift` | `CardSVG` (a loaded document), `CardSVGNode`, `CardSVGPaint`, `CardSVGError`, the cache of loaded files |
| `CardSVGParser.swift` | `XMLParser` delegate: XML → nodes, with styles resolved and `use` expanded |
| `CardSVGPathData.swift` | The `d` attribute → `CGPath`; also points lists and shapes → `CGPath` |
| `CardSVGValues.swift` | Colours, lengths, transforms, numbers lists: small parsers |
| `CardSVGText.swift` | Text with Core Text: drawing, glyph outlines for clipping, font fallback |
| `CardSVGMotion.swift` | The motions: time → transform and opacity |
| `CardSVGDrawing.swift` | Draws a list of nodes into a `CGContext` |
| `SvgLayer.swift` | `SvgLayer: OnionLayer` |
| `CardSVGDesign.swift` | Builds an `ECardDesign` from a file |

Existing code to change:
- `onion/OnionModels.swift`: `LayerType.svg`.
- `onion/AnyOnionLayer.swift`: `case svg(SvgLayer)` in every switch.
- `onion/OnionLayerCache.swift`: `key(of:)` handles `.svg` (§7).
- `onion/ImageLayer.swift`: `clipPathData: String?` (§6).
- `ecard/ECardDesign.swift`: the catalog.

Design files go in `ios/koukii/ecard/designs/svg/<name>.svg` and are in the app bundle. The HTML test pages next to
them are not in the bundle.

---

## 2. The dialect

A card file is a valid SVG 1.1/2 file. An unsupported element or attribute is a **load error**, never silently
ignored. The only exceptions are `id`, `class`, XML comments, `xmlns*`, and `<title>` and `<desc>` (skipped).

### 2.1 Root
`<svg viewBox="0 0 W H" xmlns="http://www.w3.org/2000/svg" data-loop="L">`
- `viewBox` is required and starts at 0 0; W and H are the card's size in design units. `width` and `height` are
  ignored.
- `data-loop`: the length of one loop of motion, in seconds. Required if any element has `data-anim`.
- `data-name`, `data-category`, `data-tags` (comma separated): optional, read by `CardSVGDesign` (§8).

### 2.2 Elements

| Element | Notes |
|---|---|
| `g` | Group: transform, opacity, clip-path, presentation attributes (inherited by its children) |
| `defs` | Its children are only referenced, never drawn |
| `symbol` | As `g` inside `defs`; `viewBox` on a symbol is an error |
| `use` | `href` or `xlink:href` = `#id` in the same file; `x`, `y` add a translation after `transform`. Expanded at load (a copy of the referenced subtree). A reference cycle is an error |
| `path` | `d`: the full syntax (§3) |
| `rect` | `x y width height rx ry` (rx alone sets ry) |
| `circle`, `ellipse` | `cx cy r`, `cx cy rx ry` |
| `line` | `x1 y1 x2 y2` (missing = 0) |
| `polyline`, `polygon` | `points` |
| `text` | One line, text content only (no `tspan`; text in several runs is an error). `x y`, font attributes (§2.4) |
| `linearGradient`, `radialGradient` | In `defs`. `stop` children: `offset` (number or %), `stop-color`, `stop-opacity`. `gradientUnits` (`objectBoundingBox` default, `userSpaceOnUse`), `gradientTransform`, `spreadMethod="pad"` only, `href` to inherit stops from another gradient. Linear: `x1 y1 x2 y2` (defaults 0 0 100% 0). Radial: `cx cy r fx fy` (defaults 50% 50% 50%, fx=cx, fy=cy) |
| `clipPath` | In `defs`. Children: shapes, `text`, `use` of those. `clipPathUnits="userSpaceOnUse"` only |
| `mask` | In `defs`. Allowed **only** as a white-filled clip: all its children are shapes or `text` with `fill="#fff"` (or white) and no opacity. It is then treated exactly as a `clipPath`. Anything else is an error ("use clipPath, or a real mask is not supported") |
| `filter` | In `defs`. Exactly one child, `feGaussianBlur` with `stdDeviation` (one number). `x y width height` of the filter region are read for the margin. Only on still content (§5) |
| `image` | Only as the photo slot (`data-slot="photo"`); any other image is an error |
| `style` | A child of `svg` or `defs`, CSS text only: the design's classes (§2.6). Never drawn |

### 2.3 Presentation attributes (inherited unless noted)
- `fill`: colour, `none`, `url(#id)` (a gradient). Default black.
- `stroke`: the same. Default none.
- `fill-opacity`, `stroke-opacity`: 0 to 1.
- `opacity` (not inherited: it multiplies a group's opacity and is drawn with a transparency layer if the group has
  more than one child, see §4.3).
- `stroke-width` (default 1), `stroke-linecap` (butt, round, square), `stroke-linejoin` (miter, round, bevel),
  `stroke-miterlimit`, `stroke-dasharray` (numbers or none), `stroke-dashoffset`.
- `fill-rule`: nonzero, evenodd.
- `transform` (not inherited; it composes, see §2.5).
- `clip-path`: `url(#id)` (not inherited). `mask`: `url(#id)`, a mask that obeys §2.2.
- `filter`: `url(#id)` (not inherited).
- `display="none"`: skipped. `visibility` is an error.
- `font-family`, `font-size`, `font-weight` (normal, bold, 100–900), `font-style` (normal, italic), `letter-spacing`,
  `text-anchor` (start, middle, end).
- `paint-order`: `normal`, or a list of `fill`, `stroke`, `markers`. Only whether `stroke` comes first is read: the
  stroke is then drawn under the fill, for outlined lettering and lines with a casing.
- A `style` attribute with `name: value;` pairs of the attributes above. It wins over the attribute of the same name
  and over classes.
- **Colours:** `#rgb`, `#rrggbb`, `#rrggbbaa`, `rgb(r,g,b)`, `rgba(r,g,b,a)`, the 16 basic colour names and `white`,
  `black`, `transparent`. `currentColor` is an error.
- **Lengths:** plain numbers or `px`. `%` only where §2.2 allows it (gradient coordinates, stop offsets).

### 2.6 Classes
A design keeps its palette, line kinds and type in one `<style>`, so it can be changed in one place:

```css
.gold-line { fill: none; stroke: url(#goldRun); stroke-width: 4px; }
.lettering { fill: url(#gold); stroke: #2a1d0a; stroke-width: 7px; paint-order: stroke; }
```

- Only `.name` selectors, or comma lists of them. Anything else (`g .a`, `#id`, `rect`, `:hover`, `@media`) is a
  load error. `/* comments */` are allowed; `!important` is an error.
- A rule may set the presentation properties of §2.3 but `transform` (CSS and SVG read it differently), and
  `stop-color`, `stop-opacity` for stops. A rule that sets a property the element does not take is an error.
- `class` may name several classes. Order, as in CSS: the attribute, then the rules that match in file order (a
  later rule wins), then the `style` attribute. Classes on a group are inherited like the attribute would be.
- Write lengths in classes with `px` (`stroke-width: 4px`): browsers ignore a bare number in CSS, the app reads both.
- The test page's own CSS shares the document with the SVG's `<style>`: do not name a design class `bar`, `stage`,
  `card`, `fps` or `paused`.

### 2.4 Text
- `font-family` is a comma list. Use the first family that iOS has (`UIFont.familyNames`, PostScript name, or
  `UIFont(name:)`), with the right weight and style through font descriptors. Generic `serif` means Georgia,
  `sans-serif` Helvetica Neue, `cursive` Snell Roundhand. If none is found, use the system font and **warn**.
- `letter-spacing` is added after every glyph but the last (`kCTKernAttributeName`).
- `text-anchor` places the line's advance width (with the spacing) at x: start, centre or end.
- `y` is the baseline.
- Text can be filled, stroked or both, with any paint. A gradient on text is drawn by clipping to the glyph outlines
  (§4.4) and filling the clip's bounding box.

### 2.5 Transforms
`matrix(a b c d e f)`, `translate(x [y])`, `scale(x [y])`, `rotate(a [cx cy])`, `skewX(a)`, `skewY(a)`; commas or
spaces; several in one attribute, applied left to right as in SVG. A node's full transform is
parent × own, worked out at load and kept in the node (`ctm`).

### 2.6 What the app fills in (`data-*`)

| Attribute | On | Meaning |
|---|---|---|
| `data-slot="photo"` | `rect`, `path`, `circle`, `ellipse`, or an `image` (its rect) | Where the photo goes; exactly one per file. Its outline (after its `ctm`) clips the photo. Nodes before it in document order are under the photo, nodes after it over it. Its own fill and stroke are not drawn |
| `data-slot="caption"` | `text` | The user's caption replaces the text content. `data-width="w"`: if the line is wider, the font size goes down until it fits, not below 60% (then it is cut off with …). An empty caption hides the node |
| `data-text="year"` | `text` | The text becomes the coming year: this year after June 30, else this year, as four digits |
| `data-role="background"` | any filled shape | Its fill is replaced by the colour chosen in the editor, if one is |
| `data-variant="set:name"` | `g` | Of all groups of one set, only the one whose name is chosen is drawn. The first in the file is the default. Each set becomes a control (§8) |
| `data-anim`, `data-period`, `data-delay`, `data-origin`, … | `g`, `use` or a shape | Motion (§5) |

---

## 3. Path data (`CardSVGPathData`)

- Commands M m L l H h V v C c S s Q q T t A a Z z. Repeated arguments (an implicit repeat of the last command; after
  M it is L) as in the SVG grammar.
- Numbers: sign, decimals, exponents, and numbers run together (`1.5.5` = 1.5 0.5, `1-2` = 1 −2).
- Flags in arcs may be written without separators (`a1 1 0 01 1 1`).
- S and T reflect the previous control point only after C/S and Q/T respectively.
- Arcs: convert to cubic Béziers using the endpoint-to-centre conversion of SVG 1.1 Appendix F.6, with radius
  correction (F.6.6) and at most 90° per segment.
- An error names the offset in the string.
- **Unit tests** (§10): each command, implicit repeats, compact numbers, arcs against known points, and Z then m.

---

## 4. Loading and drawing

### 4.1 Loading (`CardSVG.load(named:) throws -> CardSVG`)
1. Parse with `XMLParser` into a plain element tree (name, attributes, children, text), with the line numbers.
2. Collect every `id` (a duplicate is an error), then resolve `defs`: gradients (following `href`), clip paths, masks
   (checked and turned into clip paths) and filters.
3. Walk the drawn tree (not inside `defs`) with an inherited style. Expand `use` (depth limit 16, a cycle is an
   error). Compute each node's `ctm`, its `CGPath` in its own coordinates, its resolved fill and stroke, and the
   attributes of §2.6 and §5.
4. Check: the rules of §2 and §5, exactly one photo slot, the variant sets, and that motion periods fit the loop (§5).
   Errors throw `CardSVGError(line:element:message:)`; warnings go into `CardSVG.warnings` and are printed in Debug.
5. Keep the result in a cache keyed by the file name (an `NSCache`; the documents are small).

### 4.2 The node
```swift
final class CardSVGNode {
    enum Kind { case group([CardSVGNode]), shape(CGPath), text(CardSVGTextRun), photoSlot(CGPath) }
    let kind: Kind
    let ctm: CGAffineTransform        // to card units, parents included (without motion)
    let fill: CardSVGPaint?            // resolved; nil = none
    let stroke: CardSVGStroke?
    let opacity: CGFloat               // own opacity only
    let clip: CGPath?                  // in card units: the clip path's outline, with its own ctm applied
    let blur: CGFloat?                 // feGaussianBlur stdDeviation, in card units
    let motion: CardSVGMotion?         // §5
    let variant: (set: String, name: String)?
    let role: Role?                    // background, caption (with width), year
    let order: Int                     // document order, for the bands
}
enum CardSVGPaint { case color(CGColor), linear(CardSVGGradient), radial(CardSVGGradient) }
```
Groups are kept (not flattened), because opacity and motion apply to a whole group.

### 4.3 Drawing (`CardSVGDrawing.draw(_ nodes:, in context:, scale:, values:)`)
For each visible node, in order:
1. `saveGState`.
2. Concatenate the motion transform (§5), then `ctm` relative to the parent. Store the parent's ctm and the node's
   own transform separately, so motion composes in the right place.
3. If `clip`: add it and `clip()`. For text, use the glyph outlines (§4.4).
4. If the opacity is under 1: a group with more than one child uses `beginTransparencyLayer` with `setAlpha`; a
   single shape multiplies the opacity into its paints instead (cheaper).
5. Shape: fill (rule from `fill-rule`), then stroke, each with its paint:
   - colour: `setFillColor` / `setStrokeColor`, then fill or stroke the path;
   - gradient fill: add the path, clip, `drawLinearGradient` / `drawRadialGradient` with
     `[.drawsBeforeStartLocation, .drawsAfterEndLocation]`. With `objectBoundingBox`, map the unit square to the
     path's bounding box first;
   - gradient stroke: `replacePathWithStrokedPath`, clip, then draw the gradient the same way.
6. Text: §4.4.
7. Blur: §4.5.
8. `restoreGState`.

Paths are built once at load and reused every frame. No string parsing or attribute lookup happens while drawing.

### 4.4 Text (`CardSVGText`)
- At load: build the `CTLine` (font, kerning), its advance width and the anchor offset. For clipping and gradient
  fills, also the outline as one `CGPath` (`CTFontCreatePathForGlyph` per glyph run, placed by the run's positions).
- Drawing: a solid fill uses `CTLineDraw` with the text matrix flipped (Onion draws with the origin at the top left).
  Gradient fill or a clip uses the outline path.
- The caption is laid out again when its text changes (cache the `CTLine` by string and size).

### 4.5 Blur
Allowed only on nodes in still bands (§6). The band is drawn into its picture once, so a blurred node is drawn into
an offscreen picture of its bounding box (grown by 3 × stdDeviation), blurred, and drawn back. This happens only
when the still picture is made. The picture is made smaller, about 2.5 pixels per standard deviation (a blur keeps
no finer detail), blurred with three box passes (`vImageBoxConvolve`, as librsvg does; together they are a
Gaussian), and drawn scaled up. A large soft glow then costs a few ms. A soft glow that only needs a round or oval
shape is cheaper still as a radial gradient, with no filter.

---

## 5. Motion (`CardSVGMotion`)

Attributes on a `g`, `use` or shape:

| Attribute | Meaning | Default |
|---|---|---|
| `data-anim` | One of the motions below | — |
| `data-period` | Seconds per cycle; must divide `data-loop` (to 1 ms), else warn and round to the nearest divisor | 1 |
| `data-delay` | Seconds the cycle is shifted (negative allowed) | 0 |
| `data-origin` | `cx cy` in the node's own coordinates: the centre for scale and rotation | the centre of the node's bounding box (before motion) |
| `data-from`, `data-to` | Numbers, per motion | per motion |
| `data-steps` | `tick` only | 60 |

Time: `t = values["_time"] × loop` seconds. The phase is `p = fract((t − delay) / period)`, in [0, 1). The motion gives
a transform around the origin (applied in the node's own space, before its own `transform`) and an opacity factor.

Easing helpers: `easeOut(x) = 1 − (1 − x)³`; `easeInOut(x) = x < .5 ? 4x³ : 1 − (−2x + 2)³ / 2`.

| `data-anim` | Transform | Opacity |
|---|---|---|
| `burst` | scale `s`: p < .55 → `0.1 + 0.9·easeOut(p/.55)`; else `1 + 0.18·(p − .55)/.45` | p < .08 → `p/.08`; p < .55 → `1 − 0.1·(p − .08)/.47`; else `0.9·(1 − (p − .55)/.45)` |
| `twinkle` | scale `0.5 + 0.6·w` where `w = 0.5 − 0.5·cos(2πp)` | `0.15 + 0.85·w` |
| `pulse` | none | `from + (to − from)·w` (defaults .55, 1) |
| `spin` | rotate `360°·p` (`from`/`to` in degrees replace 0/360) | 1 |
| `tick` | rotate `360°·floor(p·steps)/steps` (from/to as spin) | 1 |
| `drift` | translate y `(to − from)·easeInOut(tri(p)) + from`, where `tri(p) = p < .5 ? 2p : 2 − 2p` (defaults 0, −26) | 1 |
| `shine` | translate x: p < .6 → `from + (to − from)·easeInOut(p/.6)`; else `to` (defaults −700, 900) | 1 |

`creep` (the minute hand) is `spin` with from −6, to 0. New motions are added here, in the test page's script (§9)
and in this table together.

**Rules checked at load:**
- No `filter` on a moving node or inside one.
- No moving node inside another moving node.
- The photo slot never moves.

---

## 6. Bands and Onion layers

`CardSVG.layers(size:values:photo:)` returns the Onion layers for one frame, in order:

1. **`SvgLayer(band: .below)`**: every top-level node before the photo slot in document order, without the moving ones.
2. **`ImageLayer`** for the photo:
   - frame = the slot outline's bounding box in card coordinates;
   - `contentMode` aspect fill, with the design's `ImageContentTransform` (crop);
   - `clipPathData` = the slot outline as path data, in the layer's own coordinates.
3. **`SvgLayer(band: .above)`**: every top-level node after the slot, without the moving ones.
4. **`SvgLayer(band: .moving)`**: every moving node, in document order, under the band where it would have been.

If a moving node comes **before** the slot, it must be drawn under the photo: then a second moving layer
(`.movingBelow`) goes between 1 and 2. Keep this general: bands are made by cutting the top-level order at the slot,
and each side is cut again at the moving nodes. Adjacent still nodes form one still band; each run of moving nodes
forms one moving band.

Top level means the children of the root `svg` and of root-level groups without opacity, clip or motion. Opening
such plain groups gives finer bands; a group with opacity or a clip that contains the slot or a moving node is a load
error ("put the photo slot / moving parts outside groups with opacity or clips").

**`SvgLayer`:**
```swift
struct SvgLayer: OnionLayer {
    let id: UUID; var name: String; var transform: LayerTransform; var filters: [LayerFilter] = []
    var isVisible = true; var zOrder = 0; let layerType: LayerType = .svg
    var file: String              // the design file name, e.g. "countdown"
    var band: [Int]               // the indices of its top-level nodes
    var values: [String: CGFloat] // only what this band uses: "_time" only for moving bands, variants, colours
    var caption: String?
    var background: String?       // the chosen colour
    func render(in context: CGContext, bounds: CGRect) throws   // scale = bounds.width / viewBox.width
}
```
- `transform` covers the whole card (position 0,0, size = card size), so Onion's transform code does nothing.
- **Still bands must not carry `_time` in `values`.** That is what keeps their cache key unchanged from frame to frame
  (§7).
- `render` loads the document from the cache (`CardSVG.load(named:)`); a load error throws `OnionRenderError`.

**`ImageLayer.clipPathData: String?`:** an SVG path in the layer's own coordinates (0…width, 0…height). It is parsed
with `CardSVGPathData` and cached by string, and clips like `maskShape`. It is encoded with the layer, so the cache
key includes it.

---

## 7. `OnionLayerCache`

In `key(of:)`, `case .svg` encodes the layer as the others do (id left out). Because a still band has the same file,
band, values (no `_time`), caption and background every frame, its key does not change, and runs of still bands and
other still layers are drawn once. Check this with a test: two frames at `_time` 0.2 and 0.7 give the same keys for
the still layers and different ones for the moving layer.

---

## 8. Designs from a file (`CardSVGDesign`)

```swift
extension ECardDesign {
    static func svg(_ file: String, id: String, name: String, category: ECardCategory, tags: [String] = [],
                    liveDuration: TimeInterval? = nil) -> ECardDesign
}
```
- **layout:** the card keeps the file's proportions. For a photo size and `length` (the editor's photo length):
  - scale `k = length / max(slot.width, slot.height)`;
  - `cardSize = viewBox × k`; `photoFrame = slot bounds × k`; `photoSize = photoFrame.size`;
  - `unit = min(photoFrame.width, photoFrame.height)`.
- **initialPhoto:** the crop that fills the slot and frames the faces. Use the shared function from §11.
- **controls:** one per variant set: `title` = the set's name, capitalised; `options` = the variant names in file
  order; `range` = 0…count − 1; default 0.
- **layers:** Photo (`.photo`), Background (`.background`) if the file has `data-role="background"`, and one
  `.effect` layer named "Motion" if the file has motion.
- **backgroundColors:** from `data-colors` on the root (comma list), else the fill of the background node.
- **draw:** `OnionScene(name: id, size: cardSize)` with the layers of §6. **drawThumbnail:** the same at `_time` 0.5,
  without the moving band's motion: draw it frozen at 0.5 into the above band. Thumbnails are still.
- **liveMode:** `.always` if the file has motion, else `.none`. **liveDuration:** `data-loop`, unless given.
- **loadState/saveState:** as `DesignDrawing.load/save` (photo transform, variants, background).

Catalog: Countdown is added as `ECardDesign.svg("countdown", id: "new_countdown", …)` and **replaces**
`CountdownDesign.design` only after the checks of §10 pass on the phone. Keep the id, so saved cards open.

---

## 9. The test page

`ecard/designs/svg/<name>.html` holds the same SVG inline, plus a short script, `cardsvg-preview.js` (shared, next to
the pages). The script:
- turns `data-anim` attributes into CSS animations with the same curves as §5 (as `@keyframes` sampled at 20 steps);
- offers Choose photo (fills the slot), the variant sets as buttons, Pause and a frames-per-second counter;
- fills `data-text="year"`.

`countdown.html` is the first example: change it to the attributes of this spec (it uses CSS classes now). The
`.svg` file in the bundle is the SVG of the page, cut out by a script (`py/` or a build phase, whichever is simpler),
so the two never differ.

---

## 10. Checks and when it is done

**Unit tests** (`koukiiTests/CardSVGTests.swift`):
1. Path data (§3), colours, transforms, the style attribute, classes and `paint-order`, inheritance.
2. Load errors: an unsupported element, an external `href`, a `use` cycle, two photo slots, a filter on a moving
   node, a real mask. Each gives an error with the line number.
3. Bands: for a small file with nodes before and after the slot and one moving group, the layers and their order.
4. Cache keys (§7).
5. **Same as a browser:** for each design in the bundle, draw it at 540 px wide at `_time` 0.5, and compare with a
   reference PNG rendered by `rsvg-convert` from the same file (the motion frozen at 0.5, made by the script that
   cuts the `.svg` out, and checked in next to it). The mean absolute difference per channel must be under 2/255, and
   99% of pixels must be within 24/255. Text may differ slightly by font hinting: if text is the only difference,
   relax the 99% limit for text boxes only.

**Speed** (in `ECardRenderingTests`, run on a phone, iPhone 15 or newer, Release; printed and asserted):

| What | Size | Limit |
|---|---|---|
| `CardSVG.load` of countdown (not cached) | 13 KB | 5 ms |
| All still bands, drawn once | 1080 × 1620 | 30 ms |
| One frame after the first, with `OnionLayerCache` (moving band and photo copy) | 1080 × 1620 | 8 ms |
| One Live Photo (36 frames at 720 px wide) | | 1.5 s |

If a limit is missed, add a timing per node kind in Debug and report what costs it before changing the design.

**Done when:**
- Countdown from `countdown.svg` replaces the Swift Countdown in the catalog, looks like the HTML page on the phone,
  and moves at 60 frames a second in the editor.
- Its Live Photo plays.
- All tests pass.
- `ecard/designs/svg/README.md` explains the dialect for whoever writes the next design: §2, §2.6, §5, the test
  page, and the check.

---

## 11. Faces (do with this)

`PaperWeaveDesign.initialCrop(faces:)` frames the largest face only. Replace it with a shared
`CardDrawing.faceCrop(faces:slotAspect:)`:
- take the box around all faces (normalised, top-left origin), grown by 60% of its height upward and 25% sideways
  (hair and shoulders);
- choose the largest crop of the slot's aspect that contains that box, centred on it and clamped inside the photo;
- if the box cannot fit, the crop is the whole photo's slot-aspect crop centred on the box.

Paper Weave, Shifted Blocks and the SVG slot all use it. Test: one face, two faces far apart, and no face (the
identity crop).
