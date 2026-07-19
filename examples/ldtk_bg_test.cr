# Headless test for a level background image (bgRelPath + __bgPos). A solid magenta BMP is
# placed as the level background and must fill the level.
#
#   crystal run examples/ldtk_bg_test.cr   # exit 0 if OK
require "../src/flock-ldtk"

LE = IO::ByteFormat::LittleEndian

def write_bmp(path : String, w : Int32, h : Int32, r : UInt8, g : UInt8, b : UInt8)
  row = ((24 * w + 31) // 32) * 4
  File.open(path, "wb") do |io|
    io.write("BM".to_slice)
    io.write_bytes((54 + row * h).to_u32, LE); io.write_bytes(0_u32, LE); io.write_bytes(54_u32, LE)
    io.write_bytes(40_u32, LE); io.write_bytes(w.to_i32, LE); io.write_bytes(h.to_i32, LE)
    io.write_bytes(1_u16, LE); io.write_bytes(24_u16, LE); io.write_bytes(0_u32, LE)
    io.write_bytes((row * h).to_u32, LE); io.write_bytes(2835_i32, LE); io.write_bytes(2835_i32, LE)
    io.write_bytes(0_u32, LE); io.write_bytes(0_u32, LE)
    pad = row - w * 3
    h.times do
      w.times { io.write_byte(b); io.write_byte(g); io.write_byte(r) }
      pad.times { io.write_byte(0_u8) }
    end
  end
end

DIR = File.tempname("flock_ldtk_bg")
Dir.mkdir_p(DIR)
write_bmp(File.join(DIR, "bg.bmp"), 32, 32, 220_u8, 40_u8, 200_u8) # magenta
File.write(File.join(DIR, "world.ldtk"), <<-JSON)
{
  "jsonVersion": "1.5.3", "defaultGridSize": 16, "bgColor": "#000000", "externalLevels": false,
  "defs": { "tilesets": [], "layers": [], "entities": [], "enums": [] },
  "levels": [ {
    "identifier": "L", "iid": "l", "uid": 0, "worldX": 0, "worldY": 0, "pxWid": 32, "pxHei": 32,
    "bgRelPath": "bg.bmp",
    "__bgPos": { "topLeftPx": [0,0], "scale": [1,1], "cropRect": [0,0,32,32] },
    "fieldInstances": [], "layerInstances": []
  } ]
}
JSON

PROJ = Flock::Ldtk::Project.load(File.join(DIR, "world.ldtk"))
gpu = Flock.headless_context(32, 32)
renderer = Flock::Renderer2D.new(gpu)

world = Flock::World.new
world.add(world.spawn, Flock::Camera2D.new(
  position: Flock::Vec2.new(16.0f32, -16.0f32), clear_color: Flock::Color::BLACK))
owned = Flock::Ldtk.render(PROJ, world, gpu)

target = Flock::RenderTarget.new(gpu, 32, 32)
renderer.render_into(target.view, 32_u32, 32_u32, world)
c = target.read.rgb(16, 16)
puts "bg center = #{c} (#{owned.size} texture loaded)"
ok = c[0] > 150 && c[2] > 150 && c[1] < 80 && owned.size == 1 # magenta

owned.each(&.release)
Flock.release_all(target, renderer, gpu)
File.delete(File.join(DIR, "bg.bmp")) rescue nil
File.delete(File.join(DIR, "world.ldtk")) rescue nil
Dir.delete(DIR) rescue nil

puts ok ? "✅ level background image OK" : "❌ level background mismatch"
exit(ok ? 0 : 1)
