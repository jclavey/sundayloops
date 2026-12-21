# Layer guide

A design is a stack of layers. The bottom one is the **background**, and each layer you add sits on top of the ones below it. Click **+ Add** under the layer list (or use Layer › Add) to add one: the gallery shows each layer type on your design, with a line on what it looks like, and the one under the pointer plays its motion. Type to search ("snow", "candle"). A new layer goes on top of the stack, and its settings appear in the inspector on the right; drag it in the list to move it down. To change the background's type, click its **Type** in the inspector for the same gallery of backgrounds.

<p align="center"><img src="images/layer-build-up.gif" alt="Building a design one layer at a time and adjusting each: a dark mesh gradient background, then stars, light rays, a lens flare, a star picture, gold sparkles and falling glitter" width="800"></p>

<p align="center"><em>A dark mesh gradient background, then stars, light rays, a lens flare, a star picture, gold sparkles and falling glitter, each added on top and then adjusted.</em></p>

Every layer loops by itself, so a stack of them loops too. You never have to line up the motion yourself.

## Every layer has

- **Opacity**: how strongly the layer shows over the ones below it.
- **Blend**: how it combines with the layers below.
  - **Normal** covers them.
  - **Screen** and **Add** only brighten, which suits light, glows and particles.
  - **Soft light** adds contrast and colour.
  - **Multiply** darkens.
  - **Lighten** shows the layer only where it's lighter than what's below, in its own colours (gold stays gold over green).
- **Shuffle pattern**: a new random pattern (where the points, blobs or particles are) without changing the settings.
- **Show/hide** (the eye) and **Lock** (the padlock). Randomise and the AI assistant leave locked layers alone.
- **Colours**: most layers take one to five colours. Turn on **Palette** and the layer follows the project palette instead, taking the colours that suit it: the darkest for backgrounds, the lightest for light and particles.
- **Speed**: 0 holds most layers still. The loop solver may nudge a speed by up to 5% so that everything fits a whole number of cycles in the loop.

Sizes are in **frame heights**: 1 is the full height of the frame, and 0.1 is a tenth of it.

**Positions** (a centre, origin or source, below): with the layer selected, drag anywhere in the preview to move it by as much as you drag; a faint crosshair shows where it is. Glow's row and curve have a start and an end: the one nearer the pointer, in blue, is the one that moves. The exact values are under **More…** in its section. Finer settings in other sections are under **More…** too.

## Backgrounds

Only these can be the bottom layer. Change a background's type with **Type** in the inspector.

### Solid colour
One flat colour. It can also go higher in the stack (see [Colour & texture](#solid-colour-as-an-overlay)).
- **Colour**: the colour.

### Gradient
A smooth blend of 2 to 4 colours.
- **Shape**: **Linear** (a straight blend across the frame) or **Radial** (a blend out from a centre).
- **Colours**: the colours, in order.
- **Angle** (linear): the direction of the blend.
- **Centre across / up** (radial): where the centre sits.
- **Radius** (radial): how far the blend spreads.
- **Speed**: a linear gradient turns, and a radial one's centre moves in a circle. Choose anticlockwise or clockwise.

### Mesh gradient
Soft pools of colour around points that drift slowly.
- **Colours**: 2 to 5 colours.
- **Points**: how many pools of colour.
- **Softness**: how widely each pool spreads into its neighbours.
- **Drift**: how far the points wander.
- **Speed**: how fast they wander.

### Image
A photo or artwork filling the frame.
- **Image**: the picture. It's copied into the project.
- **Blur**: softens the picture so it sits behind text.
- **Darken**: darkens it so white lyrics stay readable.
- **Colour**:
  - **Original** keeps the picture's colours.
  - **Tint** washes it in one colour.
  - **Duotone** maps its shadows and highlights to two colours.
- **Amount**: the strength of the tint or duotone.
- **Pan**: how far the view travels in a slow circle.
- **Zoom**: how far it pushes in at the furthest point.
- **Speed**: pan-and-zoom cycles per minute.

## Colour & texture

### Morphing colour
Flowing, marbled colour that slowly changes shape, or your own image rippling as if seen through moving water.
- **Source**: colours, or an image.
- **Colours**: 2 to 4 colours.
- **Image**: the image to distort. It fills the frame, zoomed in just enough that the ripples never show its edge, and keeps its transparency.
- **Scale**: the size of the shapes, or of the ripples. Higher gives smaller, busier shapes.
- **Warp**: how swirled and folded the shapes are. With an image, how far it's pulled about.
- **Contrast**: soft blends (low) or sharper bands of colour (high). Colours only.
- **Speed**: how fast it flows.

### Blurry blobs
Soft discs of colour that drift and swell.
- **Colours**: 1 to 5 colours.
- **Count**: how many blobs.
- **Size**: how big they are.
- **Softness**: a firm disc with a soft rim (low), or a glow that fades all the way out (high).
- **Drift**: how far they wander.
- **Speed**: how fast they wander.

### Soft fog
Low mist drifting sideways and changing shape.
- **Colour**: the colour of the fog.
- **Density**: how thick it is.
- **Scale**: the size of the wisps. Higher gives smaller, finer wisps.
- **Height**: how far up the frame it reaches. Above 1 it covers the whole frame.
- **Speed**: how fast it drifts, to the right or the left.

### Solid colour (as an overlay)
One flat colour over everything below. With **Multiply** or **Soft light** it tints or deepens the whole design.
- **Colour**: the tint colour.

## Light

### Light streaks
Thin lines of light with fading tails, travelling in lanes.
- **Colours**: 1 to 4 colours.
- **Angle**: the direction they travel. 0° is left to right, 90° is upwards.
- **Length**: how long each streak is.
- **Thickness**: how thick the lines are.
- **Density**: how many lanes there are.
- **Speed**: how fast they travel. Each lane varies a little around this.

### Aurora / silk waves
Ribbons of light rippling across the frame.
- **Look**:
  - **Silk** is a smooth ribbon with a sheen.
  - **Aurora** is a curtain of light with rays rising from a brighter lower edge.
- **Colours**: 1 to 4 colours.
- **Bands**: how many ribbons.
- **Position**: moves the ribbons up or down the frame.
- **Wave height**: how far they rise and fall.
- **Waves**: how many crests there are across the frame.
- **Thickness**: how thick each ribbon is.
- **Softness**: crisp edges (low) or edges that fade all the way out (high).
- **Speed**: how fast they ripple.

### Light rays
Shafts of light fanning out from a point, shimmering.
- **Colour**: the colour of the light.
- **Origin across / up**: where the rays come from. The point can be outside the frame.
- **Angle**: which way the fan points. 270° points straight down.
- **Spread**: how wide the fan is. 360° shines all round.
- **Rays**: how many shafts.
- **Reach**: how far the light travels before it fades.
- **Intensity**: how bright the rays are.
- **Speed**: how fast they shimmer.

### Bokeh
Large out-of-focus discs of light that drift and fade in and out. It also has the [particle settings](#particle-settings).
- **Shape**: round discs or hexagons, like a camera lens's blades.
- **Edge**: a brighter ring at the edge of each disc, as real bokeh often has.
- **Softness**: how soft the edge of each disc is.
- **Shimmer**: how much the discs flicker.

### Lens flare / light leak
- **Look**:
  - **Lens flare** is a bright source with a soft streak and a chain of ghost discs.
  - **Light leak** is a few large warm glows coming in from the sides.
- **Colours**: for a flare, the source's colour first, then the ghosts'. For a leak, one colour per glow.
- **Source across / up** (flare): where the light source sits.
- **Ghosts** (flare): how many ghost discs.
- **Streak** (flare): the strength of the horizontal streak through the source.
- **Glows** (leak): how many glows.
- **Size** (leak): how big each glow is.
- **Intensity**: how bright it all is.
- **Drift**: how far the source or glows wander.
- **Speed**: how fast they wander.

### Glow
Soft points of light, a bright core inside a wider halo: a candle's glow, the light behind a star, a lit window.
- **Arrangement**:
  - **Single** is one light.
  - **Row** spaces lights evenly between two points.
  - **Curve** hangs them between the two points with a dip in the middle, like a string of lights.
- **Across / Up**: where the light sits, or where a row or curve starts.
- **End across / End up** (row, curve): where the row or curve ends.
- **Lights** (row, curve): how many.
- **Sag** (curve): how far the middle dips. Below zero it arches up instead.
- **Colours**: the lights take the colours in turn. Each core is whiter than its halo.
- **Core size**: the size of the bright middle.
- **Halo size**: how far the soft light spreads, as a multiple of the core.
- **Intensity**: how bright it all is.
- **Flicker**: how much each light dims as it flickers. Each light flickers on its own, gently and irregularly.
- **Speed**: how fast the lights flicker. At 0 they hold steady.

## Shapes & lines

Crisp, glowing lines for a modern, graphic look. They suit a dark background, on **Screen**, with a little **Bloom** in **Final adjustments** (under **Whole design**, at the top of the layer list) to make them glow like neon.

### Shapes
Neon outlines: a shape drawn as a sharp line in a soft glow.
- **Shape**: circle, triangle, square, diamond, hexagon or cross.
- **Across / Up**: where its centre is.
- **Size**: how far it reaches from its centre to its corners.
- **Angle**: turns it.
- **Copies**: more outlines inside the first, each smaller by the **Spacing**.
- **Line width**, **Glow** and **Glow size**: how thick the sharp line is, and how bright and wide the soft light round it is.
- **Fill**: a faint wash of colour inside the outer outline.
- **Colours**:
  - **Around the outline** blends the colours round the shape.
  - **A copy each** gives each copy one colour in turn.
- **Movement**:
  - **Turn** rotates it. Each cycle turns it just far enough to look the same again: a sixth of a turn for a hexagon, a quarter for a square, a whole turn for a cross. The colours stay where they are while it turns.
  - **Breathe** swells and shrinks it a little. Copies follow one after another.
  - **Trace** sends a light round the outline, with a fading tail.
  - **Flow** moves the colours round the outline.
- **Speed**: cycles per minute, either way.

### Rings
Concentric glowing circles round a point, coloured from the centre outwards.
- **Across / Up**: where the centre is.
- **Spacing**: the distance between rings.
- **Reach**: how far out the rings go before they fade away.
- **Pattern**: solid rings, or **Dashed**, with the number of **Dashes** round each ring and their **Dash length**.
- **Line width**, **Glow** and **Glow size**: as for Shapes.
- **Colours**: from the centre to the reach.
- **Movement**:
  - **Outward** and **Inward** ripple the rings out from the centre or in towards it, one spacing per cycle.
  - **Turn** keeps the rings in place and turns their dashes, alternate rings opposite ways. Solid rings don't move.
- **Speed**: cycles per minute.

### Lines
Thin glowing lines, in one of three arrangements:
- **Arrangement**:
  - **Waves**: parallel lines, each a wave a little behind the one below it. **Height** and **Wavelength** shape the waves, **Twist** is how far each line's wave is behind the one below, and **Spread** is how tall the band of lines is.
  - **Contours**: the level lines of a slowly changing landscape, as on a map. **Scale** makes its hills and valleys smaller.
  - **Grid**: a **Floor** stretching away to a glowing horizon (**Horizon** is how high it is), or **Flat**. **Pulses** is how many of the lines have lights running along them.
- **Lines**: how many lines (waves), levels (contours), or lines across the height (grid).
- **Angle**: turns the waves or a flat grid.
- **Line width**, **Glow** and **Glow size**: as for Shapes.
- **Colours**: from bottom to top (waves), low to high (contours), near to far (grid).
- **Speed**: cycles per minute, either way. Each cycle the waves move on one wavelength, the contours change and come back, and the grid moves on one line (a floor towards you).

### Stage beams
Hard-edged beams of light from moving heads below or above the frame, sweeping through haze, like the lights in the room. Light rays are softer and fan out from one point.
- **From**: below or above the frame.
- **Beams**: how many, and **Spread**: how much of the width their lamps span.
- **Beam width**: how wide each beam opens, in degrees. **Reach**: how far it goes before fading. **Softness**: hard or soft edges.
- **Haze**: how much the haze the beams pass through breaks them up.
- **Intensity**: how bright they are.
- **Colours**: the beams take them in turn.
- **Sweep**: **Together**, **Mirrored** (opening and closing like a fan), **One after another** or **Crossing**, with the **Sweep angle** each way.
- **Speed**: sweeps per minute.

### Facets
The frame cut into flat-coloured cells. It can be the background.
- **Pattern**: **Stained glass**, low-poly **Triangles**, or long **Shards** running at the **Angle**.
- **Cell size**, and **Angle**: turns the pattern.
- **Lead lines**: dark lines between the cells, as in stained glass. 0 leaves them out.
- **Shading**: how much the cells' brightness varies. **Brightness**: how bright they are overall.
- **Colours**: each cell takes one.
- **Movement**: **Light behind** moves a soft light (its size is **Light size**) round behind the glass; **Colours shift** moves each cell's colour through the colours and back.
- **Speed**: cycles per minute.

### Halftone dots
A grid of round dots whose size follows a pattern, as in print.
- **Pattern**: soft **Noise**, a **Ripple** spreading out from a point (**Across** and **Up**), or straight **Waves** travelling in a **Direction**.
- **Spacing**: between dots. **Dot size**: the largest dot, as a share of the spacing.
- **Grid angle**: turns the grid (45° is the usual print angle).
- **Scale**: how many features, rings or waves fit the height.
- **Contrast**: 0 makes every dot the same; 1 lets the smallest vanish.
- **Colours**: from the small dots to the large.
- **Speed**: cycles per minute.

## Particles

### Particle settings
Snow, embers, dust, starfield, sprites and bokeh share these:
- **Density**: how many particles.
- **Size**: how big the nearest ones are.
- **Size variety**: all the same size (0), or a wide mix of sizes (1).
- **Depth**: flat (0), or far particles smaller, slower and dimmer for a sense of depth (1).
- **Direction**: which way they travel. 0° is left to right, 90° is upwards.
- **Sway**: how much they drift from side to side.
- **Lifetime** (where shown): how long each particle lives before it fades out and appears somewhere else.
- **Speed**: how fast they travel. 0 holds them in place, where the type allows it.

### Snow
Soft flakes falling on several depth planes, swaying as they go.
- **Softness**: hard-edged flakes (0), or flakes that fade from the middle (1).

### Embers
Small glowing sparks that rise, flicker and burn out.
- **Glow**: the strength of the glow around each spark.
- **Flicker**: how much they flicker as they burn.

### Dust
Tiny motes drifting slowly and catching the light.
- **Near blur**: how out of focus the nearest motes are: bigger, softer and fainter.
- **Shimmer**: how much they sparkle.

### Starfield
Points of light that twinkle and drift with parallax.
- **Glint**: a cross of light on the brightest stars.
- **Twinkle**: how much they twinkle.

### Sprites
Particles drawn from an image, such as a star, a holly sprig or a flake of gold foil.
- **Image**: the picture each particle uses: one from the built-in sprite library (see **Choosing an image**, below), or your own with **Import…**. Use one with a transparent background. For a shape you want to colour (a snowflake, a star, a silhouette), draw it in white: black art stays black.
- **Colour**: **Own colours** keeps the image as it is. **Tinted** multiplies the image by the layer's colours, so white takes them exactly and black stays black. A black shape barely shows on a dark design, and not at all on Screen, Add or Lighten. (A Picture's **One colour** recolours a shape of any colour.)
- **Flip horizontally** / **Flip vertically**: mirrors every sprite left to right, or top to bottom. The library's figures all face right, so Flip horizontally makes them face left. For a flock facing both ways, duplicate the layer and flip one copy.
- **Random turn**: every sprite upright (0), or each turned any way (1).
- **Spin**: how many turns a minute each sprite makes, some one way and some the other.
- **Shimmer**: how much they flicker.

## Images

### Picture
An image over the design, keeping its transparency: a logo, hand lettering, a sprig of holly, or a full-frame border.
- **Image**: the picture, from the built-in sprite library or your own with **Import…** (see **Choosing an image**, below). It's copied into the project.
- **Fit**: **Placed** lets you position it yourself. **Fill frame** covers the whole frame, which suits 16:9 artwork such as a border.
- **Across / Up** (placed): where its centre sits, from 0 to 1 across and up the frame.
- **Size** (placed): its height, in frame heights.
- **Rotation** (placed): turns it.
- **Flip horizontally** / **Flip vertically**: mirrors it left to right, or top to bottom. The library's figures all face right, so Flip horizontally makes them face left.
- **Colour**: **Original**, or **One colour** to paint the whole image one colour (white lettering in gold, say).
- **Movement**:
  - **Bob** moves it gently up and down.
  - **Drift** moves it in a small circle.
  - **Pulse** makes it grow and shrink slightly.
  - **Rock** tilts it either way.
- **Amount**: how much it moves.
- **Speed**: movement cycles per minute.

### Choosing an image
**Choose…** (or **Replace…**) on a Sprites or Picture layer opens the sprite library: white silhouettes of nativity figures and animals, stars, crosses, leaves, trees, snowflakes and full-frame hills. Search by name, subject or season ("shepherd", "lent", "christmas"), and click one to use it. **Import…**, beside the search, uses an image of your own instead.

- The library's images are free to use in anything you make, with no credit needed.
- Picking one copies it into your project, as Import… does, so the project opens on any computer. Picking the same one again reuses that copy.
- They're white, so they take a Picture's **One colour** or Sprites' **Tinted** colours exactly.
- The hills are full-frame artwork: picked for a Picture, they set **Fit** to **Fill frame**.

Until a Sprites, Picture or Image layer has its image, it isn't drawn, and its card in the layer list says **Choose an image** (or **Image missing**, if its image has gone from the project). An Image background without one is skipped as if hidden.

## Tips

- Keep the background dark and calm, and let the layers on top bring the light. White lyrics need contrast.
- Light, glows and particles usually look best on **Screen** or **Add**.
- **Bloom** (under Whole design, in Final adjustments) adds a glow round the bright parts of the whole picture: lines, lights and sparks. It leaves dark areas alone, so the background stays clean.
- **Lyrics** under the preview shows sample text over the design while you work (it's never exported), in your slides' font, with the text-safe dimming beside it.
- **Randomise** (the dice button) offers variations of your design, and only ones that stay dark enough for lyrics and don't flash.
- While an export runs, SundayLoops keeps the computer from going to sleep (the screen can still turn off). Closing a laptop's lid sends it to sleep anyway, so leave it open until a long export finishes. If the computer does sleep part way, the export stops with a message rather than carrying on with a broken file.
