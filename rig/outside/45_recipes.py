# timeout 240
"""Building a show from our console code: patch, group, preset, phaser, layout, sequence, bitmap."""
import struct
import zlib

from recipe import run
from td import connect

td = connect()


def png(w, h):
    raw = b"".join(b"\0" + b"".join(bytes((255 * x // w, 255 * y // h, 128)) for x in range(w)) for y in range(h))
    c = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return b"\x89PNG\r\n\x1a\n" + c(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + c(b"IDAT", zlib.compress(raw)) + c(b"IEND", b"")


open("C:/rig/files/rig_test.png", "wb").write(png(16, 4))


def patch(fid, uni, tag):
    dim, aura = "'dimmer'", "'mac aura'"
    find = "local ft for _, f in ipairs(Patch().FixtureTypes:Children()) do if f.name:lower() == %s then ft = f end end if not ft then return 'no type' end "
    add = find + "return AddFixtures{mode = ft.DMXModes[1], amount = 1, fid = '%d', name = '%s', patch = {'%d.%03d'}}"
    s = [
        ("destination", "return dest()"),
        ("Cmd cd Root", "return Cmd('ChangeDestination Root'), dest()"),
        ("Cmd cd Patch", "return Cmd('ChangeDestination \"ShowData\".\"Patch\"'), dest()", 0.4),
        ("cd FixtureTypes", "return Cmd('ChangeDestination \"FixtureTypes\"'), dest()"),
        ("import dimmer if missing", "for _, f in ipairs(Patch().FixtureTypes:Children()) do if f.name:lower() == 'dimmer' then return 'there' end end "
         "return Cmd('Import ' .. kids(Patch().FixtureTypes) + 1 .. ' /File \"generic@dimmer.pxml\" /Path \"' .. GetPath(Enums.PathType.GrandMA2Library):gsub('\\\\', '/') .. '\"')", 0.5),
        ("import aura if missing", "for _, f in ipairs(Patch().FixtureTypes:Children()) do if f.name:lower() == 'mac aura' then return 'there' end end "
         "return Cmd('Import ' .. kids(Patch().FixtureTypes) + 1 .. ' /File \"martin@mac aura.pxml\" /Path \"' .. GetPath(Enums.PathType.GrandMA2Library):gsub('\\\\', '/') .. '\"')", 0.5),
        ("cd Root", "return Cmd('ChangeDestination Root'), dest()", 0.4),
        ("cd Patch", "return Cmd('ChangeDestination \"ShowData\".\"Patch\"'), dest()", 0.4),
        ("cd Stages.Stage 1.Fixtures", "return Cmd('ChangeDestination \"Stages\".\"Stage 1\".\"Fixtures\"'), dest()", 0.4),
    ]
    for n in range(4):
        s.append((f"AddFixtures {fid + n}", add % (aura, fid + n, f"{tag} {n + 1}", uni, 1 + n * 20)))
    s += [
        ("cd Root (commit)", "return Cmd('ChangeDestination Root'), dest()", 0.6),
        ("read back", f"local t = {{}} for n = {fid}, {fid + 3} do local f = at('Fixture ' .. n) t[#t+1] = f and {{f.name, show(f, 'Patch'), show(f, 'Mode')}} or 'missing' end return t"),
    ]
    return s


def build(b, fid):
    rng = f"Fixture {fid} Thru {fid + 3}"
    return [
        ("select", f"return Cmd('ClearAll'), Cmd('{rng}'), SelectionCount()"),
        ("store group", f"return Cmd('Store Group {b} \"Rig {b}\" /NoConfirmation'), at('Group {b}'), at('Group {b}') and at('Group {b}').name"),
        ("group appearance", f"local r = Cmd('Store Appearance {b} \"Rig {b}\" /NoConfirmation') local a = at('Appearance {b}') "
         f"if a then a:Set('BackRGBA', 'FF8000FF') end return r, show(a, 'BackRGBA'), Cmd('Assign Appearance {b} At Group {b}'), show(at('Group {b}'), 'Appearance')"),
        ("colour in the programmer", "return Cmd('Attribute \"ColorRGB_R\" At 100'), Cmd('Attribute \"ColorRGB_G\" At 0'), Cmd('Attribute \"ColorRGB_B\" At 0')"),
        ("store preset 4", f"return Cmd('Store Preset 4.{b} \"Red {b}\" /Selective /NoConfirmation'), at('Preset 4.{b}'), at('Preset 4.{b}') and at('Preset 4.{b}').name"),
        ("what's in it", f"local d = GetPresetData(at('Preset 4.{b}'), false, false) local n = 0 for _ in pairs(d or {{}}) do n = n + 1 end return n"),
        ("clear", "return Cmd('ClearAll')"),
        ("dimmer phaser", f"return Cmd('Group {b}'), Cmd('Attribute \"Dimmer\" At 100'), Cmd('Step 2'), Cmd('Attribute \"Dimmer\" At 0'), "
         "Cmd('Step 1'), Cmd('Attribute \"Dimmer\" At Phase 0 Thru 270'), Cmd('Attribute \"Dimmer\" At Speed 60')"),
        ("its steps", "local u = GetUIChannelIndex(SelectionFirst(), GetAttributeIndex('Dimmer')) local p = GetProgPhaser(u, false) return p"),
        ("store phaser preset 21", f"return Cmd('Store Preset 21.{b} \"Chase {b}\" /NoConfirmation'), at('Preset 21.{b}') and at('Preset 21.{b}').name"),
        ("sequence with 2 cues", f"return Cmd('ClearAll'), Cmd('Group {b} At 100'), Cmd('Store Sequence {b} Cue 1 \"Up\" /NoConfirmation'), Cmd('Group {b} At 0'), "
         f"Cmd('Store Sequence {b} Cue 2 \"Down\" /NoConfirmation'), Cmd('Label Sequence {b} \"Rig {b}\"'), Cmd('ClearAll')"),
        ("sequence read back", f"local t = {{}} for i, c in ipairs(at('Sequence {b}'):Children()) do t[i] = {{c.no, c.name}} end return at('Sequence {b}').name, t"),
        ("on an executor", f"return Cmd('Assign Sequence {b} At Page 1.{200 + b % 10}'), GetExecutor({200 + b % 10})"),
        ("macro", f"local r = Cmd('Store Macro {b} \"Rig {b}\" /NoConfirmation') local m = at('Macro {b}') local l = m and m:Append() if l then l:Set('Command', 'Go+ Sequence {b}') end return r, m, l and show(l, 'Command')"),
        ("layout", f"return Cmd('Assign Group {b} At Layout {b}'), Cmd('Assign Sequence {b} At Layout {b}'), Cmd('Assign {rng} At Layout {b}'), Cmd('Label Layout {b} \"Rig {b}\"')", 0.5),
        ("layout elements", f"local t = {{}} for i, e in ipairs(at('Layout {b}'):Children()) do e:Set('PosX', i * 110) e:Set('PosY', 0) e:Set('Width', 100) e:Set('Height', 80) t[i] = {{show(e, 'Object'), show(e, 'PosX'), show(e, 'Width')}} end return t"),
        ("folder for images", "return GetPath(Enums.PathType.UserImages), GetPath(Enums.PathType.Library)"),
        ("copy a picture there", "local dir = GetPath(Enums.PathType.Library):gsub('\\\\', '/') .. '/media/images/' "
         "local f = io.open('C:/rig/files/rig_test.png', 'rb') local s = f:read('a') f:close() local g, e = io.open(dir .. 'rig_test.png', 'wb') if not g then return dir, e end g:write(s) g:close() return dir, #s"),
        ("import image", f"return Cmd('Import Image 3.{b} /File \"rig_test.png\" /NoConfirmation'), at('Image 3.{b}'), show(at('Image 3.{b}'), 'FileName')", 0.5),
        ("store bitmap", f"local r = Cmd('Store Bitmap {b} \"Rig {b}\" /NoConfirmation') local o = at('Bitmap {b}') if not o then return r end "
         f"local c = o.BitmapConfigs[1] c:Set('Content', at('Image 3.{b}')) c:Set('Width', 4) c:Set('Height', 1) return r, show(c, 'Content'), show(c, 'Width'), kids(o.BitmapChannels)", 0.5),
        ("bitmap on the group", f"return Cmd('ClearAll'), Cmd('Group {b} At Bitmap {b}'), GetProgPhaser(GetUIChannelIndex(SelectionFirst(), GetAttributeIndex('ColorRGB_R')), false)", 0.6),
        ("bitmap value later", "return GetProgPhaser(GetUIChannelIndex(SelectionFirst(), GetAttributeIndex('ColorRGB_R')), false)"),
        ("store it as a preset", f"return Cmd('Store Preset 21.{b + 1} \"Pic {b}\" /NoConfirmation'), at('Preset 21.{b + 1}') and at('Preset 21.{b + 1}').name, Cmd('ClearAll')"),
        ("open dialogs?", "local m = GetTopModal() return m and m:GetClass() or 'none', CmdObj().cmdtext, dest()"),
    ]


for co, b, fid, uni, tag in ((True, 11, 201, 3, "Co"), (False, 21, 301, 4, "Ti")):
    print("\n==== patch")
    run(td, patch(fid, uni, tag), co, 90)
    print("\n==== build")
    run(td, build(b, fid), co, 90)
