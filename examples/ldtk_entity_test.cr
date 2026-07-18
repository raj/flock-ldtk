# Headless test for LDtk entities: an Entities-layer entity with a __tile thumbnail must
# render at its bounds, and spawn_entities must yield each entity with its Flock world anchor
# and typed fields.
#
#   crystal run examples/ldtk_entity_test.cr   # exit 0 if OK
require "../src/flock-ldtk"

# src(0,0)=grass green.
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

# Entity "Player" at px (16,16), pivot (0,0), 16x16, tile = grass cell (src 0,0). Center (24,24).
PROJECT = <<-JSON
{
  "jsonVersion": "1.5.3", "defaultGridSize": 16, "bgColor": "#000000", "externalLevels": false,
  "defs": {
    "tilesets": [ { "uid": 1, "identifier": "S", "relPath": "s.png", "pxWid": 32, "pxHei": 32,
                    "tileGridSize": 16, "spacing": 0, "padding": 0, "__cWid": 2, "__cHei": 2 } ],
    "layers": [ { "uid": 12, "identifier": "Entities", "type": "Entities" } ],
    "entities": [ { "uid": 20, "identifier": "Player", "width": 16, "height": 16 } ], "enums": []
  },
  "levels": [ {
    "identifier": "L", "iid": "l", "uid": 0, "worldX": 0, "worldY": 0, "pxWid": 32, "pxHei": 32,
    "fieldInstances": [],
    "layerInstances": [ {
      "__identifier": "Entities", "__type": "Entities", "__cWid": 2, "__cHei": 2, "__gridSize": 16,
      "layerDefUid": 12, "pxTotalOffsetX": 0, "pxTotalOffsetY": 0, "__opacity": 1, "visible": true,
      "__tilesetRelPath": null, "__tilesetDefUid": null,
      "gridTiles": [], "autoLayerTiles": [], "intGridCsv": [],
      "entityInstances": [ {
        "__identifier": "Player", "iid": "p1", "__grid": [1,1], "px": [16,16],
        "width": 16, "height": 16, "__pivot": [0,0], "__tags": ["hero"],
        "__tile": { "tilesetUid": 1, "x": 0, "y": 0, "w": 16, "h": 16 },
        "fieldInstances": [ { "__identifier": "hp", "__type": "Int", "__value": 25 } ]
      } ]
    } ]
  } ]
}
JSON

PROJ = Flock::Ldtk::Project.parse(PROJECT)
gpu = Flock.headless_context(32, 32)
renderer = Flock::Renderer2D.new(gpu)
tex = sheet(gpu)

world = Flock::World.new
world.add(world.spawn, Flock::Camera2D.new(
  position: Flock::Vec2.new(16.0f32, -16.0f32), clear_color: Flock::Color::BLACK))
owned = Flock::Ldtk.render(PROJ, world, gpu, textures: {1 => tex})

seen = [] of {String, Int32, Array(String), Float32, Float32}
Flock::Ldtk.spawn_entities(PROJ, world) do |ent, pos|
  seen << {ent.identifier, ent.fields.int("hp"), ent.tags, pos.x, pos.y}
end

target = Flock::RenderTarget.new(gpu, 32, 32)
renderer.render_into(target.view, 32_u32, 32_u32, world)
px = target.read

ent_px = px.rgb(24, 24) # entity thumbnail center
bg = px.rgb(2, 2)
puts "entity=#{ent_px} bg=#{bg} hook=#{seen}"
render_ok = ent_px[1] > 130 && ent_px[1] > ent_px[2] && bg[0] < 20
hook_ok = seen.size == 1 && seen[0] == {"Player", 25, ["hero"], 16.0f32, -16.0f32}

owned.each(&.release)
Flock.release_all(target, tex, renderer, gpu)

ok = render_ok && hook_ok
puts ok ? "✅ LDtk entity render + spawn_entities OK" : "❌ entity mismatch (render=#{render_ok} hook=#{hook_ok})"
exit(ok ? 0 : 1)
