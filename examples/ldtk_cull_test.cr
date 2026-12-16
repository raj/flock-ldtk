# Tests render culling: `only` (render only named levels) and `bounds` (skip tiles outside a
# world rectangle). Two 2x2-tile levels side by side; count the spawned tiles.
#
#   crystal run examples/ldtk_cull_test.cr   # exit 0 if OK
require "../src/flock-ldtk"

def layer(px_base)
  tiles = [] of String
  2.times { |r| 2.times { |c| tiles << %({"px":[#{c*16},#{r*16}],"src":[0,0],"f":0,"t":0}) } }
  %({ "__identifier": "Tiles", "__type": "Tiles", "__cWid": 2, "__cHei": 2, "__gridSize": 16,
      "layerDefUid": 10, "pxTotalOffsetX": 0, "pxTotalOffsetY": 0, "__opacity": 1, "visible": true,
      "__tilesetRelPath": "s.png", "__tilesetDefUid": 1,
      "gridTiles": [ #{tiles.join(",")} ], "autoLayerTiles": [], "intGridCsv": [], "entityInstances": [] })
end

PROJECT = <<-JSON
{
  "jsonVersion": "1.5.3", "defaultGridSize": 16, "bgColor": "#000000", "externalLevels": false,
  "defs": { "tilesets": [ { "uid": 1, "identifier": "S", "relPath": "s.png", "pxWid": 16, "pxHei": 16, "tileGridSize": 16 } ],
    "layers": [ { "uid": 10, "identifier": "Tiles", "type": "Tiles" } ], "entities": [], "enums": [] },
  "levels": [
    { "identifier": "A", "iid": "a", "uid": 0, "worldX": 0,  "worldY": 0, "pxWid": 32, "pxHei": 32, "fieldInstances": [], "layerInstances": [ #{layer(0)} ] },
    { "identifier": "B", "iid": "b", "uid": 1, "worldX": 64, "worldY": 0, "pxWid": 32, "pxHei": 32, "fieldInstances": [], "layerInstances": [ #{layer(0)} ] }
  ]
}
JSON

PROJ = Flock::Ldtk::Project.parse(PROJECT)
gpu = Flock.headless_context(16, 16)
tex = Flock::Texture.from_pixels(gpu, 1, 1, Bytes[255_u8, 255_u8, 255_u8, 255_u8])

def count(proj, gpu, tex, only : Array(String)? = nil, bounds : Tuple(Float32, Float32, Float32, Float32)? = nil)
  world = Flock::World.new
  owned = Flock::Ldtk.render(proj, world, gpu, textures: {1 => tex}, only: only, bounds: bounds)
  n = 0
  # Tiles only: each level also spawns an untextured quad for its background color.
  world.query(Flock::Sprite) { |_e, s| n += 1 if s.value.texture }
  owned.each(&.release)
  n
end

all = count(PROJ, gpu, tex)                                  # 8 tiles (2 levels x 4)
only_a = count(PROJ, gpu, tex, only: ["A"])                  # 4 (level A only)
bounded = count(PROJ, gpu, tex, bounds: {0.0f32, -100.0f32, 16.0f32, 100.0f32}) # A's left column: 2

tex.release
gpu.release

puts "all=#{all} only_A=#{only_a} bounded=#{bounded}"
ok = all == 8 && only_a == 4 && bounded == 2

puts ok ? "✅ level filter + bounds culling OK" : "❌ culling mismatch"
exit(ok ? 0 : 1)
