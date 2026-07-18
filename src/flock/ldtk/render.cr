# Renders a parsed LDtk project with Flock: each placed tile (Tiles / AutoLayer) becomes a
# `Flock::Sprite` sampling its tileset via `uv_min`/`uv_size`, positioned with a
# `Flock::Transform2D`. Levels are placed at their world position; layers stack top-first.
#
# Requires the native Flock stack (GPU/window). The parser (`ldtk.cr`) has no such dependency.
require "./ldtk"
require "../../../../flock/src/flock/gpu"

module Flock
  module Ldtk
    extend self

    # Spawns every visible tile of every level into `world`, and returns the tileset textures
    # it loaded (release them when you drop the project).
    #
    # `origin` is the world position of the LDtk world's (0,0). LDtk's Y axis points down;
    # Flock's up, so tiles below the top are placed at smaller Y. `textures` optionally
    # overrides a tileset image with a loaded texture, keyed by the tileset's `uid` (handy for
    # procedural sheets / tests); overridden textures are NOT in the returned list.
    # `intgrid: true` draws IntGrid layers as solid colored quads (each value's def color) —
    # a debug/collision overlay; by default IntGrid layers render only their auto-tiles.
    def render(project : Project, world : Flock::World, gpu : Flock::GpuContext,
               origin : Flock::Vec2 = Flock::Vec2.new,
               textures : Hash(Int32, Flock::Texture)? = nil,
               intgrid : Bool = false) : Array(Flock::Texture)
      tex_by_uid = {} of Int32 => Flock::Texture
      owned = [] of Flock::Texture
      project.tilesets.each do |uid, ts|
        if textures && (override = textures[uid]?)
          tex_by_uid[uid] = override
        else
          t = Flock::Texture.load(gpu, File.join(project.dir, ts.rel_path),
            Flock::SamplerFilter::Nearest, Flock::SamplerWrap::Clamp, mipmaps: false)
          owned << t
          tex_by_uid[uid] = t
        end
      end

      # LDtk lists layers top-first; iterate each level's layers bottom-up so a running z gives
      # the top layer the highest z (drawn last). Levels keep stacking as the counter grows.
      z = 0
      project.levels.each do |level|
        level.layers.reverse_each do |layer|
          zbase = z.to_f32
          z += 1
          next unless layer.visible

          # Entities layer: draw the editor thumbnail (__tile) of any entity that has one.
          if layer.type == "Entities"
            layer.entities.each do |ent|
              tl = ent.tile || next
              tuid, tx, ty, tw, th = tl
              etex = tex_by_uid[tuid]? || next
              ets = project.tileset(tuid) || next
              epw = ets.px_wid.to_f32
              eph = ets.px_hei.to_f32
              ew = ent.width.to_f32
              eh = ent.height.to_f32
              # px is the pivot anchor; the top-left steps back by pivot * size.
              tlx = level.world_x + layer.offset_x + ent.px_x - ent.pivot_x.to_f32 * ew
              tly = level.world_y + layer.offset_y + ent.px_y - ent.pivot_y.to_f32 * eh
              spawn_sprite(world, etex, origin.x + tlx + ew / 2.0f32, origin.y - (tly + eh / 2.0f32),
                ew, eh, zbase, Flock::Color.new(1.0, 1.0, 1.0, layer.opacity),
                tx / epw, ty / eph, tw / epw, th / eph)
            end
            next
          end

          # IntGrid debug overlay: one colored quad per non-empty cell.
          if layer.type == "IntGrid" && intgrid
            gs = layer.grid_size.to_f32
            layer.c_hei.times do |cy|
              layer.c_wid.times do |cx|
                v = layer.int_at(cx, cy)
                next if v == 0
                col = parse_color(layer.int_grid_values[v]?.try(&.color) || "#FFFFFF", layer.opacity)
                wx = level.world_x + layer.offset_x + cx * gs + gs / 2.0f32
                wy = level.world_y + layer.offset_y + cy * gs + gs / 2.0f32
                spawn_quad(world, origin.x + wx, origin.y - wy, gs, gs, zbase, col)
              end
            end
            next
          end

          tiles = layer.tiles
          next if tiles.empty?
          uid = layer.tileset_uid || next
          ts = project.tileset(uid) || next
          tex = tex_by_uid[uid]? || next

          pw = ts.px_wid.to_f32
          ph = ts.px_hei.to_f32
          gs = layer.grid_size.to_f32
          uw = gs / pw
          uh = gs / ph
          color = Flock::Color.new(1.0, 1.0, 1.0, layer.opacity)
          # Absolute top-left of this layer in LDtk space (level world pos + layer offset).
          base_x = level.world_x + layer.offset_x
          base_y = level.world_y + layer.offset_y

          tiles.each do |t|
            u = t.src_x / pw
            v = t.src_y / ph
            cx = origin.x + base_x + t.px_x + gs / 2.0f32
            cy = origin.y - (base_y + t.px_y + gs / 2.0f32)
            sx = t.flip_x? ? -1.0f32 : 1.0f32
            sy = t.flip_y? ? -1.0f32 : 1.0f32
            spawn_sprite(world, tex, cx, cy, gs, gs, zbase, color, u, v, uw, uh, sx, sy)
          end
        end
      end

      owned
    end

    # Yields every entity of every Entities layer, together with its anchor position in Flock
    # world space (its LDtk pivot point, converted Y-down -> Y-up, plus `origin`). Use it to
    # turn LDtk entities into game entities:
    #
    #   Flock::Ldtk.spawn_entities(project, world) do |ent, pos|
    #     next unless ent.identifier == "Enemy"
    #     e = world.spawn
    #     world.add(e, Flock::Transform2D.new(pos))
    #     world.add(e, Enemy.new(hp: ent.fields.int("hp", 10)))
    #   end
    def spawn_entities(project : Project, world : Flock::World, origin : Flock::Vec2 = Flock::Vec2.new,
                       & : EntityInstance, Flock::Vec2 ->) : Nil
      project.levels.each do |level|
        level.layers.each do |layer|
          next unless layer.type == "Entities" && layer.visible
          layer.entities.each do |ent|
            x = origin.x + level.world_x + layer.offset_x + ent.px_x
            y = origin.y - (level.world_y + layer.offset_y + ent.px_y)
            yield ent, Flock::Vec2.new(x, y)
          end
        end
      end
    end

    # Yields every non-empty IntGrid cell of every visible IntGrid layer, with its value and
    # world-space center — build collision / logic from it:
    #
    #   Flock::Ldtk.each_int_cell(project) do |layer, cx, cy, value, center|
    #     add_collider(center, layer.grid_size) if value == 1
    #   end
    def each_int_cell(project : Project, origin : Flock::Vec2 = Flock::Vec2.new,
                      & : LayerInstance, Int32, Int32, Int32, Flock::Vec2 ->) : Nil
      project.levels.each do |level|
        level.layers.each do |layer|
          next unless layer.type == "IntGrid" && layer.visible
          gs = layer.grid_size
          layer.c_hei.times do |cy|
            layer.c_wid.times do |cx|
              v = layer.int_at(cx, cy)
              next if v == 0
              wx = origin.x + level.world_x + layer.offset_x + cx * gs + gs / 2
              wy = origin.y - (level.world_y + layer.offset_y + cy * gs + gs / 2)
              yield layer, cx, cy, v, Flock::Vec2.new(wx.to_f32, wy.to_f32)
            end
          end
        end
      end
    end

    # Parses an LDtk #RRGGBB color with a given alpha.
    private def parse_color(hex : String, alpha : Float64) : Flock::Color
      s = hex.lchop('#')
      Flock::Color.new(s[0, 2].to_i(16) / 255.0, s[2, 2].to_i(16) / 255.0, s[4, 2].to_i(16) / 255.0, alpha)
    end

    # Spawns a solid-color quad (a textureless Sprite = solid color).
    private def spawn_quad(world : Flock::World, cx : Float32, cy : Float32,
                           w : Float32, h : Float32, z : Float32, color : Flock::Color) : Nil
      e = world.spawn
      world.add(e, Flock::Transform2D.new(Flock::Vec2.new(cx, cy)))
      world.add(e, Flock::Sprite.new(Flock::Vec2.new(w, h), color, z: z))
    end

    # Spawns one textured quad entity (Transform2D + Sprite) and returns it.
    private def spawn_sprite(world : Flock::World, tex : Flock::Texture,
                             cx : Float32, cy : Float32, w : Float32, h : Float32, z : Float32,
                             color : Flock::Color, u : Float32, v : Float32, uw : Float32, uh : Float32,
                             sx : Float32 = 1.0f32, sy : Float32 = 1.0f32) : Flock::Entity
      e = world.spawn
      world.add(e, Flock::Transform2D.new(Flock::Vec2.new(cx, cy), scale: Flock::Vec2.new(sx, sy)))
      world.add(e, Flock::Sprite.new(
        Flock::Vec2.new(w, h), color, tex, z: z,
        uv_min: Flock::Vec2.new(u, v), uv_size: Flock::Vec2.new(uw, uh)))
      e
    end
  end
end
