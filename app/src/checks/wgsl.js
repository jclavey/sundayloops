// WGSL loading for the spike.
//
// 1. `//#include "file"` lines are replaced by the file (each file once), since
//    WGSL has no includes.
// 2. The settings struct bound at @binding(3) is read from the source and its
//    layout worked out with WGSL's uniform layout rules, so settings can be
//    filled by name as the Metal renderer does from reflection. WebGPU has no
//    reflection API, so this small parser stands in for it.

const cache = new Map();

async function fetchText(path) {
  if (!cache.has(path)) cache.set(path, fetch(path).then((r) => {
    if (!r.ok) throw new Error(`${path}: ${r.status}`);
    return r.text();
  }));
  return cache.get(path);
}

export async function loadWGSL(file, replacements = {}, seen = new Set()) {
  if (seen.has(file)) return "";
  seen.add(file);
  const text = await fetchText(`shaders/${file}`);
  const parts = [];
  for (const line of text.split("\n")) {
    const m = line.match(/^\s*\/\/#include "([^"]+)"/);
    parts.push(m ? await loadWGSL(m[1], {}, seen) : line);
  }
  let out = parts.join("\n");
  for (const [k, v] of Object.entries(replacements)) out = out.replaceAll(k, v);
  return out;
}

const scalarTypes = { f32: [4, 4], u32: [4, 4], i32: [4, 4], vec2f: [8, 8], vec3f: [16, 12], vec4f: [16, 16] };

/// Members of `struct name { ... }` with offsets, by WGSL's uniform layout rules.
export function structLayout(source, name) {
  const m = source.match(new RegExp(`struct\\s+${name}\\s*\\{([^}]*)\\}`));
  if (!m) throw new Error(`struct ${name} not found`);
  const members = [];
  let offset = 0, maxAlign = 4;
  for (const raw of m[1].split(/\r?\n/)) {  // CRLF too (a Windows checkout)
    const line = raw.replace(/\/\/.*$/, "").trim().replace(/,$/, "");
    if (!line) continue;
    const mm = line.match(/^(\w+)\s*:\s*(.+)$/);
    if (!mm) throw new Error(`can't read member "${line}"`);
    const [, mname, type] = mm;
    let align, size, count = 0, elem = type;
    const arr = type.match(/^array<\s*(\w+)\s*,\s*(\d+)\s*>$/);
    if (arr) {
      elem = arr[1]; count = +arr[2];
      const [a] = scalarTypes[elem];
      align = Math.max(16, a);              // uniform arrays: 16-byte stride
      size = count * Math.max(16, scalarTypes[elem][1]);
    } else {
      if (!scalarTypes[type]) throw new Error(`unsupported type ${type}`);
      [align, size] = scalarTypes[type];
    }
    offset = Math.ceil(offset / align) * align;
    members.push({ name: mname, type: elem, offset, count });
    offset += size;
    maxAlign = Math.max(maxAlign, align);
  }
  return { name, members, size: Math.ceil(offset / 16) * 16 };
}

/// The struct at @binding(3) of group 0: the layer's settings.
export function settingsLayout(source) {
  const m = source.match(/@group\(0\)\s*@binding\(3\)\s*var<uniform>\s*\w+\s*:\s*(\w+)/);
  if (!m) throw new Error("no settings struct at binding 3");
  return structLayout(source, m[1]);
}

/// Fills the struct from settings by name. Returns the bytes and any problems:
/// members with no setting (as `layerTypesMatchTheirShaders` checks in Swift).
export function pack(layout, values) {
  const buf = new ArrayBuffer(layout.size);
  const dv = new DataView(buf);
  const problems = [];
  for (const mem of layout.members) {
    const v = values[mem.name];
    if (v === undefined) { problems.push(`member ${mem.name} has no setting`); continue; }
    if (mem.count) {
      v.slice(0, mem.count).forEach((c, i) => c.forEach((x, j) => dv.setFloat32(mem.offset + i * 16 + j * 4, x, true)));
    } else if (mem.type === "f32") dv.setFloat32(mem.offset, v, true);
    else if (mem.type === "u32") dv.setUint32(mem.offset, v, true);
    else if (mem.type === "i32") dv.setInt32(mem.offset, v, true);
    else problems.push(`member ${mem.name}: can't fill ${mem.type}`);
  }
  return { bytes: buf, problems };
}
