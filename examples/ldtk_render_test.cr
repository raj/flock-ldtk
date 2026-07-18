# Headless readback test for LDtk tile rendering. A Tiles layer places two tiles: a grass
# tile (tileset src 0,0) at px (0,0) and a water tile (src 16,0) at px (16,0). Each must land
# at its LDtk pixel position with its tileset color. The 32x32 tileset (grass/water/stone/sand
# quadrants) is supplied procedurally, keyed by the tileset uid.
#
#   crystal run examples/ldtk_render_test.cr   # exit 0 if OK
require "../src/flock-ldtk"

# 2x2 sheet: src(0,0)=grass green, src(16,0)=water blue, src(0,16)=stone, src(16,16)=sand.
def sheet(gpu : Flock::GpuContext) : Flock::Texture
  cols = [{90_u8, 160_u8, 70_u8}, {60_u8, 110_u8, 200_u8}, {130_u8, 130_u8, 140_u8}, {210_u8, 195_u8, 130_u8}]
  px = Bytes.new(32 * 32 * 4)
  32.times do |y|
    32.times do |x|
      r, g, b = cols[(y < 16 ? 0 : 2) + (x < 16 ? 0 : 1)]
      o = (y * 32 + x) * 4
      px[o] = r; px[o + 1] = g; px[o + 2] = b; px[o + 3] = 255_u8
    end
  end
  Flock::Texture.from_pixels(gpu, 32, 32, px, Flock::SamplerFilter::Nearest)
end

PROJECT = <<-JSON
{
  "jsonVersion": "1.5.3", "defaultGridSize": 16, "bgColor": "#000000", "externalLevels": false,
  "defs": {
    "tilesets": [ { "uid": 1, "identifier": "S", "relPath": "s.png", "pxWid": 32, "pxHei": 32,
                    "tileGridSize": 16, "spacing": 0, "padding": 0, "__cWid": 2, "__cHei": 2 } ],
    "layers": [ { "uid": 10, "identifier": "Tiles", "type": "Tiles" } ], "entities": [], "enums": []
  },
  "levels": [ {
    "identifier": "L", "iid": "l", "uid": 0, "worldX": 0, "worldY": 0, "pxWid": 32, "pxHei": 16,
    "fieldInstances": [],
    "layerInstances": [ {
      "__identifier": "Tiles", "__type": "Tiles", "__cWid": 2, "__cHei": 1, "__gridSize": 16,
      "layerDefUid": 10, "pxTotalOffsetX": 0, "pxTotalOffsetY": 0, "__opacity": 1, "visible": true,
      "__tilesetRelPath": "s.png", "__tilesetDefUid": 1,
      "gridTiles": [
        { "px": [0,0], "src": [0,0], "f": 0, "t": 0, "d": [0] },
        { "px": [16,0], "src": [16,0], "f": 0, "t": 1, "d": [1] }
      ], "autoLayerTiles": [], "intGridCsv": [], "entityInstances": []
    } ]
  } ]
}
JSON

PROJ = Flock::Ldtk::Project.parse(PROJECT)
gpu = Flock.headless_context(32, 16)
renderer = Flock::Renderer2D.new(gpu)
tex = sheet(gpu)

world = Flock::World.new
world.add(world.spawn, Flock::Camera2D.new(
  position: Flock::Vec2.new(16.0f32, -8.0f32), clear_color: Flock::Color::BLACK))
owned = Flock::Ldtk.render(PROJ, world, gpu, textures: {1 => tex})

target = Flock::RenderTarget.new(gpu, 32, 16)
renderer.render_into(target.view, 32_u32, 16_u32, world)
px = target.read

left = px.rgb(8, 8)   # grass tile at px (0,0)
right = px.rgb(24, 8) # water tile at px (16,0)
puts "left=#{left} right=#{right}"
ok = left[1] > 130 && left[1] > left[2] &&    # grass green
     right[2] > 150 && right[2] > right[0]     # water blue

owned.each(&.release)
Flock.release_all(target, tex, renderer, gpu)

puts ok ? "✅ LDtk tile rendering OK" : "❌ LDtk render mismatch"
exit(ok ? 0 : 1)
