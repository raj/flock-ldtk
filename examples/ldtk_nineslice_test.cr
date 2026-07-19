# Headless test for the NineSlice tileRenderMode. A 16x16 tile has a 4px RED border around an
# 8x8 BLUE center. A 48x48 "Panel" entity renders it nine-sliced with borders [4,4,4,4]:
# the corners keep their 4px size and only the center stretches. So a pixel 8px in from the
# edge falls in the (blue) stretched center — under plain Stretch it would still be red border.
#
#   crystal run examples/ldtk_nineslice_test.cr   # exit 0 if OK
require "../src/flock-ldtk"

# 16x16 tile: 4px red border, blue center.
def bordered(gpu : Flock::GpuContext) : Flock::Texture
  px = Bytes.new(16 * 16 * 4)
  16.times do |y|
    16.times do |x|
      border = x < 4 || x >= 12 || y < 4 || y >= 12
      r, g, b = border ? {220_u8, 40_u8, 40_u8} : {40_u8, 80_u8, 220_u8}
      o = (y * 16 + x) * 4
      px[o] = r; px[o + 1] = g; px[o + 2] = b; px[o + 3] = 255_u8
    end
  end
  Flock::Texture.from_pixels(gpu, 16, 16, px, Flock::SamplerFilter::Nearest)
end

PROJECT = <<-JSON
{
  "jsonVersion": "1.5.3", "defaultGridSize": 16, "bgColor": "#000000", "externalLevels": false,
  "defs": {
    "tilesets": [ { "uid": 1, "identifier": "S", "relPath": "s.png", "pxWid": 16, "pxHei": 16, "tileGridSize": 16 } ],
    "layers": [ { "uid": 12, "identifier": "Entities", "type": "Entities" } ],
    "entities": [ { "uid": 20, "identifier": "Panel", "width": 48, "height": 48, "color": 16777215,
                    "tileRenderMode": "NineSlice", "nineSliceBorders": [4,4,4,4] } ], "enums": []
  },
  "levels": [ {
    "identifier": "L", "iid": "l", "uid": 0, "worldX": 0, "worldY": 0, "pxWid": 48, "pxHei": 48,
    "fieldInstances": [],
    "layerInstances": [ {
      "__identifier": "Entities", "__type": "Entities", "__cWid": 3, "__cHei": 3, "__gridSize": 16,
      "layerDefUid": 12, "pxTotalOffsetX": 0, "pxTotalOffsetY": 0, "__opacity": 1, "visible": true,
      "gridTiles": [], "autoLayerTiles": [], "intGridCsv": [],
      "entityInstances": [ {
        "__identifier": "Panel", "iid": "p", "__grid": [0,0], "px": [0,0], "width": 48, "height": 48,
        "__pivot": [0,0], "__tags": [], "__tile": { "tilesetUid": 1, "x": 0, "y": 0, "w": 16, "h": 16 },
        "fieldInstances": []
      } ]
    } ]
  } ]
}
JSON

PROJ = Flock::Ldtk::Project.parse(PROJECT)
gpu = Flock.headless_context(48, 48)
renderer = Flock::Renderer2D.new(gpu)
tex = bordered(gpu)

world = Flock::World.new
world.add(world.spawn, Flock::Camera2D.new(
  position: Flock::Vec2.new(24.0f32, -24.0f32), clear_color: Flock::Color::BLACK))
owned = Flock::Ldtk.render(PROJ, world, gpu, textures: {1 => tex})

target = Flock::RenderTarget.new(gpu, 48, 48)
renderer.render_into(target.view, 48_u32, 48_u32, world)
px = target.read

corner = px.rgb(2, 2)   # 4px corner -> red border (kept)
inside = px.rgb(8, 24)  # 8px in -> past the 4px border, in the stretched center -> blue
center = px.rgb(24, 24) # center -> blue
puts "corner=#{corner} inside=#{inside} center=#{center}"
ok = corner[0] > 150 && corner[2] < 80 &&              # red border corner
     inside[2] > 150 && inside[0] < 80 &&              # blue (nine-slice, not stretched border)
     center[2] > 150 && center[0] < 80                 # blue center

owned.each(&.release)
Flock.release_all(target, tex, renderer, gpu)

puts ok ? "✅ NineSlice tileRenderMode OK" : "❌ nine-slice mismatch"
exit(ok ? 0 : 1)
