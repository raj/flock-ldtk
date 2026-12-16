# LDtk (Level Designer Toolkit) parser — pure Crystal, no Flock/native dependency, so a
# project can be parsed headless (tests, tooling). Rendering with Flock lives in `render.cr`.
#
# LDtk is JSON. A project has shared definitions (tilesets, layer defs, enums) and a list of
# levels positioned in a world; each level has layer instances (Tiles / AutoLayer / IntGrid /
# Entities). Tiles are given explicitly as {px, src, flip}. LDtk space is Y-down, origin
# top-left; layer instances are listed TOP-first.
require "json"

module Flock
  module Ldtk
    # Raised when a .ldtk/.ldtkl document cannot be parsed: invalid JSON, or a missing /
    # wrongly-typed core field (px, __identifier, pxWid, ...) that would otherwise surface
    # as a bare KeyError / TypeCastError / IndexError. The originating exception is kept
    # as `cause` for context.
    class LdtkError < Exception
    end

    # Validates and parses an #RRGGBB string into {r, g, b} (0-255 each). Returns nil for
    # malformed values (wrong length or non-hex characters) so callers can fall back — the
    # renderer substitutes white and warns instead of raising.
    def self.parse_hex_color(hex : String) : {Int32, Int32, Int32}?
      s = hex.lchop('#')
      return nil unless s.size == 6 && s.each_char.all?(&.hex?)
      {s[0, 2].to_i(16), s[2, 2].to_i(16), s[4, 2].to_i(16)}
    end

    # Typed custom field instances (on levels and entities). Values are kept as raw JSON with
    # LDtk's declared `__type`; typed accessors convert on demand.
    class Fields
      getter values : Hash(String, JSON::Any)
      getter types : Hash(String, String)

      def initialize(@values = {} of String => JSON::Any, @types = {} of String => String)
      end

      def empty? : Bool
        @values.empty?
      end

      def has?(name : String) : Bool
        @values.has_key?(name)
      end

      # Raw JSON value (nil if absent). Use for arrays / points / enums.
      def raw(name : String) : JSON::Any?
        @values[name]?
      end

      def type(name : String) : String?
        @types[name]?
      end

      def int(name : String, default : Int32 = 0) : Int32
        @values[name]?.try(&.as_i?) || default
      end

      def float(name : String, default : Float64 = 0.0) : Float64
        @values[name]?.try(&.as_f?) || default
      end

      def bool(name : String, default : Bool = false) : Bool
        # Distinguish an explicit `false` from an absent / non-bool value: `false || default`
        # would wrongly yield a truthy default when the field really is false.
        (v = @values[name]?) ? ((b = v.as_bool?).nil? ? default : b) : default
      end

      def string(name : String, default : String = "") : String
        @values[name]?.try(&.as_s?) || default
      end

      # A Color field ("#rrggbb").
      def color(name : String, default : String = "#000000") : String
        @values[name]?.try(&.as_s?) || default
      end

      # An Enum field's value id (nil if unset).
      def enum(name : String) : String?
        @values[name]?.try(&.as_s?)
      end

      # A Point field as grid coordinates {cx, cy}.
      def point(name : String) : {Int32, Int32}?
        return nil unless (o = @values[name]?.try(&.as_h?))
        cx = o["cx"]?.try(&.as_i?)
        cy = o["cy"]?.try(&.as_i?)
        (cx && cy) ? {cx, cy} : nil
      end

      # An EntityRef field: the referenced entity's iid (resolve with Project#entity).
      def entity_ref(name : String) : String?
        @values[name]?.try(&.as_h?).try(&.["entityIid"]?).try(&.as_s?)
      end

      # An Array<...> field, raw. Use `ints`/`floats`/`strings` for typed elements.
      def array(name : String) : Array(JSON::Any)
        @values[name]?.try(&.as_a?) || [] of JSON::Any
      end

      def ints(name : String) : Array(Int32)
        array(name).compact_map(&.as_i?)
      end

      def floats(name : String) : Array(Float64)
        array(name).compact_map(&.as_f?)
      end

      def strings(name : String) : Array(String)
        array(name).compact_map(&.as_s?)
      end

      def self.parse(arr : JSON::Any?) : Fields
        values = {} of String => JSON::Any
        types = {} of String => String
        arr.try(&.as_a?).try &.each do |f|
          id = f["__identifier"].as_s
          values[id] = f["__value"]
          types[id] = f["__type"]?.try(&.as_s?) || ""
        end
        Fields.new(values, types)
      end
    end

    # One placed tile: its top-left pixel in the layer (`px`), its top-left pixel in the
    # tileset image (`src`), and LDtk flip bits (1 = X, 2 = Y). `tile_id` is the tileset cell.
    struct TileInstance
      getter px_x : Int32
      getter px_y : Int32
      getter src_x : Int32
      getter src_y : Int32
      getter flip : Int32
      getter tile_id : Int32
      getter alpha : Float64 # per-tile opacity (LDtk "a"), 1.0 = opaque

      def initialize(@px_x, @px_y, @src_x, @src_y, @flip, @tile_id, @alpha = 1.0)
      end

      def flip_x? : Bool
        (@flip & 1) != 0
      end

      def flip_y? : Bool
        (@flip & 2) != 0
      end

      def self.parse(j : JSON::Any) : TileInstance
        px = j["px"].as_a
        src = j["src"].as_a
        new(px[0].as_i, px[1].as_i, src[0].as_i, src[1].as_i,
          j["f"]?.try(&.as_i) || 0, j["t"]?.try(&.as_i) || 0, j["a"]?.try(&.as_f?) || 1.0)
      end
    end

    # A tileset definition: its image (`rel_path`, relative to the .ldtk file), pixel size,
    # tile grid size, spacing/padding, and column/row counts.
    class TilesetDef
      getter uid : Int32
      getter identifier : String
      getter rel_path : String
      getter px_wid : Int32
      getter px_hei : Int32
      getter tile_grid_size : Int32
      getter spacing : Int32
      getter padding : Int32
      getter c_wid : Int32
      getter c_hei : Int32
      # Per-tile enum tags (tile id -> the enum value ids tagged on it) and custom data
      # (tile id -> string). Drive gameplay from the tileset, e.g. "which tiles are solid".
      getter tile_tags : Hash(Int32, Array(String))
      getter custom_data : Hash(Int32, String)

      def initialize(@uid, @identifier, @rel_path, @px_wid, @px_hei, @tile_grid_size,
                     @spacing, @padding, @c_wid, @c_hei,
                     @tile_tags = {} of Int32 => Array(String),
                     @custom_data = {} of Int32 => String)
      end

      # The enum-tag value ids on a tile (empty if none).
      def tags(tile_id : Int32) : Array(String)
        @tile_tags[tile_id]? || [] of String
      end

      def tagged?(tile_id : Int32, tag : String) : Bool
        @tile_tags[tile_id]?.try(&.includes?(tag)) || false
      end

      def data(tile_id : Int32) : String?
        @custom_data[tile_id]?
      end
    end

    # One value of an enum definition: its id, editor color, and optional icon tile.
    struct EnumValue
      getter id : String
      getter color : String
      getter tile_id : Int32?

      def initialize(@id, @color, @tile_id)
      end
    end

    # An enum definition (`defs.enums`): its values and the tileset its icons come from.
    class EnumDef
      getter identifier : String
      getter uid : Int32
      getter icon_tileset_uid : Int32?
      getter values : Array(EnumValue)

      def initialize(@identifier, @uid, @icon_tileset_uid, @values)
      end

      def value(id : String) : EnumValue?
        @values.find { |v| v.id == id }
      end
    end

    # One value of an IntGrid layer (from its layer definition): the integer, its name and
    # color (used to visualise the grid).
    struct IntGridValue
      getter value : Int32
      getter identifier : String
      getter color : String

      def initialize(@value, @identifier, @color)
      end
    end

    # An entity placed in an Entities layer: its type (`identifier`), grid + pixel position,
    # size, pivot (0..1), tags, custom fields, and optional tileset thumbnail.
    class EntityInstance
      getter identifier : String
      getter iid : String
      getter grid_x : Int32
      getter grid_y : Int32
      getter px_x : Int32 # the entity's pivot anchor in layer pixels (LDtk `px`)
      getter px_y : Int32
      getter width : Int32
      getter height : Int32
      getter pivot_x : Float64
      getter pivot_y : Float64
      getter tags : Array(String)
      getter fields : Fields
      # {tilesetUid, x, y, w, h} in the tileset image, or nil.
      getter tile : Tuple(Int32, Int32, Int32, Int32, Int32)?
      # LDtk's resolved display color ("#rrggbb"), used to draw tile-less entities.
      getter smart_color : String?

      def initialize(@identifier, @iid, @grid_x, @grid_y, @px_x, @px_y, @width, @height,
                     @pivot_x, @pivot_y, @tags, @fields, @tile, @smart_color = nil)
      end

      def self.parse(j : JSON::Any) : EntityInstance
        grid = j["__grid"].as_a
        px = j["px"].as_a
        pivot = j["__pivot"]?.try(&.as_a)
        tile =
          if t = j["__tile"]?.try(&.as_h?) # null for an entity drawn as a plain shape
            {t["tilesetUid"].as_i, t["x"].as_i, t["y"].as_i, t["w"].as_i, t["h"].as_i}
          end
        new(j["__identifier"].as_s, j["iid"]?.try(&.as_s) || "",
          grid[0].as_i, grid[1].as_i, px[0].as_i, px[1].as_i,
          j["width"].as_i, j["height"].as_i,
          pivot.try(&.[0].as_f) || 0.0, pivot.try(&.[1].as_f) || 0.0,
          j["__tags"]?.try(&.as_a.map(&.as_s)) || [] of String,
          Fields.parse(j["fieldInstances"]?),
          tile, j["__smartColor"]?.try(&.as_s?))
      end
    end

    # An entity definition (`defs.entities`): its default size, color, pivot, tags and how its
    # tile is rendered within the entity's bounds.
    class EntityDef
      getter uid : Int32
      getter identifier : String
      getter width : Int32
      getter height : Int32
      getter color : String # "#rrggbb"
      getter tile_render_mode : String
      getter pivot_x : Float64
      getter pivot_y : Float64
      getter tags : Array(String)
      # For tile_render_mode "NineSlice": [top, right, bottom, left] border widths (pixels).
      getter nine_slice_borders : Array(Int32)

      def initialize(@uid, @identifier, @width, @height, @color, @tile_render_mode,
                     @pivot_x, @pivot_y, @tags, @nine_slice_borders = [] of Int32)
      end
    end

    # A layer instance in a level. `type` is "Tiles" | "AutoLayer" | "IntGrid" | "Entities".
    # `tiles` is the drawable tiles (grid + auto). IntGrid values are 0 (empty) or a defined
    # value; `int_grid_values` maps them to name/color (copied from the layer def).
    class LayerInstance
      getter identifier : String
      getter type : String
      getter c_wid : Int32
      getter c_hei : Int32
      getter grid_size : Int32
      getter offset_x : Int32
      getter offset_y : Int32
      getter opacity : Float64
      getter visible : Bool
      getter tileset_rel_path : String?
      getter tileset_uid : Int32?
      getter grid_tiles : Array(TileInstance)
      getter auto_tiles : Array(TileInstance)
      getter int_grid : Array(Int32)
      getter entities : Array(EntityInstance)
      getter int_grid_values : Hash(Int32, IntGridValue)
      # Parallax factors from the layer def (0 = moves with the world, 1 = sticks to the
      # camera). `apply_parallax` shifts the layer's sprites by factor * camera position.
      getter parallax_x : Float64
      getter parallax_y : Float64
      # LDtk's `parallaxScaling` flag. Parsed for fidelity but currently NOT applied by the
      # renderer, which only translates parallax layers (no distance-based scaling).
      getter parallax_scaling : Bool

      def initialize(@identifier, @type, @c_wid, @c_hei, @grid_size, @offset_x, @offset_y,
                     @opacity, @visible, @tileset_rel_path, @tileset_uid, @grid_tiles,
                     @auto_tiles, @int_grid, @entities, @int_grid_values,
                     @parallax_x = 0.0, @parallax_y = 0.0, @parallax_scaling = false)
      end

      # All drawable tiles (an AutoLayer/IntGrid uses auto tiles; a Tiles layer uses grid tiles).
      def tiles : Array(TileInstance)
        @auto_tiles.empty? ? @grid_tiles : @auto_tiles
      end

      # IntGrid value at a cell (0 = empty). Out-of-bounds cells return 0 (guarding cx against
      # the row width too, so cx == c_wid does not bleed into the next row).
      def int_at(cx : Int32, cy : Int32) : Int32
        return 0 if cx < 0 || cx >= @c_wid || cy < 0 || cy >= @c_hei
        @int_grid[cy * @c_wid + cx]? || 0
      end
    end

    # Denormalized layer-definition data the layer instances need (they don't repeat it):
    # IntGrid value colors and parallax settings, keyed by the layer def uid.
    struct LayerDefInfo
      getter int_grid_values : Hash(Int32, IntGridValue)
      getter parallax_x : Float64
      getter parallax_y : Float64
      getter parallax_scaling : Bool

      def initialize(@int_grid_values, @parallax_x, @parallax_y, @parallax_scaling)
      end
    end

    # How a level's background image is placed (`__bgPos`): its top-left in level pixels, its
    # scale, and the source crop rectangle (x, y, w, h) of the image actually shown.
    struct BgPos
      getter top_left_x : Int32
      getter top_left_y : Int32
      getter scale_x : Float64
      getter scale_y : Float64
      getter crop_x : Int32
      getter crop_y : Int32
      getter crop_w : Int32
      getter crop_h : Int32

      def initialize(@top_left_x, @top_left_y, @scale_x, @scale_y, @crop_x, @crop_y, @crop_w, @crop_h)
      end
    end

    # A level: its world position/size, background color, custom fields and layer instances
    # (top-first). When `layers` is empty and `external_rel_path` is set, the level's contents
    # live in a separate .ldtkl file (loaded by `Project.load`).
    class Level
      getter identifier : String
      getter iid : String
      getter uid : Int32
      getter world_x : Int32
      getter world_y : Int32
      getter px_wid : Int32
      getter px_hei : Int32
      getter bg_color : String?
      getter fields : Fields
      getter layers : Array(LayerInstance)
      getter external_rel_path : String?
      # Optional background image (relative path + placement).
      getter bg_rel_path : String?
      getter bg_pos : BgPos?
      # Adjacent levels: {neighbour level iid, direction ("n"/"s"/"e"/"w"/"<"/">"...)}.
      getter neighbours : Array(Tuple(String, String))
      # Depth of the level in the world (LDtk `worldDepth`): greater = above, 0 by default.
      # `render` stacks overlapping levels by it.
      getter world_depth : Int32

      def initialize(@identifier, @iid, @uid, @world_x, @world_y, @px_wid, @px_hei,
                     @bg_color, @fields, @layers, @external_rel_path,
                     @bg_rel_path = nil, @bg_pos = nil,
                     @neighbours = [] of Tuple(String, String), @world_depth = 0)
      end
    end

    # A world: a named group of levels with a layout. Modern LDtk projects have several
    # (`worlds`); legacy/single-world ones expose one default world wrapping the root levels.
    class World
      getter identifier : String
      getter iid : String
      getter world_layout : String # "Free" | "GridVania" | "LinearHorizontal" | "LinearVertical"
      getter grid_width : Int32
      getter grid_height : Int32
      getter levels : Array(Level)

      def initialize(@identifier, @iid, @world_layout, @grid_width, @grid_height, @levels)
      end
    end

    # A parsed LDtk project: shared tileset definitions and the world's levels. `dir` is the
    # directory the .ldtk was loaded from (resolves tileset images + external levels).
    class Project
      getter default_grid_size : Int32
      getter bg_color : String
      getter tilesets : Hash(Int32, TilesetDef)
      getter enums : Hash(String, EnumDef)
      getter entity_defs : Hash(String, EntityDef)
      getter worlds : Array(World)
      # All levels across every world, flattened (draw/parse order).
      getter levels : Array(Level)
      getter dir : String
      getter external_levels : Bool

      def initialize(@default_grid_size, @bg_color, @tilesets, @enums, @entity_defs, @worlds,
                     @levels, @dir, @external_levels)
      end

      def tileset(uid : Int32) : TilesetDef?
        @tilesets[uid]?
      end

      def enum(identifier : String) : EnumDef?
        @enums[identifier]?
      end

      def entity_def(identifier : String) : EntityDef?
        @entity_defs[identifier]?
      end

      def level(identifier : String) : Level?
        @levels.find { |l| l.identifier == identifier }
      end

      def level_by_iid(iid : String) : Level?
        @levels.find { |l| l.iid == iid }
      end

      # The levels adjacent to `level` (resolved from its `__neighbours`) — feed their
      # identifiers to `render(..., only: ...)` to stream a level and its surroundings.
      def neighbours(level : Level) : Array(Level)
        level.neighbours.compact_map { |(iid, _dir)| level_by_iid(iid) }
      end

      def self.load(path : String) : Project
        parse(File.read(path), File.dirname(path))
      end

      def self.parse(json : String, dir : String = ".") : Project
        doc = JSON.parse(json)
        defs = doc["defs"]

        tilesets = {} of Int32 => TilesetDef
        (defs["tilesets"]?.try(&.as_a) || [] of JSON::Any).each do |t|
          # Embedded-atlas tilesets (LDtk's internal icons, "embedAtlas") have no `relPath` and
          # are unsupported: their pixels are not shippable as a standalone image, so we drop
          # them here. A layer that references such a uid renders nothing (the renderer warns).
          next unless t["relPath"]?.try(&.as_s?)
          tile_tags = {} of Int32 => Array(String)
          (t["enumTags"]?.try(&.as_a) || [] of JSON::Any).each do |et|
            val = et["enumValueId"].as_s
            et["tileIds"].as_a.each { |tid| (tile_tags[tid.as_i] ||= [] of String) << val }
          end
          custom = {} of Int32 => String
          (t["customData"]?.try(&.as_a) || [] of JSON::Any).each do |cd|
            custom[cd["tileId"].as_i] = cd["data"].as_s
          end
          tilesets[t["uid"].as_i] = TilesetDef.new(
            t["uid"].as_i, t["identifier"].as_s, t["relPath"].as_s,
            t["pxWid"].as_i, t["pxHei"].as_i, t["tileGridSize"].as_i,
            t["spacing"]?.try(&.as_i) || 0, t["padding"]?.try(&.as_i) || 0,
            t["__cWid"]?.try(&.as_i) || 0, t["__cHei"]?.try(&.as_i) || 0, tile_tags, custom)
        end

        enums = {} of String => EnumDef
        (defs["enums"]?.try(&.as_a) || [] of JSON::Any).each do |en|
          icon_uid = en["iconTilesetUid"]?.try(&.as_i?)
          values = (en["values"]?.try(&.as_a) || [] of JSON::Any).map do |v|
            EnumValue.new(v["id"].as_s, v["color"]?.try(&.as_i?).try { |c| "#%06X" % (c & 0xFFFFFF) } || "#FFFFFF",
              enum_tile_id(v, icon_uid, tilesets))
          end
          enums[en["identifier"].as_s] = EnumDef.new(
            en["identifier"].as_s, en["uid"].as_i, icon_uid, values)
        end

        entity_defs = {} of String => EntityDef
        (defs["entities"]?.try(&.as_a) || [] of JSON::Any).each do |ed|
          # Entity colors are "#rrggbb" strings (unlike enum values, whose colors are integers).
          color = ed["color"]?.try(&.as_s?) ||
                  ed["color"]?.try(&.as_i?).try { |c| "#%06X" % (c & 0xFFFFFF) } || "#FFFFFF"
          entity_defs[ed["identifier"].as_s] = EntityDef.new(
            ed["uid"].as_i, ed["identifier"].as_s, ed["width"]?.try(&.as_i?) || 16,
            ed["height"]?.try(&.as_i?) || 16, color,
            ed["tileRenderMode"]?.try(&.as_s?) || "FitInside",
            ed["pivotX"]?.try(&.as_f?) || 0.0, ed["pivotY"]?.try(&.as_f?) || 0.0,
            ed["tags"]?.try(&.as_a.map(&.as_s)) || [] of String,
            ed["nineSliceBorders"]?.try(&.as_a.map(&.as_i)) || [] of Int32)
        end

        # Layer defs give IntGrid value colors and parallax settings (the instances don't).
        layer_defs = {} of Int32 => LayerDefInfo
        (defs["layers"]?.try(&.as_a) || [] of JSON::Any).each do |ld|
          vals = {} of Int32 => IntGridValue
          (ld["intGridValues"]?.try(&.as_a) || [] of JSON::Any).each do |iv|
            v = iv["value"].as_i
            vals[v] = IntGridValue.new(v, iv["identifier"]?.try(&.as_s?) || "",
              iv["color"]?.try(&.as_s?) || "#FFFFFF")
          end
          layer_defs[ld["uid"].as_i] = LayerDefInfo.new(vals,
            ld["parallaxFactorX"]?.try(&.as_f?) || 0.0,
            ld["parallaxFactorY"]?.try(&.as_f?) || 0.0,
            ld["parallaxScaling"]?.try(&.as_bool?) || false)
        end

        external = doc["externalLevels"]?.try(&.as_bool?) || false

        # `worlds` is only filled when the project enables multi-worlds. Otherwise LDtk writes an
        # EMPTY `worlds` array (or none, in old files) and keeps the `levels` at the root.
        worlds =
          if (ws = doc["worlds"]?.try(&.as_a?)) && !ws.empty?
            ws.map do |w|
              World.new(w["identifier"]?.try(&.as_s?) || "", w["iid"]?.try(&.as_s?) || "",
                w["worldLayout"]?.try(&.as_s?) || "Free",
                w["worldGridWidth"]?.try(&.as_i?) || 0, w["worldGridHeight"]?.try(&.as_i?) || 0,
                parse_levels(w["levels"]?, layer_defs, dir, external, w["worldLayout"]?.try(&.as_s?)))
            end
          else
            [World.new(doc["identifier"]?.try(&.as_s?) || "World", doc["iid"]?.try(&.as_s?) || "",
              doc["worldLayout"]?.try(&.as_s?) || "Free",
              doc["worldGridWidth"]?.try(&.as_i?) || 0, doc["worldGridHeight"]?.try(&.as_i?) || 0,
              parse_levels(doc["levels"]?, layer_defs, dir, external, doc["worldLayout"]?.try(&.as_s?)))]
          end
        levels = worlds.flat_map(&.levels)

        Project.new(
          doc["defaultGridSize"]?.try(&.as_i) || 16,
          doc["bgColor"]?.try(&.as_s?) || "#000000",
          tilesets, enums, entity_defs, worlds, levels, dir, external)
      rescue ex : LdtkError
        raise ex
      rescue ex : Exception
        # A missing / wrongly-typed core field (px, __identifier, pxWid, ...), an out-of-range
        # integer or an unreadable external level surfaces as a bare stdlib exception (JSON::Any
        # even raises plain `Exception`) — re-raise it typed, with the location and the original
        # cause attached.
        raise LdtkError.new("Invalid LDtk file #{dir}: #{ex.class} #{ex.message}", ex)
      end

      private def self.parse_levels(arr : JSON::Any?, layer_defs : Hash(Int32, LayerDefInfo),
                                    dir : String, external : Bool, layout : String?) : Array(Level)
        # Linear layouts carry no position (LDtk writes worldX = worldY = -1): the levels simply
        # follow each other in file order, so lay them out end to end.
        cursor = 0
        (arr.try(&.as_a?) || [] of JSON::Any).map do |lv|
          case layout
          when "LinearHorizontal"
            level = parse_level(lv, layer_defs, dir, external, {cursor, 0})
            cursor += level.px_wid
          when "LinearVertical"
            level = parse_level(lv, layer_defs, dir, external, {0, cursor})
            cursor += level.px_hei
          else
            level = parse_level(lv, layer_defs, dir, external)
          end
          level
        end
      end

      private def self.parse_level(lv : JSON::Any, layer_defs : Hash(Int32, LayerDefInfo),
                                   dir : String, external : Bool,
                                   position : {Int32, Int32}? = nil) : Level
        ext_path = lv["externalRelPath"]?.try(&.as_s?)
        # With external levels the layerInstances are null here and live in a separate .ldtkl.
        src = lv
        if ext_path && lv["layerInstances"]?.try(&.as_a?).nil?
          src = JSON.parse(File.read(File.join(dir, ext_path)))
        end

        layers = (src["layerInstances"]?.try(&.as_a?) || [] of JSON::Any).map do |li|
          parse_layer(li, layer_defs)
        end

        bg_pos =
          if bp = lv["__bgPos"]?.try(&.as_h?)
            tl = bp["topLeftPx"].as_a
            sc = bp["scale"].as_a
            cr = bp["cropRect"].as_a
            BgPos.new(tl[0].as_i, tl[1].as_i, sc[0].as_f, sc[1].as_f,
              cr[0].as_f.to_i, cr[1].as_f.to_i, cr[2].as_f.to_i, cr[3].as_f.to_i)
          end

        neighbours = (lv["__neighbours"]?.try(&.as_a) || [] of JSON::Any).compact_map do |n|
          iid = n["levelIid"]?.try(&.as_s?)
          iid ? {iid, n["dir"]?.try(&.as_s?) || ""} : nil
        end

        Level.new(
          lv["identifier"].as_s, lv["iid"]?.try(&.as_s) || "", lv["uid"].as_i,
          position.try(&.[0]) || lv["worldX"]?.try(&.as_i) || 0,
          position.try(&.[1]) || lv["worldY"]?.try(&.as_i) || 0,
          lv["pxWid"].as_i, lv["pxHei"].as_i,
          lv["__bgColor"]?.try(&.as_s?), Fields.parse(lv["fieldInstances"]?),
          layers, ext_path, lv["bgRelPath"]?.try(&.as_s?), bg_pos, neighbours,
          lv["worldDepth"]?.try(&.as_i?) || 0)
      end

      private def self.parse_layer(li : JSON::Any, layer_defs : Hash(Int32, LayerDefInfo)) : LayerInstance
        grid_tiles = (li["gridTiles"]?.try(&.as_a) || [] of JSON::Any).map { |t| TileInstance.parse(t) }
        auto_tiles = (li["autoLayerTiles"]?.try(&.as_a) || [] of JSON::Any).map { |t| TileInstance.parse(t) }
        int_grid = (li["intGridCsv"]?.try(&.as_a) || [] of JSON::Any).map(&.as_i)
        entities = (li["entityInstances"]?.try(&.as_a) || [] of JSON::Any).map { |e| EntityInstance.parse(e) }
        di = layer_defs[li["layerDefUid"]?.try(&.as_i)]?

        LayerInstance.new(
          li["__identifier"].as_s, li["__type"].as_s,
          li["__cWid"].as_i, li["__cHei"].as_i, li["__gridSize"].as_i,
          li["pxTotalOffsetX"]?.try(&.as_i) || 0, li["pxTotalOffsetY"]?.try(&.as_i) || 0,
          li["__opacity"]?.try(&.as_f?) || 1.0, li["visible"]?.try(&.as_bool?) != false,
          li["__tilesetRelPath"]?.try(&.as_s?), li["__tilesetDefUid"]?.try(&.as_i?),
          grid_tiles, auto_tiles, int_grid, entities,
          di.try(&.int_grid_values) || {} of Int32 => IntGridValue,
          di.try(&.parallax_x) || 0.0, di.try(&.parallax_y) || 0.0, di.try(&.parallax_scaling) || false)
      end

      # The tile-grid cell id for an enum value's icon. Legacy projects carry a flat `tileId`;
      # modern ones carry a `tileRect` ({tilesetUid,x,y,w,h}) with no `tileId`, so the cell is
      # derived from the rect's pixel origin and the referenced tileset's grid — honoring the
      # tileset's `padding` (margin around the image) and `spacing` (gap between tiles).
      # Returns nil when neither is present or the tileset is unavailable (e.g. an
      # embedded-atlas one, dropped).
      private def self.enum_tile_id(v : JSON::Any, icon_uid : Int32?,
                                    tilesets : Hash(Int32, TilesetDef)) : Int32?
        if id = v["tileId"]?.try(&.as_i?)
          return id
        end
        return nil unless (tr = v["tileRect"]?.try(&.as_h?))
        ts_uid = tr["tilesetUid"]?.try(&.as_i?) || icon_uid
        return nil unless ts_uid && (ts = tilesets[ts_uid]?)
        return nil unless ts.tile_grid_size > 0 && ts.c_wid > 0
        tx = tr["x"]?.try(&.as_i?) || 0
        ty = tr["y"]?.try(&.as_i?) || 0
        step = ts.tile_grid_size + ts.spacing
        lx = tx - ts.padding
        ly = ty - ts.padding
        return nil if lx < 0 || ly < 0
        (ly // step) * ts.c_wid + (lx // step)
      end
    end
  end
end
