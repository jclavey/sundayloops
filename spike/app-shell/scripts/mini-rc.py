#!/usr/bin/env python3
"""A stand-in for llvm-rc, for building the Windows spike on an Intel Mac.

LLVM publishes no prebuilt Intel Mac tools and Homebrew would build it from
source (hours), so this compiles just what Tauri's resource script holds (as
tauri-winres writes it): VERSIONINFO, one ICON from an .ico file, and an
inline manifest (type 24). It writes a standard .res file, which lld-link
links in. It is called by embed-resource as
    llvm-rc /fo <out> /C 65001 /no-preprocess -- <preprocessed.rc>
and answers "/?" like llvm-rc so embed-resource accepts it.
"""

import re
import struct
import sys


def usage():
    print("OVERVIEW: Resource Converter (SundayLoops mini-rc, a stand-in for llvm-rc)")
    print("  /fo <file>  /C <codepage>  /no-preprocess")


def res_entry(rtype, name, data, flags=0x1030, lang=0x0409):
    def ident(v):
        return struct.pack("<HH", 0xFFFF, v) if isinstance(v, int) else (v.upper() + "\0").encode("utf-16-le")
    head = ident(rtype) + ident(name)
    head += b"\0" * (-len(head) % 4)
    head += struct.pack("<IHHII", 0, flags, lang, 0, 0)
    out = struct.pack("<II", len(data), 8 + len(head)) + head + data
    return out + b"\0" * (-len(out) % 4)


def wstr(s):
    return (s + "\0").encode("utf-16-le")


def pad4(b):
    return b + b"\0" * (-len(b) % 4)


def vs_node(key, value=b"", value_len=0, text=False, children=b""):
    """A VS_VERSIONINFO block: wLength, wValueLength, wType, the key, then the value and children, each 4-aligned."""
    node = pad4(struct.pack("<HHH", 0, value_len, 1 if text else 0) + wstr(key))
    node += (pad4(value) if value else b"") + children
    return struct.pack("<H", len(node)) + node[2:]


def version_info(src):
    nums = {}
    for key in ("FILEVERSION", "PRODUCTVERSION"):
        m = re.search(rf"^{key}\s+([\d\s,]+)$", src, re.M)
        parts = [int(x) for x in m.group(1).replace(" ", "").split(",")] if m else [0, 0, 0, 0]
        nums[key] = ((parts[0] << 16) | parts[1], (parts[2] << 16) | parts[3])
    def num(key, default=0):
        m = re.search(rf"^{key}\s+(0x[0-9a-fA-F]+|\d+)\s*$", src, re.M)
        return int(m.group(1), 0) if m else default
    fixed = struct.pack("<13I", 0xFEEF04BD, 0x00010000, *nums["FILEVERSION"], *nums["PRODUCTVERSION"],
                        num("FILEFLAGSMASK", 0x3F), num("FILEFLAGS"), num("FILEOS", 0x40004),
                        num("FILETYPE", 1), num("FILESUBTYPE"), 0, 0)
    block = re.search(r'BLOCK "StringFileInfo"\s*\{\s*BLOCK "([0-9a-fA-F]{8})"\s*\{(.*?)\}', src, re.S)
    strings = b""
    if block:
        for k, v in re.findall(r'VALUE\s+"((?:[^"]|"")*)",\s*"((?:[^"]|"")*)"', block.group(2)):
            v = v.replace('""', '"')
            strings += vs_node(k.replace('""', '"'), wstr(v), len(v) + 1, text=True)
        table = vs_node(block.group(1), children=strings, text=True)
        strings = vs_node("StringFileInfo", children=table, text=True)
    var = b""
    m = re.search(r'VALUE\s+"Translation",\s*(0x[0-9a-fA-F]+|\d+),\s*(0x[0-9a-fA-F]+|\d+)', src)
    if m:
        t = struct.pack("<HH", int(m.group(1), 0), int(m.group(2), 0))
        var = vs_node("VarFileInfo", children=vs_node("Translation", t, 4), text=True)
    return vs_node("VS_VERSION_INFO", fixed, len(fixed), children=strings + var)


def icon_entries(ico_path, group_id):
    ico = open(ico_path, "rb").read()
    _, kind, count = struct.unpack_from("<HHH", ico, 0)
    if kind != 1:
        raise SystemExit(f"mini-rc: {ico_path} isn't an icon file")
    out, group = b"", struct.pack("<HHH", 0, 1, count)
    for i in range(count):
        w, h, colors, res, planes, bits, size, offset = struct.unpack_from("<BBBBHHII", ico, 6 + 16 * i)
        out += res_entry(3, i + 1, ico[offset:offset + size], flags=0x1010)
        group += struct.pack("<BBBBHHIH", w, h, colors, res, planes, bits, size, i + 1)
    return out + res_entry(14, group_id, group, flags=0x1030)


def rc_string(lit):
    return lit.replace('""', '"')


def compile_rc(src, base):
    src = "\n".join(l for l in src.splitlines() if not l.lstrip().startswith("#"))
    out = res_entry(0, 0, b"", flags=0, lang=0)          # the empty first entry every .res starts with
    if re.search(r"^\s*1\s+VERSIONINFO", src, re.M):
        vi = src[re.search(r"^\s*1\s+VERSIONINFO", src, re.M).start():]
        out += res_entry(16, 1, version_info(vi))
    for name, path in re.findall(r'^\s*(\d+)\s+ICON\s+"([^"]+)"', src, re.M):
        out += icon_entries(path if path.startswith("/") else f"{base}/{path}", int(name))
    m = re.search(r"^\s*1\s+24\s*\{(.*?)^\}", src, re.M | re.S)
    if m:
        text = "".join(rc_string(s) for s in re.findall(r'"((?:[^"]|"")*)"', m.group(1)))
        out += res_entry(24, 1, text.encode("utf-8"))
    return out


def main(argv):
    if not argv or "/?" in argv or "-h" in argv or "--help" in argv:
        usage()
        return 0
    out, inp, i = None, None, 0
    while i < len(argv):
        a = argv[i]
        if a.lower() in ("/fo", "-fo"):
            out = argv[i + 1]; i += 2; continue
        if a.lower() in ("/c", "-c", "/l", "-l", "/i", "-i", "/d", "-d"):
            i += 2; continue
        if a == "--":
            inp = argv[i + 1]; i += 2; continue
        if a.startswith("/") or a.startswith("-"):
            i += 1; continue
        inp = a; i += 1
    if not out or not inp:
        print("mini-rc: need /fo <out> and an input file", file=sys.stderr)
        return 1
    import os
    src = open(inp, encoding="utf-8-sig").read()
    open(out, "wb").write(compile_rc(src, os.path.dirname(os.path.abspath(inp))))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
