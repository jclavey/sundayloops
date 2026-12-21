// The assistant's tools as they describe themselves (AssistantTools.swift's
// `tools` and `instructions`, word for word but for how the app is reached).
// Plain data, with no app code, so the relay's built-in copy
// (src-tauri/assistant-tools.json) can be generated from it: see
// tests/assistant-specs.test.ts.

import { blendModes } from "../core/declarations";
import { schemes } from "../core/palettes";
import { frameRates, resolutionSize, type Resolution } from "../core/project";
import { strengths } from "../core/randomiser";
import { maxDurationLimit, minDuration } from "../core/solver";

export type Json = null | boolean | number | string | Json[] | { [k: string]: Json };

export interface ToolSpec { name: string; description: string; inputSchema: Json }

export const serverName = "sundayloops";

export const instructions = `SundayLoops builds seamlessly looping motion backgrounds (mp4) that play behind song lyrics in \
presentation software. A project is a stack of layers: one background (layer 0), then effects and \
particles composited on top in order. Every layer loops; the loop length is chosen by the loop solver \
from the layers' speeds and the loop settings, so it changes as layers change.

Typical use: open_project, or create_project (from a preset in list_presets is a quick start); list_layer_types to see what's available and each \
setting's range; add_layer and update_layer to build the look; render_still to see it (do look, at a \
few phases); show_motion to judge the motion, which stills can't show; check before export; export. Keep \
backgrounds dark and calm so white lyrics stay readable. randomise gives checked variations of the design; \
set_text_safe dims where the lyrics go, and render_still with lyrics draws sample lyrics there (in the \
user's slide font, if you know it) to judge readability. To make a variant, save_as a copy first, so the \
original is kept. export with preview gives the person a small file to watch. Changes aren't saved by \
themselves: save writes them to the project's file when the design is done (export doesn't need it).

Practical tips:
- File size: a slow layer (fog, for example) can make the solver pick a long loop. To keep files small, \
set a maximum with set_loop max_duration (20 is a good default), which still lets the solver pick a \
shorter length that fits, or lock the exact length with locked_duration. Either way the solver adjusts \
each layer's speed to fit, and refuses if a speed would go too far past its limit.
- Calmer or livelier: set_loop motion_intensity scales every layer's speed at once (0 to 2; each \
layer stays within its own speed range, so at 0 most are still, snow and streaks keep their slowest, and \
particles keep fading in and out), rather than changing each layer.
- Frame rate: 30 fps is fine for ProPresenter and about half the size of 60 (set_export fps).
- Colour: screen and add blends lighten towards the colour underneath, so gold over green can turn \
olive. Lighten blend keeps a light's own colour while still never darkening (gold glows over green); \
normal blend keeps it too, and can darken.

The tools work on the project open in the SundayLoops app, which opens if it isn't running: changes show \
live in its preview and each can be undone there, and open_project and create_project open the file in the app. \
When the app has just opened it shows its start screen, with no project: use open_project or create_project first.

Changes are refused, with the reasons, if a value is outside its range, a layer is in the wrong place, \
the loop solver would push a speed past its limit, the result is too bright for lyrics on top, or it \
would flash. Read the reason and correct the request. Locked layers can't be changed: ask the user.`;

export const varieties = ["shorter", "balanced", "longer"] as const;
export const qualities = ["standard", "high", "maximum"] as const;
export const textSafeAreas = ["off", "centre", "lowerThird"] as const;
export const resolutions = (Object.keys(resolutionSize) as Resolution[]);
const uint32Max = 0xffffffff;

const layerRef: Json = {
  type: ["integer", "string"],
  description: "The layer: its index in the stack (0 is the background), its id, or its name",
};

const layerFields: Record<string, Json> = {
  name: { type: "string", description: "Name shown in the layer list" },
  settings: {
    type: "object",
    description: "Setting values by id, as list_layer_types gives them: numbers, choice ids (strings), colours as lists of hex strings, toggles as booleans. Settings left out keep their values.",
    additionalProperties: true,
  },
  opacity: { type: "number", minimum: 0, maximum: 1 },
  blend_mode: { type: "string", enum: blendModes.map((b) => b.id),
    description: "How the layer combines with those below. screen and add brighten (good for light, particles and glows) but tint towards the colour underneath; lighten brightens and keeps the layer's own colour (gold glows over green); multiply darkens; softLight adds contrast" },
  seed: { type: "integer", minimum: 0, maximum: uint32Max,
    description: "Random seed for the layer's pattern. A different seed gives a different arrangement of the same look" },
  visible: { type: "boolean" },
};

const schema = (properties: Record<string, Json>, required: string[] = []): Json =>
  ({ type: "object", properties, required, additionalProperties: false });

const spec = (name: string, description: string, inputSchema: Json): ToolSpec => ({ name, description, inputSchema });

export const tools: readonly ToolSpec[] = [
  spec("open_project", "Open a SundayLoops project (a .sundayloop file) for the other tools to work on. Returns the project, as get_project.",
    schema({ path: { type: "string", description: "Path to the .sundayloop file" } }, ["path"])),
  spec("create_project", "Create a new project file, with just a background layer or from a preset, and open it. Without a preset it starts with the palette chosen for new projects (see list_palettes). Refuses to replace an existing file.",
    schema({
      path: { type: "string", description: "Where to save it, ending .sundayloop. The project is named after its file (the name export file names use)" },
      background: { type: "string", description: "Layer type id for the background (see list_layer_types; default gradient)" },
      settings: layerFields.settings,
      preset: { type: "string", description: "Start from this project preset (an id from list_presets) instead of a bare background" },
    }, ["path"])),
  spec("save", "Save the open project to its file, as File › Save does in the app, which doesn't save changes by itself. An untitled project has no file yet: use save_as.",
    schema({})),
  spec("save_as", "Save a copy of the open project to a new file, with the images it uses, and open the copy (unless open is false), so variants can start from a copy. The original file is left as it was.",
    schema({
      path: { type: "string", description: "Where to save the copy, ending .sundayloop. The copy is named after its file" },
      open: { type: "boolean", description: "Go on working on the copy (default true); false leaves the original open" },
    }, ["path"])),
  spec("get_project", "The open project: every layer with all its settings, the loop settings and the length the loop solver chose, export settings, and any limits the project already breaks.",
    schema({})),
  spec("list_layer_types", "The layer types: what each looks like, whether it can be the background or go above it, how it moves and loops, and every setting with its range, choices, unit and default.",
    schema({ types: { type: "array", items: { type: "string" }, description: "Only these type ids (default: all)" } })),
  spec("add_layer", "Add a layer above the background, of a type or from one of the user's layer presets. Returns its index and id.",
    schema({ ...layerFields,
      type: { type: "string", description: "Layer type id (see list_layer_types)" },
      preset: { type: "string", description: "Instead of type: a layer preset id from list_presets" },
      position: { type: "integer", minimum: 1, description: "Stack index to insert at: 1 is just above the background. Default: the top" },
    })),
  spec("update_layer", "Change a layer: its settings, name, opacity, blend mode, seed or visibility, or its type (settings both types share, such as colours, are kept). Locked layers can't be changed.",
    schema({ ...layerFields, layer: layerRef, type: { type: "string", description: "Change to this layer type id" } }, ["layer"])),
  spec("remove_layer", "Remove a layer. The background and locked layers can't be removed.",
    schema({ layer: layerRef }, ["layer"])),
  spec("move_layer", "Move a layer up or down the stack. Nothing goes below the background.",
    schema({ layer: layerRef, position: { type: "integer", minimum: 1, description: "New stack index: 1 is just above the background" } }, ["layer", "position"])),
  spec("set_loop", "Loop length and motion settings. By default the loop solver picks a length near the variety's target (shorter 10s, balanced 20s, longer 30s) that fits every layer's speed. A maximum length keeps it at or under that many seconds; locking the length fixes it exactly (and wins over a maximum). Both adjust speeds to fit where needed. Motion intensity scales every layer's speed.",
    schema({
      variety: { type: "string", enum: [...varieties] },
      locked_duration: { type: ["number", "null"], description: `Fix the loop to this many seconds (${minDuration} to ${maxDurationLimit}); null to unlock` },
      max_duration: { type: ["number", "null"], description: `Keep the loop at or under this many seconds (${minDuration} to ${maxDurationLimit}); null for no maximum` },
      motion_intensity: { type: "number", description: "Scales every layer's speed, 0 (as still as each layer allows) to 2 (livelier); 1 is as set. Each layer stays within its own speed range." },
    })),
  spec("set_export", "Export settings: resolution, frame rate and quality (bitrate).",
    schema({
      resolution: { type: "string", enum: resolutions.map((r) => String(resolutionSize[r][1])) },
      fps: { type: "integer", enum: [...frameRates] },
      quality: { type: "string", enum: [...qualities] },
    })),
  spec("list_palettes", "The palettes: built-in (general and church seasons) and the user's own saved ones, each from dark to light; which one new projects start with; and the schemes for random palettes.",
    schema({})),
  spec("save_palette", "Save a palette under a name (a brand's colours, say, \"CCD Christmas 2026\"), so it can be used again by name in set_palette and in the app's palette menu. Saves the open project's palette unless colors are given.",
    schema({
      name: { type: "string" },
      colors: { type: "array", items: { type: "string" }, minItems: 3, maxItems: 5, description: "Hex colours, dark to light (default: the open project's palette)" },
      replace: { type: "boolean", description: "Replace a saved palette of the same name (default false)" },
      for_new_projects: { type: "boolean", description: "Also make new projects (without a preset) start with it" },
    }, ["name"])),
  spec("set_palette", "Set the project palette: 3 to 5 colours, from dark to light by convention. Layers whose colours are \"palette\" follow it, each taking the colours its setting picks (backgrounds the darkest, particles and light the lightest), so this recolours them. Give exactly one of colors, preset, random or from_image.",
    schema({
      colors: { type: "array", items: { type: "string" }, minItems: 3, maxItems: 5, description: "Hex colours, dark to light" },
      preset: { type: "string", description: "A palette from list_palettes, built-in or saved: its id or name" },
      random: { type: "object", description: "A harmonious random palette: {\"seed\": integer, \"scheme\": analogous | complementary | triadic | monochrome}; both optional",
        properties: { seed: { type: "integer" }, scheme: { type: "string", enum: [...schemes] } } },
      from_image: { type: "string", description: "Path to an image to take the main colours from" },
    })),
  spec("set_grade", "The final grade, over the whole picture: brightness (stops, -1 to 1), contrast (-0.5 to 0.5), saturation (-1 greyscale to 1), a tint colour and its amount (0 to 1), vignette (0 to 1, darkens the edges, which also helps lyrics stand out) with the colour it fades towards (black by default), and bloom (0 to 1, a glow round the bright parts, as neon lines and lights have) with its size (0 tight to 1 wide). Values left out are kept; all zero is no change.",
    schema({
      brightness: { type: "number", minimum: -1, maximum: 1 },
      contrast: { type: "number", minimum: -0.5, maximum: 0.5 },
      saturation: { type: "number", minimum: -1, maximum: 1 },
      tint: { type: "string", description: "Hex colour" },
      tint_amount: { type: "number", minimum: 0, maximum: 1 },
      vignette: { type: "number", minimum: 0, maximum: 1 },
      vignette_color: { type: "string", description: "What the edges fade towards: a hex colour (\"#000000\", black, is the default), or \"palette\" for the palette's darkest" },
      bloom: { type: "number", minimum: 0, maximum: 1, description: "Glow added round the bright parts of the picture (lines, lights); 0 is off" },
      bloom_size: { type: "number", minimum: 0, maximum: 1, description: "How far the bloom spreads: 0 tight, 1 wide (default 0.4)" },
      reset: { type: "boolean", description: "Start from no change before applying the others" },
    })),
  spec("set_text_safe", "Text-safe dimming: darkens the area where the lyrics go, with soft edges, so they stay readable. Part of the final grade.",
    schema({
      area: { type: "string", enum: [...textSafeAreas], description: "centre (a soft oval over the middle), lowerThird (a soft band across the bottom third) or off" },
      amount: { type: "number", minimum: 0, maximum: 1, description: "How much to darken it: 1 takes off 70% of the light (default 0.5)" },
    })),
  spec("randomise", "Randomise the design: new seeds and settings moved from their current values, keeping the layer types. subtle (default) keeps the look; balanced also turns the palette's hues a little; bold moves settings further, may change choices, and takes a new random palette. Locked layers are left alone. Variations that break a limit, are too bright or flash are skipped. Returns the seed, which reproduces it from the same project.",
    schema({
      strength: { type: "string", enum: [...strengths] },
      layer: { type: ["integer", "string"], description: "Only this layer (index, id or name); the palette is kept" },
      seed: { type: "integer", minimum: 1, maximum: uint32Max },
    })),
  spec("list_presets", "Presets: built-in designs to start a project from (create_project's preset), and the user's own project and layer presets (a layer preset adds with add_layer's preset).",
    schema({})),
  spec("save_preset", "Save the open project, or one of its layers (not the background), as one of the user's presets, which then appears in the app's preset gallery.",
    schema({
      name: { type: "string" },
      layer: { type: ["integer", "string"], description: "Save just this layer (index, id or name)" },
      replace: { type: "boolean", description: "Replace a preset of the same name (default false)" },
    }, ["name"])),
  spec("render_still", "Render frames of the open project as PNG images, to see what it looks like. Phase 0 is the start of the loop and 1 the end (the same as 0). Look at a few phases to see the motion.",
    schema({
      phases: { type: "array", items: { type: "number", minimum: 0, maximum: 1 }, maxItems: 4, description: "Points in the loop, from 0 to 1 (default [0])" },
      height: { type: "integer", minimum: 108, maximum: 1080, description: "Image height in pixels, 16:9 (default 540)" },
      lyrics: { type: ["boolean", "object"],
        description: "Draw sample lyrics over the stills, as the app's Lyrics button does, to judge readability: white with a soft shadow, where the text-safe area is (the middle if it's off). Never exported. true for the standard sample, or an object to choose",
        properties: {
          text: { type: "string", description: "The lines, separated by \\n; long ones wrap (default: two lines of Amazing Grace)" },
          font: { type: "string", description: "An installed font family (\"Avenir Next\", drawn semibold where it has one). Default: the system font, semibold" },
          size: { type: "number", minimum: 20, maximum: 160, description: "Points on a 1080p slide, as presentation software counts them (default 65)" },
          area: { type: "string", enum: ["centre", "lowerThird"], description: "Where to put them (default: the text-safe area)" },
        } },
    })),
  spec("show_motion", "See the motion, which stills can't show: a filmstrip of frames a short time apart in one image (left to right, then down, each labelled with its time), and speeds measured from rendered frames for each layer and the whole project: how fast and which way things travel (frame heights per second), the largest step between frames, and how much the picture changes. Use it to judge whether the motion is calm enough and to compare layers. The person can also watch a low-resolution preview: export with preview true.",
    schema({
      layer: { type: ["integer", "string"], description: "Show just this layer on its own (index, id or name); the numbers still cover every layer" },
      start: { type: "number", minimum: 0, maximum: 1, description: "Where in the loop the filmstrip starts, 0 to 1 (default 0)" },
      frames: { type: "integer", minimum: 4, maximum: 12, description: "How many frames (default 8)" },
      interval: { type: "number", minimum: 0.01, maximum: 5, description: "Seconds between frames, rounded to whole frames. Default: chosen so the fastest parts move about 3% of the frame height between frames" },
      height: { type: "integer", minimum: 90, maximum: 360, description: "Height of each frame in pixels (default 180)" },
    })),
  spec("check", "Run the checks: every layer and the whole project loop with no visible join and no jump in speed at it; the setting limits; and brightness (lyrics stay readable) and flashing over the whole loop. Takes a few seconds.",
    schema({})),
  spec("export", "Export the loop as H.264 mp4 with the export settings, then check the file (frames, timing, the join). Can take a minute for long loops at 1080p60.",
    schema({
      path: { type: "string", description: "Output .mp4. Default: beside the project, named like \"Name 1080p60 20s.mp4\"" },
      overwrite: { type: "boolean", description: "Replace an existing file (default false)" },
      preview: { type: "boolean", description: "A small preview for the person to watch instead (540p, 30 fps, the whole loop), named like \"Name preview 20s.mp4\". The project's export settings are left as they are" },
    })),
  spec("list_sprites", "The built-in sprite library: white silhouettes on transparent backgrounds (nativity figures and animals, stars, crosses, leaves, trees, snowflakes, and full-frame hills), free to use in anything made with them. \
Each has an id, name, category, tags (seasons and subjects), the layer types it suits (best first) and, for full-frame artwork, fit \"fill\" (for a picture layer with fit \"fill\"). \
Copy one into the project with import_image sprite. Every figure faces right: set flipHorizontal on its layer to face it left. Being white, they take a picture layer's One colour or a sprites layer's Tinted colours exactly.",
    schema({
      query: { type: "string", description: "Only sprites whose name, tags or category have words starting with each word of this, such as \"sheep\" or \"christmas star\"" },
      category: { type: "string", description: "Only this category, such as nativity, celestial, easter, nature, winter or scenery" },
    })),
  spec("import_image", "Copy an image (PNG, JPEG, WebP, SVG...) into the project's assets, scaled down if over 4096 pixels, or a sprite from the built-in library (list_sprites). Returns the file name to use as an image setting's value, as in the image layer type. \
Silhouettes and other shapes meant to be recoloured should be white on a transparent background: a sprites layer's Tinted colouring multiplies, so white takes the tint exactly (black too, on normal blend) but black art stays black. A picture layer's One colour treatment recolours a shape of any colour.",
    schema({
      path: { type: "string", description: "Path to the image" },
      sprite: { type: "string", description: "Instead of path: a sprite id from list_sprites" },
    })),
];

/** JSON as Swift's JSONEncoder writes it with sorted keys (and, pretty, its " : " and two-space indent). */
export function stringify(v: Json | undefined, pretty = false): string {
  const out = (x: Json | undefined, indent: string): string => {
    if (x === null || x === undefined) return "null";
    if (typeof x === "number") return Number.isFinite(x) ? JSON.stringify(x) : "null";
    if (typeof x !== "object") return JSON.stringify(x).replace(/\\\//g, "/");
    const inner = indent + "  ";
    if (Array.isArray(x)) {
      if (x.length === 0) return "[]";
      const items = x.map((y) => out(y, inner));
      return pretty ? `[\n${items.map((s) => inner + s).join(",\n")}\n${indent}]` : `[${items.join(",")}]`;
    }
    const keys = Object.keys(x).filter((k) => x[k] !== undefined).sort();
    if (keys.length === 0) return "{}";
    const items = keys.map((k) => `${JSON.stringify(k)}${pretty ? " : " : ":"}${out(x[k], inner)}`);
    return pretty ? `{\n${items.map((s) => inner + s).join(",\n")}\n${indent}}` : `{${items.join(",")}}`;
  };
  return out(v, "");
}

/** The relay's built-in copy: everything it answers without the app. */
export function relayTools(): string {
  return stringify({ name: serverName, instructions, tools: tools.map((t) => ({ ...t })) as unknown as Json }, true) + "\n";
}
