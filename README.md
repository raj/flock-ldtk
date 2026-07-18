# flock-ldtk

Parse [LDtk](https://ldtk.io/) (Level Designer Toolkit) projects and render them with the
[Flock](../flock) ECS engine.

The parser (`Flock::Ldtk::Project`) is pure Crystal — no native/GPU dependency — so projects
can be loaded and inspected headless (tests, tooling, servers). Rendering turns placed tiles
into `Flock::Sprite`s and bridges LDtk entities and IntGrid cells to game logic.

See [flock-tilemap](../flock-tilemap) for the Tiled/TMX equivalent.

## Features

- **Projects & worlds:** multiple levels positioned in a world; per-level background color and
  typed custom fields; **external levels** (`.ldtkl`).
- **Layers:** `Tiles`, `AutoLayer`, `IntGrid` and `Entities`, kept in LDtk's top-first order,
  with per-layer opacity, visibility and pixel offset.
- **Tiles:** explicit placement (`px` + `src` + flip X/Y), rendered from the layer's tileset
  (by relative image path).
- **IntGrid:** integer grids with per-value name + color; render as a debug/collision overlay
  or iterate the cells to build collision.
- **Entities:** grid + pixel position, size, pivot, tags, editor tile thumbnail, and **typed
  fields** (Int/Float/Bool/String/Color/…); a hook turns them into game entities.

Not covered: LDtk's auto-layer *rules* (the parser reads the resulting `autoLayerTiles`, so
auto-tiled layers render correctly — it just doesn't re-run the rules), enum definitions
beyond field values, and level field-based world layout.

## Usage

```crystal
require "flock-ldtk"

# One-liner: load + render + own textures.
app.add_plugin(Flock::WindowPlugin.new("Game", 800, 600))
app.add_plugin(Flock::RenderPlugin.new)
Flock::Ldtk.install(app, "assets/world.ldtk")
```

Or drive it yourself:

```crystal
project = Flock::Ldtk::Project.load("assets/world.ldtk")   # pure parse (also headless)
textures = Flock::Ldtk.render(project, world, gpu)          # spawn tile + entity sprites

# LDtk entities -> game entities:
Flock::Ldtk.spawn_entities(project, world) do |ent, world_pos|
  next unless ent.identifier == "Enemy"
  e = world.spawn
  world.add(e, Flock::Transform2D.new(world_pos))
  world.add(e, Enemy.new(hp: ent.fields.int("hp", 10)))
end

# IntGrid -> collision:
Flock::Ldtk.each_int_cell(project) do |layer, cx, cy, value, center|
  add_solid(center, layer.grid_size) if value == 1
end

pos = Flock::Ldtk.cell_center(level, cx, cy, 16)             # grid -> world
lvl = Flock::Ldtk.level_at(project, mouse_world)             # which level a point is in
# textures.each(&.release) when done (install does this for you).
```

`origin` sets the world position of LDtk's (0,0). LDtk's Y axis points down, Flock's up, so
center a `Camera2D` on `origin + (level.px_wid/2, -level.px_hei/2)`. Pass `textures:` (keyed by
a tileset's `uid`) to override an image, or `intgrid: true` to draw IntGrid layers.

## Run

```
crystal spec                                 # parser tests (headless)
crystal run examples/show_ldtk.cr            # one-call install() demo (BMP tileset on disk)
crystal run examples/ldtk_render_test.cr     # offscreen readback (tile placement)
crystal run examples/ldtk_entity_test.cr     # entity thumbnail + spawn_entities
crystal run examples/ldtk_intgrid_test.cr    # IntGrid overlay + each_int_cell
crystal run examples/ldtk_coords_test.cr     # coordinate helpers
WGPU_FRAMES=5 crystal run examples/show_ldtk.cr   # headless smoke
```

Like Flock, this shard resolves its dependency by relative path (`../flock`), so no
`shards install` is required to build the examples or specs.

## License

MIT
