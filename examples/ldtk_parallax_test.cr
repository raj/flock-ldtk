# Tests parallax: a layer with parallaxFactorX 0.5 gets a Parallax component on its tiles;
# apply_parallax shifts them by factor * camera, while a factor-0 layer's tiles stay put.
#
#   crystal run examples/ldtk_parallax_test.cr   # exit 0 if OK
require "../src/flock-ldtk"

def tile_layer(uid)
  %({ "__identifier": "L#{uid}", "__type": "Tiles", "__cWid": 1, "__cHei": 1, "__gridSize": 16,
      "layerDefUid": #{uid}, "pxTotalOffsetX": 0, "pxTotalOffsetY": 0, "__opacity": 1, "visible": true,
      "__tilesetRelPath": "s.png", "__tilesetDefUid": 1,
      "gridTiles": [ {"px":[0,0],"src":[0,0],"f":0,"t":0} ], "autoLayerTiles": [], "intGridCsv": [], "entityInstances": [] })
end

PROJECT = <<-JSON
{
  "jsonVersion": "1.5.3", "defaultGridSize": 16, "bgColor": "#000000", "externalLevels": false,
  "defs": {
    "tilesets": [ { "uid": 1, "identifier": "S", "relPath": "s.png", "pxWid": 16, "pxHei": 16, "tileGridSize": 16 } ],
    "layers": [
      { "uid": 10, "identifier": "Near", "type": "Tiles", "parallaxFactorX": 0, "parallaxFactorY": 0 },
      { "uid": 11, "identifier": "Far",  "type": "Tiles", "parallaxFactorX": 0.5, "parallaxFactorY": 0 }
    ],
    "entities": [], "enums": []
  },
  "levels": [ {
    "identifier": "L", "iid": "l", "uid": 0, "worldX": 0, "worldY": 0, "pxWid": 16, "pxHei": 16,
    "fieldInstances": [], "layerInstances": [ #{tile_layer(11)}, #{tile_layer(10)} ]
  } ]
}
JSON

PROJ = Flock::Ldtk::Project.parse(PROJECT)
gpu = Flock.headless_context(16, 16)
tex = Flock::Texture.from_pixels(gpu, 1, 1, Bytes[255_u8, 255_u8, 255_u8, 255_u8])

world = Flock::World.new
owned = Flock::Ldtk.render(PROJ, world, gpu, textures: {1 => tex})

# Exactly one tile (the Far layer, factor 0.5) carries a Parallax component.
parallax_count = 0
before = Flock::Vec2.new
world.query(Flock::Transform2D, Flock::Ldtk::Parallax) do |_e, tf, _p|
  parallax_count += 1
  before = tf.value.position
end

Flock::Ldtk.apply_parallax(world, Flock::Vec2.new(100.0f32, 0.0f32)) # camera at x=100

after = Flock::Vec2.new
world.query(Flock::Transform2D, Flock::Ldtk::Parallax) { |_e, tf, _p| after = tf.value.position }

puts "parallax entities=#{parallax_count} before.x=#{before.x} after.x=#{after.x}"
# factor_x 0.5 * camera 100 = +50; y unchanged.
ok = parallax_count == 1 &&
     (after.x - (before.x + 50.0f32)).abs < 0.01f32 &&
     (after.y - before.y).abs < 0.01f32

owned.each(&.release)
tex.release
gpu.release

puts ok ? "✅ parallax OK" : "❌ parallax mismatch"
exit(ok ? 0 : 1)
