# Renders a parsed LDtk project with Flock: each placed tile (Tiles / AutoLayer) becomes a
# `Flock::Sprite` sampling its tileset via `uv_min`/`uv_size`, positioned with a
# `Flock::Transform2D`. Levels are placed at their world position; layers stack top-first.
#
# Requires the native Flock stack (GPU/window). The parser (`ldtk.cr`) has no such dependency.
require "./ldtk"
require "flock/gpu"

module Flock
  module Ldtk
    extend self

    # Tileset uids we have already warned about (missing/embedded-atlas), to warn only once each.
    # Module-level on purpose: `render` is a module function with no per-instance state.
    WARNED_MISSING_TILESETS = Set(Int32).new

    # Malformed colors we have already warned about (see `parse_color`), same once-only idea.
    WARNED_BAD_COLORS = Set(String).new

    # Attached by `render` to the sprites of a parallax layer. `apply_parallax` repositions
    # them each frame to `base + factor * camera` (factor 0 = world-fixed, 1 = camera-fixed).
    struct Parallax
      include Flock::Component
      property base_x : Float32
      property base_y : Float32
      property factor_x : Float32
      property factor_y : Float32

      def initialize(@base_x, @base_y, @factor_x, @factor_y)
      end
    end

    # Repositions every parallax sprite for the given camera center. Call once per frame.
    # NOTE: only parallax *translation* is applied. LDtk's `parallaxScaling` (which also scales
    # a layer with camera distance) is parsed but currently unsupported here.
    def apply_parallax(world : Flock::World, camera : Flock::Vec2) : Nil
      world.query(Flock::Transform2D, Parallax) do |_e, tf, pa|
        p = pa.value
        t = tf.value
        t.position = Flock::Vec2.new(p.base_x + p.factor_x * camera.x, p.base_y + p.factor_y * camera.y)
        tf.value = t
      end
    end

    # Same, reading the first active Camera2D's position from the world.
    def apply_parallax(world : Flock::World) : Nil
      cam = nil
      world.query(Flock::Camera2D) { |_e, c| cam = c.value.position if cam.nil? && c.value.active }
      apply_parallax(world, cam.not_nil!) if cam
    end

    # Resource holding a rendered project + the textures it owns, released with the app
    # (before the GpuContext). Inserted by `install`.
    class Loaded < Flock::Resource
      getter project : Project
      getter textures : Array(Flock::Texture)

      def initialize(@project : Project, @textures : Array(Flock::Texture))
      end

      def release : Nil
        @textures.each(&.release)
        @textures.clear
      end
    end

    # One-line setup: at startup, load the .ldtk at `path`, render it, and store the result as
    # a `Loaded` resource (its textures are freed with the app).
    #
    #   app.add_plugin(Flock::WindowPlugin.new("Game", 800, 600))
    #   app.add_plugin(Flock::RenderPlugin.new)
    #   Flock::Ldtk.install(app, "assets/world.ldtk")
    def install(app : Flock::App, path : String, origin : Flock::Vec2 = Flock::Vec2.new,
                intgrid : Bool = false) : Nil
      app.add_startup do |world, _cmd|
        # Double-install guard: `Loaded` is a single resource, so a second install would
        # release the first project's textures while its sprites still draw with them.
        if world.resource?(Loaded)
          raise "Flock::Ldtk.install called twice: a project is already loaded " \
                "(use Project.load + render to show several)"
        end
        gpu = world.resource(Flock::GpuContext)
        project = Project.load(path)
        world.insert_resource(Loaded.new(project, render(project, world, gpu, origin, intgrid: intgrid)))
      end
      # Reposition parallax layers relative to the camera each frame (no-op if none).
      app.add_system(Flock::Schedule::Update) { |world, _cmd| apply_parallax(world) }
    end

    # Flock world-space center of cell (cx, cy) at `grid_size` within `level`.
    # LEVEL-space helper: it uses the level's world position but ignores per-layer
    # `pxTotalOffset`, which the render paths do apply. `cell_center` and `world_to_cell` are
    # exact inverses of each other, but not of an offset layer's actual on-screen placement.
    def cell_center(level : Level, cx : Int32, cy : Int32, grid_size : Int32,
                    origin : Flock::Vec2 = Flock::Vec2.new) : Flock::Vec2
      Flock::Vec2.new(
        (origin.x + level.world_x + cx * grid_size + grid_size / 2).to_f32,
        (origin.y - (level.world_y + cy * grid_size + grid_size / 2)).to_f32)
    end

    # Inverse of `cell_center`: the cell (cx, cy) a world position falls in within `level`.
    # Also LEVEL-space (offset-free) — see `cell_center`'s note on per-layer `pxTotalOffset`.
    def world_to_cell(level : Level, pos : Flock::Vec2, grid_size : Int32,
                      origin : Flock::Vec2 = Flock::Vec2.new) : {Int32, Int32}
      lx = pos.x - origin.x - level.world_x
      ly = origin.y - pos.y - level.world_y
      {(lx / grid_size).floor.to_i, (ly / grid_size).floor.to_i}
    end

    # The level whose world rectangle contains `pos` (multi-level worlds), or nil.
    def level_at(project : Project, pos : Flock::Vec2, origin : Flock::Vec2 = Flock::Vec2.new) : Level?
      lx = pos.x - origin.x
      ly = origin.y - pos.y
      project.levels.find do |l|
        lx >= l.world_x && lx < l.world_x + l.px_wid && ly >= l.world_y && ly < l.world_y + l.px_hei
      end
    end

    # Spawns every visible tile of every level into `world`, and returns the tileset textures
    # it loaded (release them when you drop the project).
    #
    # `origin` is the world position of the LDtk world's (0,0). LDtk's Y axis points down;
    # Flock's up, so tiles below the top are placed at smaller Y. `textures` optionally
    # overrides a tileset image with a loaded texture, keyed by the tileset's `uid` (handy for
    # procedural sheets / tests); overridden textures are NOT in the returned list.
    # `intgrid: true` draws IntGrid layers as solid colored quads (each value's def color) —
    # a debug/collision overlay; by default IntGrid layers render only their auto-tiles.
    # `only` renders only the named levels (nil = all) — e.g. the level the player is in plus
    # its neighbours. `bounds` (min_x, min_y, max_x, max_y in Flock world space) skips tiles
    # whose center falls outside, to cull a large level to the camera view.
    def render(project : Project, world : Flock::World, gpu : Flock::GpuContext,
               origin : Flock::Vec2 = Flock::Vec2.new,
               textures : Hash(Int32, Flock::Texture)? = nil,
               intgrid : Bool = false,
               only : Enumerable(String)? = nil,
               bounds : Tuple(Float32, Float32, Float32, Float32)? = nil) : Array(Flock::Texture)
      tex_by_uid = {} of Int32 => Flock::Texture
      bg_by_path = {} of String => Flock::Texture # levels often share one background image
      owned = [] of Flock::Texture
      first_sprite = world.storage(Flock::Sprite).size # see the rescue below
      # Lazily load (and cache) a tileset's texture the first time a rendered layer/entity
      # actually references it, so `only:` / `bounds` culling never pays to load tilesets no
      # drawn level uses. A `textures` override wins and is NOT added to `owned` (the caller
      # keeps ownership); returns nil for an unknown/embedded-atlas uid so callers warn.
      tileset_tex = ->(uid : Int32) : Flock::Texture? {
        if cached = tex_by_uid[uid]?
          return cached
        end
        if textures && (override = textures[uid]?)
          tex_by_uid[uid] = override
          return override
        end
        return nil unless (ts = project.tileset(uid))
        t = Flock::Texture.load(gpu, File.join(project.dir, ts.rel_path),
          Flock::SamplerFilter::Nearest, Flock::SamplerWrap::Clamp, mipmaps: false)
        owned << t
        tex_by_uid[uid] = t
        t
      }

      # LDtk lists layers top-first; iterate each level's layers bottom-up so a running z gives
      # the top layer the highest z (drawn last). Levels keep stacking as the counter grows.
      # Levels at a greater `worldDepth` go above (stable: file order within one depth).
      z = 0
      project.levels.sort_by(&.world_depth).each do |level|
        next if only && !only.includes?(level.identifier)

        # Level background COLOR, below everything else in the level. Fills the level's
        # rectangle (px_wid × px_hei) at the level's `__bgColor`, falling back to the project's
        # `bgColor`. Same Y-flip / origin handling as the layers above it.
        bg_hex = level.bg_color || project.bg_color
        bcx = origin.x + level.world_x + level.px_wid / 2.0f32
        bcy = origin.y - (level.world_y + level.px_hei / 2.0f32)
        spawn_quad(world, bcx, bcy, level.px_wid.to_f32, level.px_hei.to_f32, z.to_f32,
          parse_color(bg_hex, 1.0))
        z += 1

        # Level background image, below the level's layers.
        if bgrel = level.bg_rel_path
          bgtex = bg_by_path[bgrel]? || begin
            t = Flock::Texture.load(gpu, File.join(project.dir, bgrel),
              Flock::SamplerFilter::Linear, Flock::SamplerWrap::Clamp, mipmaps: false)
            owned << t
            bg_by_path[bgrel] = t
          end
          iw = bgtex.width.to_f32
          ih = bgtex.height.to_f32
          if bp = level.bg_pos
            dw = (bp.crop_w * bp.scale_x).to_f32
            dh = (bp.crop_h * bp.scale_y).to_f32
            tlx = level.world_x + bp.top_left_x
            tly = level.world_y + bp.top_left_y
            spawn_sprite(world, bgtex, origin.x + tlx + dw / 2.0f32, origin.y - (tly + dh / 2.0f32),
              dw, dh, z.to_f32, Flock::Color.new(1.0, 1.0, 1.0, 1.0),
              bp.crop_x / iw, bp.crop_y / ih, bp.crop_w / iw, bp.crop_h / ih)
          else
            spawn_sprite(world, bgtex,
              origin.x + level.world_x + level.px_wid / 2.0f32, origin.y - (level.world_y + level.px_hei / 2.0f32),
              level.px_wid.to_f32, level.px_hei.to_f32, z.to_f32, Flock::Color.new(1.0, 1.0, 1.0, 1.0),
              0.0f32, 0.0f32, 1.0f32, 1.0f32)
          end
          z += 1
        end

        level.layers.reverse_each do |layer|
          zbase = z.to_f32
          z += 1
          next unless layer.visible

          # Entities layer: draw each entity's editor thumbnail (__tile), else a colored box.
          if layer.type == "Entities"
            layer.entities.each do |ent|
              ew = ent.width.to_f32
              eh = ent.height.to_f32
              # px is the pivot anchor; the top-left steps back by pivot * size.
              tlx = level.world_x + layer.offset_x + ent.px_x - ent.pivot_x.to_f32 * ew
              tly = level.world_y + layer.offset_y + ent.px_y - ent.pivot_y.to_f32 * eh
              cx = origin.x + tlx + ew / 2.0f32
              cy = origin.y - (tly + eh / 2.0f32)

              if (tl = ent.tile) && (etex = tileset_tex.call(tl[0])) && (ets = project.tileset(tl[0]))
                _tuid, tx, ty, tw, th = tl
                edef = project.entity_def(ent.identifier)
                render_entity_tile(world, etex, ets.px_wid.to_f32, ets.px_hei.to_f32,
                  tx.to_f32, ty.to_f32, tw.to_f32, th.to_f32,
                  # Matches EntityDef's parsed default when no def is found.
                  edef.try(&.tile_render_mode) || "FitInside", edef.try(&.nine_slice_borders) || [] of Int32,
                  origin.x + tlx, origin.y - tly, ew, eh, zbase,
                  Flock::Color.new(1.0, 1.0, 1.0, layer.opacity), layer.parallax_x, layer.parallax_y)
              else
                # No tile: draw the entity's resolved color as a translucent box, like the editor.
                hex = ent.smart_color || project.entity_def(ent.identifier).try(&.color) || "#808080"
                e = spawn_quad(world, cx, cy, ew, eh, zbase, parse_color(hex, layer.opacity * 0.85))
                maybe_parallax(world, e, cx, cy, layer.parallax_x, layer.parallax_y)
              end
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
                qx = origin.x + wx
                qy = origin.y - wy
                e = spawn_quad(world, qx, qy, gs, gs, zbase, col)
                maybe_parallax(world, e, qx, qy, layer.parallax_x, layer.parallax_y)
              end
            end
            next
          end

          tiles = layer.tiles
          next if tiles.empty?
          uid = layer.tileset_uid || next
          ts = project.tileset(uid)
          tex = tileset_tex.call(uid)
          # A missing tileset/texture means an embedded-atlas (unsupported) tileset, or an image
          # that failed to load. Warn once per uid rather than silently drawing nothing.
          if ts.nil? || tex.nil?
            warn_missing_tileset(uid)
            next
          end

          pw = ts.px_wid.to_f32
          ph = ts.px_hei.to_f32
          # Both the sampled source window AND the destination quad are the TILESET's tile size
          # (the tile's actual pixel size), not the layer cell size. `px` anchors the tile's
          # top-left, so the tile occupies `tileGridSize` px regardless of the layer grid. When
          # tileGridSize == gridSize (the common case) this is identical to using the layer grid.
          tgs = ts.tile_grid_size.to_f32
          uw = tgs / pw
          uh = tgs / ph
          lop = layer.opacity
          # Absolute top-left of this layer in LDtk space (level world pos + layer offset).
          base_x = level.world_x + layer.offset_x
          base_y = level.world_y + layer.offset_y

          tiles.each do |t|
            u = t.src_x / pw
            v = t.src_y / ph
            cx = origin.x + base_x + t.px_x + tgs / 2.0f32
            cy = origin.y - (base_y + t.px_y + tgs / 2.0f32)
            if b = bounds
              next if cx < b[0] || cy < b[1] || cx > b[2] || cy > b[3]
            end
            sx = t.flip_x? ? -1.0f32 : 1.0f32
            sy = t.flip_y? ? -1.0f32 : 1.0f32
            color = Flock::Color.new(1.0, 1.0, 1.0, lop * t.alpha)
            e = spawn_sprite(world, tex, cx, cy, tgs, tgs, zbase, color, u, v, uw, uh, sx, sy)
            maybe_parallax(world, e, cx, cy, layer.parallax_x, layer.parallax_y)
          end
        end
      end

      owned
    rescue ex
      # An image failed to load part-way: the caller never gets `owned`, so undo everything —
      # despawn what this call spawned (it may use those textures), then release them.
      if first_sprite && owned
        world.storage(Flock::Sprite).entities[first_sprite..].each { |e| world.despawn(e) }
        owned.each(&.release)
      end
      raise ex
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

    # Warns (once per uid) that a rendered layer references a tileset with no loadable texture —
    # typically an embedded-atlas tileset, which is unsupported (see `Project.parse`).
    private def warn_missing_tileset(uid : Int32) : Nil
      return unless WARNED_MISSING_TILESETS.add?(uid)
      STDERR.puts("Flock::Ldtk: tileset uid #{uid} has no loadable texture " \
                  "(embedded-atlas tilesets are unsupported); its layers render nothing")
    end

    # Parses an LDtk #RRGGBB color with a given alpha. Malformed values (wrong length or
    # non-hex characters) fall back to white with a warning instead of raising — a bad color
    # must not kill the whole render.
    private def parse_color(hex : String, alpha : Float64) : Flock::Color
      if (rgb = Ldtk.parse_hex_color(hex))
        Flock::Color.new(rgb[0] / 255.0, rgb[1] / 255.0, rgb[2] / 255.0, alpha)
      else
        warn_bad_color(hex)
        Flock::Color.new(1.0, 1.0, 1.0, alpha)
      end
    end

    # Warns (once per distinct value) that a color string is malformed and was replaced.
    private def warn_bad_color(hex : String) : Nil
      return unless WARNED_BAD_COLORS.add?(hex)
      STDERR.puts("Flock::Ldtk: malformed color #{hex.inspect} (expected #RRGGBB), " \
                  "falling back to white")
    end

    # Spawns a solid-color quad (a textureless Sprite = solid color) and returns it.
    private def spawn_quad(world : Flock::World, cx : Float32, cy : Float32,
                           w : Float32, h : Float32, z : Float32, color : Flock::Color) : Flock::Entity
      e = world.spawn
      world.add(e, Flock::Transform2D.new(Flock::Vec2.new(cx, cy)))
      world.add(e, Flock::Sprite.new(Flock::Vec2.new(w, h), color, z: z))
      e
    end

    # Draws an entity's tile within its bounds according to its `tileRenderMode`. `wtlx`/`wtly`
    # are the entity's top-left in Flock world space (Y-up).
    private def render_entity_tile(world : Flock::World, tex : Flock::Texture,
                                   pw : Float32, ph : Float32, tx : Float32, ty : Float32,
                                   tw : Float32, th : Float32, mode : String, borders : Array(Int32),
                                   wtlx : Float32, wtly : Float32, ew : Float32, eh : Float32,
                                   z : Float32, color : Flock::Color, fx : Float64, fy : Float64) : Nil
      cxc = wtlx + ew / 2.0f32 # entity center
      cyc = wtly - eh / 2.0f32
      u0 = tx / pw
      v0 = ty / ph
      fw = tw / pw # full-tile UV size
      fh = th / ph

      # A non-positive source tile (malformed __tile w/h) would divide by zero in
      # FitInside/Cover/FullSizeCropped (and misbehave in the other modes too) — skip it.
      return if tw <= 0.0f32 || th <= 0.0f32

      case mode
      when "NineSlice"
        if borders.size == 4
          render_nine_slice(world, tex, pw, ph, tx, ty, tw, th, borders, wtlx, wtly, ew, eh, z, color, fx, fy)
        else
          place(world, tex, cxc, cyc, ew, eh, z, color, u0, v0, fw, fh, fx, fy) # fall back to stretch
        end
      when "FitInside" # scale to fit, keep aspect, centered (may leave gaps)
        s = Math.min(ew / tw, eh / th)
        place(world, tex, cxc, cyc, tw * s, th * s, z, color, u0, v0, fw, fh, fx, fy)
      when "Cover" # scale to cover, keep aspect, crop overflow via UV
        s = Math.max(ew / tw, eh / th)
        sw = ew / s
        sh = eh / s
        place(world, tex, cxc, cyc, ew, eh, z, color,
          (tx + (tw - sw) / 2.0f32) / pw, (ty + (th - sh) / 2.0f32) / ph, sw / pw, sh / ph, fx, fy)
      when "FullSizeUncropped" # native size, top-left anchored, may overflow bounds
        place(world, tex, wtlx + tw / 2.0f32, wtly - th / 2.0f32, tw, th, z, color, u0, v0, fw, fh, fx, fy)
      when "FullSizeCropped" # native size, cropped to bounds (top-left)
        cw = Math.min(tw, ew)
        ch = Math.min(th, eh)
        place(world, tex, wtlx + cw / 2.0f32, wtly - ch / 2.0f32, cw, ch, z, color, u0, v0, cw / pw, ch / ph, fx, fy)
      when "Repeat" # tile the source at native size across the bounds
        cols = (ew / tw).ceil.to_i
        rows = (eh / th).ceil.to_i
        rows.times do |j|
          cols.times do |i|
            dx = i * tw
            dy = j * th
            dw = Math.min(tw, ew - dx)
            dh = Math.min(th, eh - dy)
            next if dw <= 0.0f32 || dh <= 0.0f32
            place(world, tex, wtlx + dx + dw / 2.0f32, wtly - (dy + dh / 2.0f32),
              dw, dh, z, color, u0, v0, dw / pw, dh / ph, fx, fy)
          end
        end
      else # "Stretch" (and any unknown mode): fill the bounds, ignore aspect
        place(world, tex, cxc, cyc, ew, eh, z, color, u0, v0, fw, fh, fx, fy)
      end
    end

    # Spawns a sprite and applies the layer's parallax to it.
    private def place(world : Flock::World, tex : Flock::Texture, cx : Float32, cy : Float32,
                      w : Float32, h : Float32, z : Float32, color : Flock::Color,
                      u : Float32, v : Float32, uw : Float32, uh : Float32, fx : Float64, fy : Float64) : Nil
      e = spawn_sprite(world, tex, cx, cy, w, h, z, color, u, v, uw, uh)
      maybe_parallax(world, e, cx, cy, fx, fy)
    end

    # Draws an entity tile as a 9-slice: corners keep their size, edges stretch along one axis,
    # the center stretches both — so a resized entity (panel/box) keeps crisp borders.
    # `wtlx`/`wtly` are the entity's top-left in Flock world space (Y-up); borders = [t,r,b,l].
    private def render_nine_slice(world : Flock::World, tex : Flock::Texture,
                                  pw : Float32, ph : Float32, tx : Float32, ty : Float32,
                                  tw : Float32, th : Float32, borders : Array(Int32),
                                  wtlx : Float32, wtly : Float32, ew : Float32, eh : Float32,
                                  z : Float32, color : Flock::Color, fx : Float64, fy : Float64) : Nil
      t = borders[0].to_f32
      r = borders[1].to_f32
      b = borders[2].to_f32
      l = borders[3].to_f32
      sxs = {0.0f32, l, tw - r} # source column left edges (tile-local)
      sws = {l, tw - l - r, r}  # source column widths
      sys = {0.0f32, t, th - b} # source row top edges
      shs = {t, th - t - b, b}  # source row heights
      dxs = {0.0f32, l, ew - r} # dest column left edges (entity-local)
      dws = {l, ew - l - r, r}  # dest column widths
      dys = {0.0f32, t, eh - b} # dest row top edges
      dhs = {t, eh - t - b, b}  # dest row heights

      3.times do |i|
        3.times do |j|
          sw = sws[i]; sh = shs[j]; dw = dws[i]; dh = dhs[j]
          next if sw <= 0.0f32 || sh <= 0.0f32 || dw <= 0.0f32 || dh <= 0.0f32
          cx = wtlx + dxs[i] + dw / 2.0f32
          cy = wtly - (dys[j] + dh / 2.0f32)
          e = spawn_sprite(world, tex, cx, cy, dw, dh, z, color,
            (tx + sxs[i]) / pw, (ty + sys[j]) / ph, sw / pw, sh / ph)
          maybe_parallax(world, e, cx, cy, fx, fy)
        end
      end
    end

    # Attaches a Parallax component to a just-spawned sprite if its layer has parallax factors.
    private def maybe_parallax(world : Flock::World, e : Flock::Entity, cx : Float32, cy : Float32,
                               fx : Float64, fy : Float64) : Nil
      return if fx == 0.0 && fy == 0.0
      world.add(e, Parallax.new(cx, cy, fx.to_f32, fy.to_f32))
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
