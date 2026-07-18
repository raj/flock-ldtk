# One-call LDtk setup with Flock::Ldtk.install: generate a BMP tileset + a .ldtk on disk (a
# 4x4 Tiles layer + a Player entity), then let `install` load, render and own the textures.
#
#   crystal run examples/show_ldtk.cr
#   WGPU_FRAMES=5 crystal run examples/show_ldtk.cr   # headless smoke
require "../src/flock-ldtk"

LE = IO::ByteFormat::LittleEndian

def write_bmp(path : String, w : Int32, h : Int32, &pixel : Int32, Int32 -> Tuple(UInt8, UInt8, UInt8))
  row = ((24 * w + 31) // 32) * 4
  File.open(path, "wb") do |io|
    io.write("BM".to_slice)
    io.write_bytes((54 + row * h).to_u32, LE); io.write_bytes(0_u32, LE); io.write_bytes(54_u32, LE)
    io.write_bytes(40_u32, LE); io.write_bytes(w.to_i32, LE); io.write_bytes(h.to_i32, LE)
    io.write_bytes(1_u16, LE); io.write_bytes(24_u16, LE); io.write_bytes(0_u32, LE)
    io.write_bytes((row * h).to_u32, LE); io.write_bytes(2835_i32, LE); io.write_bytes(2835_i32, LE)
    io.write_bytes(0_u32, LE); io.write_bytes(0_u32, LE)
    pad = row - w * 3
    (h - 1).downto(0) do |y|
      w.times { |x| r, g, b = pixel.call(x, y); io.write_byte(b); io.write_byte(g); io.write_byte(r) }
      pad.times { io.write_byte(0_u8) }
    end
  end
end

DIR = File.tempname("flock_ldtk_demo")
Dir.mkdir_p(DIR)
COLS = [{90_u8, 165_u8, 80_u8}, {60_u8, 110_u8, 200_u8}, {130_u8, 130_u8, 140_u8}, {215_u8, 195_u8, 120_u8}]
write_bmp(File.join(DIR, "sheet.bmp"), 32, 32) { |x, y| COLS[(y < 16 ? 0 : 2) + (x < 16 ? 0 : 1)] }

# 4x4 tiles: sand border, grass field, a water pond in the middle.
tiles = [] of String
4.times do |row|
  4.times do |col|
    border = col == 0 || col == 3 || row == 0 || row == 3
    pond = (col == 1 || col == 2) && (row == 1 || row == 2)
    sx, sy = border ? {16, 16} : (pond ? {16, 0} : {0, 0})
    tiles << %({"px":[#{col * 16},#{row * 16}],"src":[#{sx},#{sy}],"f":0,"t":0})
  end
end

File.write(File.join(DIR, "world.ldtk"), <<-JSON)
{
  "jsonVersion": "1.5.3", "defaultGridSize": 16, "bgColor": "#21181B", "externalLevels": false,
  "defs": {
    "tilesets": [ { "uid": 1, "identifier": "Sheet", "relPath": "sheet.bmp", "pxWid": 32, "pxHei": 32,
                    "tileGridSize": 16, "spacing": 0, "padding": 0, "__cWid": 2, "__cHei": 2 } ],
    "layers": [ { "uid": 10, "identifier": "Tiles", "type": "Tiles" },
                { "uid": 12, "identifier": "Entities", "type": "Entities" } ],
    "entities": [ { "uid": 20, "identifier": "Player", "width": 16, "height": 16 } ], "enums": []
  },
  "levels": [ {
    "identifier": "Level_0", "iid": "l", "uid": 0, "worldX": 0, "worldY": 0, "pxWid": 64, "pxHei": 64,
    "fieldInstances": [],
    "layerInstances": [
      { "__identifier": "Entities", "__type": "Entities", "__cWid": 4, "__cHei": 4, "__gridSize": 16,
        "layerDefUid": 12, "pxTotalOffsetX": 0, "pxTotalOffsetY": 0, "__opacity": 1, "visible": true,
        "__tilesetRelPath": null, "__tilesetDefUid": null, "gridTiles": [], "autoLayerTiles": [],
        "intGridCsv": [], "entityInstances": [
          { "__identifier": "Player", "iid": "p", "__grid": [2,2], "px": [32,32], "width": 16, "height": 16,
            "__pivot": [0,0], "__tags": [], "__tile": { "tilesetUid": 1, "x": 0, "y": 16, "w": 16, "h": 16 },
            "fieldInstances": [] } ] },
      { "__identifier": "Tiles", "__type": "Tiles", "__cWid": 4, "__cHei": 4, "__gridSize": 16,
        "layerDefUid": 10, "pxTotalOffsetX": 0, "pxTotalOffsetY": 0, "__opacity": 1, "visible": true,
        "__tilesetRelPath": "sheet.bmp", "__tilesetDefUid": 1,
        "gridTiles": [ #{tiles.join(",")} ], "autoLayerTiles": [], "intGridCsv": [], "entityInstances": [] }
    ]
  } ]
}
JSON

app = Flock::App.new
app.add_plugin(Flock::WindowPlugin.new("Flock — LDtk", 640, 640))
app.add_plugin(Flock::RenderPlugin.new)
Flock::Ldtk.install(app, File.join(DIR, "world.ldtk"))

app.add_startup do |world, cmd|
  lvl = world.resource(Flock::Ldtk::Loaded).project.levels.first
  cmd.spawn(Flock::Camera2D.new(
    position: Flock::Vec2.new(lvl.px_wid / 2.0f32, -lvl.px_hei / 2.0f32),
    zoom: 4.0f32, clear_color: Flock::Color.new(0.13, 0.09, 0.11)))
  puts "installed LDtk level '#{lvl.identifier}' (#{lvl.px_wid}x#{lvl.px_hei}px)"
end

app.run

File.delete(File.join(DIR, "sheet.bmp")) rescue nil
File.delete(File.join(DIR, "world.ldtk")) rescue nil
Dir.delete(DIR) rescue nil
