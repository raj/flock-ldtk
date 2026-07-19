# Headless test for the entity tileRenderMode variants. A WIDE 16x8 green tile is drawn in
# five 16x16 entities with different modes; the distinguishing pixels are:
#   Stretch          - fills the box (top green)
#   FitInside        - keeps aspect, centered -> top/bottom EMPTY (top black, center green)
#   Cover            - fills the box, cropping overflow (top green)
#   FullSizeCropped  - native 16x8, top-anchored -> top green, bottom EMPTY
#   Repeat           - native 16x8 tiled to fill -> top AND bottom green
#
#   crystal run examples/ldtk_rendermode_test.cr   # exit 0 if OK
require "../src/flock-ldtk"

# 16x16 sheet: top 8 rows green (the tile), bottom red (unused).
def sheet(gpu : Flock::GpuContext) : Flock::Texture
  px = Bytes.new(16 * 16 * 4)
  16.times do |y|
    16.times do |x|
      r, g, b = y < 8 ? {40_u8, 180_u8, 60_u8} : {200_u8, 40_u8, 40_u8}
      o = (y * 16 + x) * 4
      px[o] = r; px[o + 1] = g; px[o + 2] = b; px[o + 3] = 255_u8
    end
  end
  Flock::Texture.from_pixels(gpu, 16, 16, px, Flock::SamplerFilter::Nearest)
end

MODES = ["Stretch", "FitInside", "Cover", "FullSizeCropped", "Repeat"]

def entity_defs
  MODES.map_with_index { |m, i| %({ "uid": #{20 + i}, "identifier": "E#{i}", "width": 16, "height": 16, "tileRenderMode": "#{m}" }) }.join(",")
end

def instances
  MODES.map_with_index do |_m, i|
    %({ "__identifier": "E#{i}", "iid": "e#{i}", "__grid": [#{i},0], "px": [#{i * 16},0], "width": 16, "height": 16,
        "__pivot": [0,0], "__tags": [], "__tile": { "tilesetUid": 1, "x": 0, "y": 0, "w": 16, "h": 8 }, "fieldInstances": [] })
  end.join(",")
end

PROJECT = <<-JSON
{
  "jsonVersion": "1.5.3", "defaultGridSize": 16, "bgColor": "#000000", "externalLevels": false,
  "defs": {
    "tilesets": [ { "uid": 1, "identifier": "S", "relPath": "s.png", "pxWid": 16, "pxHei": 16, "tileGridSize": 16 } ],
    "layers": [ { "uid": 12, "identifier": "Entities", "type": "Entities" } ],
    "entities": [ #{entity_defs} ], "enums": []
  },
  "levels": [ {
    "identifier": "L", "iid": "l", "uid": 0, "worldX": 0, "worldY": 0, "pxWid": 80, "pxHei": 16,
    "fieldInstances": [],
    "layerInstances": [ {
      "__identifier": "Entities", "__type": "Entities", "__cWid": 5, "__cHei": 1, "__gridSize": 16,
      "layerDefUid": 12, "pxTotalOffsetX": 0, "pxTotalOffsetY": 0, "__opacity": 1, "visible": true,
      "gridTiles": [], "autoLayerTiles": [], "intGridCsv": [], "entityInstances": [ #{instances} ]
    } ]
  } ]
}
JSON

PROJ = Flock::Ldtk::Project.parse(PROJECT)
gpu = Flock.headless_context(80, 16)
renderer = Flock::Renderer2D.new(gpu)
tex = sheet(gpu)

world = Flock::World.new
world.add(world.spawn, Flock::Camera2D.new(
  position: Flock::Vec2.new(40.0f32, -8.0f32), clear_color: Flock::Color::BLACK))
owned = Flock::Ldtk.render(PROJ, world, gpu, textures: {1 => tex})

target = Flock::RenderTarget.new(gpu, 80, 16)
renderer.render_into(target.view, 80_u32, 16_u32, world)
px = target.read

green = ->(c : Tuple(Int32, Int32, Int32)) { c[1] > 120 && c[1] > c[0] && c[1] > c[2] }
empty = ->(c : Tuple(Int32, Int32, Int32)) { c[0] < 30 && c[1] < 30 && c[2] < 30 }

# top pixel (y=1) and bottom (y=14) at each entity's x center (i*16 + 8).
def top(px, i)    ; px.rgb(i * 16 + 8, 1)  ; end
def mid(px, i)    ; px.rgb(i * 16 + 8, 8)  ; end
def bottom(px, i) ; px.rgb(i * 16 + 8, 14) ; end

ok = green.call(top(px, 0)) &&                                    # Stretch fills
     empty.call(top(px, 1)) && green.call(mid(px, 1)) &&         # FitInside gap on top, green center
     green.call(top(px, 2)) &&                                    # Cover fills
     green.call(top(px, 3)) && empty.call(bottom(px, 3)) &&      # FullSizeCropped native (bottom empty)
     green.call(top(px, 4)) && green.call(bottom(px, 4))         # Repeat tiles to fill

puts "Stretch.top=#{top(px, 0)} Fit.top=#{top(px, 1)} Fit.mid=#{mid(px, 1)} " \
     "Cover.top=#{top(px, 2)} Crop.bottom=#{bottom(px, 3)} Repeat.bottom=#{bottom(px, 4)}"

owned.each(&.release)
Flock.release_all(target, tex, renderer, gpu)

puts ok ? "✅ tileRenderMode variants (fit/cover/repeat/fullsize) OK" : "❌ render-mode mismatch"
exit(ok ? 0 : 1)
