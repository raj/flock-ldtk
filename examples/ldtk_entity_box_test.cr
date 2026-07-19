# Headless test: an entity WITHOUT a tile thumbnail renders as a translucent colored box,
# using its resolved __smartColor (falling back to the entity def color) — like the editor.
#
#   crystal run examples/ldtk_entity_box_test.cr   # exit 0 if OK
require "../src/flock-ldtk"

# Entity "Ghost" (no __tile) at px (8,8), 16x16, smart color green. Center -> pixel (16,16).
PROJECT = <<-JSON
{
  "jsonVersion": "1.5.3", "defaultGridSize": 16, "bgColor": "#000000", "externalLevels": false,
  "defs": {
    "tilesets": [], "layers": [ { "uid": 12, "identifier": "Entities", "type": "Entities" } ],
    "entities": [ { "uid": 20, "identifier": "Ghost", "width": 16, "height": 16, "color": 65280 } ], "enums": []
  },
  "levels": [ {
    "identifier": "L", "iid": "l", "uid": 0, "worldX": 0, "worldY": 0, "pxWid": 32, "pxHei": 32,
    "fieldInstances": [],
    "layerInstances": [ {
      "__identifier": "Entities", "__type": "Entities", "__cWid": 2, "__cHei": 2, "__gridSize": 16,
      "layerDefUid": 12, "pxTotalOffsetX": 0, "pxTotalOffsetY": 0, "__opacity": 1, "visible": true,
      "gridTiles": [], "autoLayerTiles": [], "intGridCsv": [],
      "entityInstances": [ {
        "__identifier": "Ghost", "iid": "g", "__grid": [0,0], "px": [8,8], "width": 16, "height": 16,
        "__pivot": [0,0], "__tags": [], "__smartColor": "#00FF00", "fieldInstances": []
      } ]
    } ]
  } ]
}
JSON

PROJ = Flock::Ldtk::Project.parse(PROJECT)
gpu = Flock.headless_context(32, 32)
renderer = Flock::Renderer2D.new(gpu)

world = Flock::World.new
world.add(world.spawn, Flock::Camera2D.new(
  position: Flock::Vec2.new(16.0f32, -16.0f32), clear_color: Flock::Color::BLACK))
owned = Flock::Ldtk.render(PROJ, world, gpu)

target = Flock::RenderTarget.new(gpu, 32, 32)
renderer.render_into(target.view, 32_u32, 32_u32, world)
px = target.read

box = px.rgb(16, 16) # entity box center
bg = px.rgb(2, 2)
puts "box=#{box} bg=#{bg}"
ok = box[1] > 150 && box[1] > box[0] && box[1] > box[2] && bg[1] < 20 # green box on black

owned.each(&.release)
Flock.release_all(target, renderer, gpu)

puts ok ? "✅ tile-less entity renders as a colored box OK" : "❌ entity box mismatch"
exit(ok ? 0 : 1)
