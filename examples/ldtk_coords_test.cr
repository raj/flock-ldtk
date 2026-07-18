# Tests the LDtk coordinate helpers: cell_center / world_to_cell round-trip and level_at for
# a multi-level world.
#
#   crystal run examples/ldtk_coords_test.cr   # exit 0 if OK
require "../src/flock-ldtk"

# Two 64x64 levels placed side by side in the world.
PROJECT = <<-JSON
{
  "jsonVersion": "1.5.3", "defaultGridSize": 16, "bgColor": "#000000", "externalLevels": false,
  "defs": { "tilesets": [], "layers": [], "entities": [], "enums": [] },
  "levels": [
    { "identifier": "A", "iid": "a", "uid": 0, "worldX": 0,  "worldY": 0, "pxWid": 64, "pxHei": 64, "fieldInstances": [], "layerInstances": [] },
    { "identifier": "B", "iid": "b", "uid": 1, "worldX": 64, "worldY": 0, "pxWid": 64, "pxHei": 64, "fieldInstances": [], "layerInstances": [] }
  ]
}
JSON

PROJ = Flock::Ldtk::Project.parse(PROJECT)
a = PROJ.levels[0]
b = PROJ.levels[1]
ok = true

# cell_center(A, 1, 2, 16) = (1*16+8, -(2*16+8)) = (24, -40)
c = Flock::Ldtk.cell_center(a, 1, 2, 16)
ok &&= c.x == 24.0f32 && c.y == -40.0f32

# Round-trip cell_center -> world_to_cell for several cells in each level.
[a, b].each do |lvl|
  { {0, 0}, {3, 3}, {1, 2} }.each do |(cx, cy)|
    ctr = Flock::Ldtk.cell_center(lvl, cx, cy, 16)
    got = Flock::Ldtk.world_to_cell(lvl, ctr, 16)
    ok &&= got == {cx, cy}
    puts "cell round-trip mismatch #{lvl.identifier} (#{cx},#{cy}) -> #{got}" unless got == {cx, cy}
  end
end

# level_at: a point inside B's world rectangle resolves to B, not A.
ok &&= Flock::Ldtk.level_at(PROJ, Flock::Vec2.new(80.0f32, -32.0f32)).try(&.identifier) == "B"
ok &&= Flock::Ldtk.level_at(PROJ, Flock::Vec2.new(10.0f32, -10.0f32)).try(&.identifier) == "A"
ok &&= Flock::Ldtk.level_at(PROJ, Flock::Vec2.new(200.0f32, -10.0f32)).nil?

puts ok ? "✅ LDtk coordinate helpers OK" : "❌ coordinate mismatch"
exit(ok ? 0 : 1)
