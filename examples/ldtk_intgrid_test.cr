# Headless test for IntGrid layers: with intgrid:true, each non-empty cell renders as a solid
# quad in its value's def color, and each_int_cell yields those cells for building collision.
#
#   crystal run examples/ldtk_intgrid_test.cr   # exit 0 if OK
require "../src/flock-ldtk"

# 4x4 IntGrid, a 2x2 block of value 1 (red #FF0000) in the middle. No tileset needed.
PROJECT = <<-JSON
{
  "jsonVersion": "1.5.3", "defaultGridSize": 16, "bgColor": "#000000", "externalLevels": false,
  "defs": {
    "tilesets": [],
    "layers": [ { "uid": 11, "identifier": "Collisions", "type": "IntGrid",
                  "intGridValues": [ { "value": 1, "identifier": "solid", "color": "#FF0000" } ] } ],
    "entities": [], "enums": []
  },
  "levels": [ {
    "identifier": "L", "iid": "l", "uid": 0, "worldX": 0, "worldY": 0, "pxWid": 64, "pxHei": 64,
    "fieldInstances": [],
    "layerInstances": [ {
      "__identifier": "Collisions", "__type": "IntGrid", "__cWid": 4, "__cHei": 4, "__gridSize": 16,
      "layerDefUid": 11, "pxTotalOffsetX": 0, "pxTotalOffsetY": 0, "__opacity": 1, "visible": true,
      "__tilesetRelPath": null, "__tilesetDefUid": null,
      "gridTiles": [], "autoLayerTiles": [],
      "intGridCsv": [0,0,0,0, 0,1,1,0, 0,1,1,0, 0,0,0,0],
      "entityInstances": []
    } ]
  } ]
}
JSON

PROJ = Flock::Ldtk::Project.parse(PROJECT)
gpu = Flock.headless_context(64, 64)
renderer = Flock::Renderer2D.new(gpu)

world = Flock::World.new
world.add(world.spawn, Flock::Camera2D.new(
  position: Flock::Vec2.new(32.0f32, -32.0f32), clear_color: Flock::Color::BLACK))
owned = Flock::Ldtk.render(PROJ, world, gpu, intgrid: true)

cells = [] of {Int32, Int32, Int32}
Flock::Ldtk.each_int_cell(PROJ) { |_layer, cx, cy, v, _pos| cells << {cx, cy, v} }

target = Flock::RenderTarget.new(gpu, 64, 64)
renderer.render_into(target.view, 64_u32, 64_u32, world)
px = target.read

solid = px.rgb(24, 24) # cell (1,1) -> red
empty = px.rgb(8, 8)   # cell (0,0) -> background
puts "solid=#{solid} empty=#{empty} cells=#{cells.size}"
ok = solid[0] > 150 && solid[1] < 60 && solid[2] < 60 && # red
     empty[0] < 20 &&                                    # empty cell = background
     cells.size == 4 && cells.all? { |c| c[2] == 1 }     # 2x2 block, all value 1

owned.each(&.release)
Flock.release_all(target, renderer, gpu)

puts ok ? "✅ LDtk IntGrid render + each_int_cell OK" : "❌ IntGrid mismatch"
exit(ok ? 0 : 1)
