require "./spec_helper"

# A minimal LDtk project: one tileset, one level with a Tiles layer, an IntGrid layer and an
# Entities layer (with a typed field). Layer instances are listed top-first, as LDtk does.
PROJECT = <<-JSON
{
  "jsonVersion": "1.5.3",
  "defaultGridSize": 16,
  "bgColor": "#7F8093",
  "externalLevels": false,
  "defs": {
    "tilesets": [
      { "uid": 1, "identifier": "Sheet", "relPath": "sheet.png", "pxWid": 64, "pxHei": 64,
        "tileGridSize": 16, "spacing": 0, "padding": 0, "__cWid": 4, "__cHei": 4 }
    ],
    "layers": [
      { "uid": 10, "identifier": "Tiles", "type": "Tiles" },
      { "uid": 11, "identifier": "Collisions", "type": "IntGrid",
        "intGridValues": [ { "value": 1, "identifier": "solid", "color": "#FF0000" } ] },
      { "uid": 12, "identifier": "Entities", "type": "Entities" }
    ],
    "entities": [ { "uid": 20, "identifier": "Player", "width": 16, "height": 16, "color": "#00FF00" } ],
    "enums": []
  },
  "levels": [
    {
      "identifier": "Level_0", "iid": "aaaa", "uid": 0, "worldX": 0, "worldY": 0,
      "pxWid": 64, "pxHei": 64, "__bgColor": "#3A3A50", "fieldInstances": [],
      "layerInstances": [
        { "__identifier": "Entities", "__type": "Entities", "__cWid": 4, "__cHei": 4,
          "__gridSize": 16, "layerDefUid": 12, "pxTotalOffsetX": 0, "pxTotalOffsetY": 0,
          "__opacity": 1, "visible": true, "__tilesetRelPath": null, "__tilesetDefUid": null,
          "gridTiles": [], "autoLayerTiles": [], "intGridCsv": [],
          "entityInstances": [
            { "__identifier": "Player", "iid": "p1", "__grid": [1,2], "px": [16,32],
              "width": 16, "height": 16, "__pivot": [0,0], "__tags": ["hero"],
              "__tile": { "tilesetUid": 1, "x": 0, "y": 0, "w": 16, "h": 16 },
              "fieldInstances": [ { "__identifier": "hp", "__type": "Int", "__value": 25 } ] }
          ] },
        { "__identifier": "Collisions", "__type": "IntGrid", "__cWid": 4, "__cHei": 4,
          "__gridSize": 16, "layerDefUid": 11, "pxTotalOffsetX": 0, "pxTotalOffsetY": 0,
          "__opacity": 1, "visible": true, "__tilesetRelPath": null, "__tilesetDefUid": null,
          "gridTiles": [], "autoLayerTiles": [],
          "intGridCsv": [0,0,0,0, 0,1,1,0, 0,1,1,0, 0,0,0,0],
          "entityInstances": [] },
        { "__identifier": "Tiles", "__type": "Tiles", "__cWid": 4, "__cHei": 4,
          "__gridSize": 16, "layerDefUid": 10, "pxTotalOffsetX": 0, "pxTotalOffsetY": 0,
          "__opacity": 1, "visible": true, "__tilesetRelPath": "sheet.png", "__tilesetDefUid": 1,
          "gridTiles": [
            { "px": [0,0], "src": [16,0], "f": 0, "t": 1, "d": [0] },
            { "px": [16,0], "src": [0,16], "f": 1, "t": 4, "d": [1] }
          ],
          "autoLayerTiles": [], "intGridCsv": [], "entityInstances": [] }
      ]
    }
  ]
}
JSON

describe Flock::Ldtk::Project do
  it "parses the project, tilesets and levels" do
    p = Flock::Ldtk::Project.parse(PROJECT)
    p.default_grid_size.should eq(16)
    p.tilesets.size.should eq(1)
    ts = p.tileset(1).not_nil!
    ts.identifier.should eq("Sheet")
    ts.rel_path.should eq("sheet.png")
    ts.px_wid.should eq(64)
    p.levels.size.should eq(1)
    p.level("Level_0").not_nil!.px_wid.should eq(64)
  end

  it "parses a Tiles layer's tile instances (px / src / flip)" do
    lvl = Flock::Ldtk::Project.parse(PROJECT).levels.first
    tiles_layer = lvl.layers.find { |l| l.identifier == "Tiles" }.not_nil!
    tiles_layer.type.should eq("Tiles")
    tiles_layer.tileset_uid.should eq(1)
    tiles_layer.tiles.size.should eq(2)
    t0 = tiles_layer.tiles[0]
    t0.px_x.should eq(0); t0.src_x.should eq(16); t0.flip_x?.should be_false
    t1 = tiles_layer.tiles[1]
    t1.px_x.should eq(16); t1.src_y.should eq(16); t1.flip_x?.should be_true; t1.flip_y?.should be_false
  end

  it "parses an IntGrid layer with values + colors from the layer def" do
    lvl = Flock::Ldtk::Project.parse(PROJECT).levels.first
    ig = lvl.layers.find { |l| l.identifier == "Collisions" }.not_nil!
    ig.type.should eq("IntGrid")
    ig.int_at(1, 1).should eq(1)
    ig.int_at(0, 0).should eq(0)
    ig.int_grid_values[1].identifier.should eq("solid")
    ig.int_grid_values[1].color.should eq("#FF0000")
  end

  it "returns 0 for out-of-bounds IntGrid cells (no row bleed)" do
    lvl = Flock::Ldtk::Project.parse(PROJECT).levels.first
    ig = lvl.layers.find { |l| l.identifier == "Collisions" }.not_nil!
    # csv is [0,0,0,0, 0,1,1,0, 0,1,1,0, 0,0,0,0] on a 4x4 grid; (1,2) is solid (index 9).
    ig.int_at(1, 2).should eq(1)
    # cx past the row (>= c_wid) must return 0, not the linear neighbour: int_at(5,1) would
    # otherwise read index 1*4+5 == 9 == (1,2) == 1.
    ig.int_at(5, 1).should eq(0)
    ig.int_at(4, 0).should eq(0) # cx == c_wid (first out-of-row column)
    ig.int_at(-1, 1).should eq(0)
    ig.int_at(1, -1).should eq(0)
    ig.int_at(1, 4).should eq(0) # cy == c_hei (past the last row)
  end

  it "parses entities with grid/pixel position, tags, tile and typed fields" do
    lvl = Flock::Ldtk::Project.parse(PROJECT).levels.first
    ents = lvl.layers.find { |l| l.identifier == "Entities" }.not_nil!.entities
    ents.size.should eq(1)
    e = ents.first
    e.identifier.should eq("Player")
    e.grid_x.should eq(1); e.grid_y.should eq(2)
    e.px_x.should eq(16); e.px_y.should eq(32)
    e.tags.should eq(["hero"])
    e.fields.int("hp").should eq(25)
    e.tile.not_nil!.should eq({1, 0, 0, 16, 16})
  end

  it "lists layers top-first (LDtk order)" do
    lvl = Flock::Ldtk::Project.parse(PROJECT).levels.first
    lvl.layers.map(&.identifier).should eq(["Entities", "Collisions", "Tiles"])
  end

  it "reads rich entity field types (point / color / enum / entityref / arrays)" do
    json = <<-JSON
    { "jsonVersion": "1.5.3", "defaultGridSize": 16, "bgColor": "#000000", "externalLevels": false,
      "defs": { "tilesets": [], "layers": [ { "uid": 1, "identifier": "E", "type": "Entities" } ], "entities": [], "enums": [] },
      "levels": [ { "identifier": "L", "iid": "l", "uid": 0, "worldX": 0, "worldY": 0, "pxWid": 16, "pxHei": 16, "fieldInstances": [],
        "layerInstances": [ { "__identifier": "E", "__type": "Entities", "__cWid": 1, "__cHei": 1, "__gridSize": 16,
          "layerDefUid": 1, "pxTotalOffsetX": 0, "pxTotalOffsetY": 0, "__opacity": 1, "visible": true,
          "gridTiles": [], "autoLayerTiles": [], "intGridCsv": [],
          "entityInstances": [ { "__identifier": "X", "iid": "x", "__grid": [0,0], "px": [0,0], "width": 16, "height": 16,
            "__pivot": [0,0], "__tags": [], "fieldInstances": [
              { "__identifier": "spot", "__type": "Point", "__value": { "cx": 3, "cy": 4 } },
              { "__identifier": "tint", "__type": "Color", "__value": "#FF8800" },
              { "__identifier": "kind", "__type": "LocalEnum.Mob", "__value": "Slime" },
              { "__identifier": "target", "__type": "EntityRef", "__value": { "entityIid": "other-iid" } },
              { "__identifier": "path", "__type": "Array<Int>", "__value": [1, 2, 3] }
            ] } ] } ] } ] }
    JSON
    f = Flock::Ldtk::Project.parse(json).levels.first.layers.first.entities.first.fields
    f.point("spot").should eq({3, 4})
    f.color("tint").should eq("#FF8800")
    f.enum("kind").should eq("Slime")
    f.entity_ref("target").should eq("other-iid")
    f.ints("path").should eq([1, 2, 3])
  end

  it "reads a Bool field, keeping an explicit false over a truthy default" do
    f = Flock::Ldtk::Fields.new({
      "flag" => JSON::Any.new(false),
      "on"   => JSON::Any.new(true),
      "num"  => JSON::Any.new(5_i64),
    })
    # Regression: `false || default` used to yield the default, losing an explicit false.
    f.bool("flag", true).should be_false
    f.bool("flag", false).should be_false
    f.bool("on", false).should be_true
    # Absent field → default, either polarity.
    f.bool("missing", true).should be_true
    f.bool("missing", false).should be_false
    # Present but not a bool → default.
    f.bool("num", true).should be_true
    f.bool("num").should be_false
  end

  it "parses enum definitions and tileset enum-tags + custom data" do
    json = <<-JSON
    { "jsonVersion": "1.5.3", "defaultGridSize": 16, "bgColor": "#000000", "externalLevels": false,
      "defs": {
        "tilesets": [ { "uid": 1, "identifier": "S", "relPath": "s.png", "pxWid": 32, "pxHei": 32, "tileGridSize": 16,
          "enumTags": [ { "enumValueId": "Solid", "tileIds": [0, 3] }, { "enumValueId": "Water", "tileIds": [1] } ],
          "customData": [ { "tileId": 3, "data": "damage=5" } ] } ],
        "layers": [], "entities": [],
        "enums": [ { "identifier": "TileKind", "uid": 7, "iconTilesetUid": 1,
          "values": [ { "id": "Solid", "color": 16711680, "tileId": 0 }, { "id": "Water", "color": 255 } ] } ]
      },
      "levels": []
    }
    JSON
    p = Flock::Ldtk::Project.parse(json)
    en = p.enum("TileKind").not_nil!
    en.values.map(&.id).should eq(["Solid", "Water"])
    en.value("Solid").not_nil!.color.should eq("#FF0000")
    en.value("Solid").not_nil!.tile_id.should eq(0)

    ts = p.tileset(1).not_nil!
    ts.tags(0).should eq(["Solid"])
    ts.tags(3).should eq(["Solid"])
    ts.tagged?(1, "Water").should be_true
    ts.tagged?(1, "Solid").should be_false
    ts.data(3).should eq("damage=5")
    ts.data(0).should be_nil
  end

  it "derives an enum value's icon tile id from a modern tileRect" do
    json = <<-JSON
    { "jsonVersion": "1.5.3", "defaultGridSize": 16, "bgColor": "#000000", "externalLevels": false,
      "defs": {
        "tilesets": [ { "uid": 1, "identifier": "S", "relPath": "s.png", "pxWid": 64, "pxHei": 64,
          "tileGridSize": 16, "__cWid": 4, "__cHei": 4 } ],
        "layers": [], "entities": [],
        "enums": [ { "identifier": "Kind", "uid": 7, "iconTilesetUid": 1, "values": [
          { "id": "A", "color": 255, "tileRect": { "tilesetUid": 1, "x": 32, "y": 16, "w": 16, "h": 16 } },
          { "id": "B", "color": 255 }
        ] } ]
      },
      "levels": []
    }
    JSON
    en = Flock::Ldtk::Project.parse(json).enum("Kind").not_nil!
    # cell = (y // grid) * cWid + (x // grid) = (16//16)*4 + (32//16) = 6
    en.value("A").not_nil!.tile_id.should eq(6)
    en.value("B").not_nil!.tile_id.should be_nil
  end

  it "derives an icon tile id honoring the tileset's spacing and padding" do
    json = <<-JSON
    { "jsonVersion": "1.5.3", "defaultGridSize": 16, "bgColor": "#000000", "externalLevels": false,
      "defs": {
        "tilesets": [ { "uid": 1, "identifier": "S", "relPath": "s.png", "pxWid": 64, "pxHei": 64,
          "tileGridSize": 16, "spacing": 1, "padding": 2, "__cWid": 4, "__cHei": 4 } ],
        "layers": [], "entities": [],
        "enums": [ { "identifier": "Kind", "uid": 7, "iconTilesetUid": 1, "values": [
          { "id": "A", "color": 255, "tileRect": { "tilesetUid": 1, "x": 19, "y": 2, "w": 16, "h": 16 } },
          { "id": "B", "color": 255, "tileRect": { "tilesetUid": 1, "x": 36, "y": 19, "w": 16, "h": 16 } },
          { "id": "C", "color": 255, "tileRect": { "tilesetUid": 1, "x": 1, "y": 5, "w": 16, "h": 16 } }
        ] } ]
      },
      "levels": []
    }
    JSON
    en = Flock::Ldtk::Project.parse(json).enum("Kind").not_nil!
    # step = grid + spacing = 17; origin = padding = 2.
    # A: ((2-2)//17)*4 + (19-2)//17  = 0*4 + 1 = 1
    en.value("A").not_nil!.tile_id.should eq(1)
    # B: ((19-2)//17)*4 + (36-2)//17 = 1*4 + 2 = 6
    en.value("B").not_nil!.tile_id.should eq(6)
    # C: x inside the padding margin → nil (no cell).
    en.value("C").not_nil!.tile_id.should be_nil
  end

  it "raises LdtkError with a clear message on a malformed core field or invalid JSON" do
    # A core field (__identifier) goes missing → bare KeyError is re-raised typed.
    bad_field = PROJECT.gsub(%("__identifier": "Player", "iid": "p1",), %("iid": "p1",))
    ex = expect_raises(Flock::Ldtk::LdtkError) { Flock::Ldtk::Project.parse(bad_field) }
    ex.message.not_nil!.should contain("Invalid LDtk file")
    ex.message.not_nil!.should contain("__identifier")
    ex.cause.should_not be_nil

    # A wrongly-typed core field (px not an array) → bare TypeCastError re-raised typed.
    bad_type = PROJECT.gsub(%("px": [16,32]), %("px": 16))
    ex2 = expect_raises(Flock::Ldtk::LdtkError) { Flock::Ldtk::Project.parse(bad_type) }
    ex2.message.not_nil!.should contain("Invalid LDtk file")

    # Outright invalid JSON → JSON::ParseException re-raised typed.
    ex3 = expect_raises(Flock::Ldtk::LdtkError) { Flock::Ldtk::Project.parse("{ not json") }
    ex3.message.not_nil!.should contain("Invalid LDtk file")
  end

  it "rejects malformed colors so the renderer can fall back to white (no crash)" do
    Flock::Ldtk.parse_hex_color("#FF8800").should eq({255, 136, 0})
    Flock::Ldtk.parse_hex_color("FF8800").should eq({255, 136, 0}) # leading # optional
    Flock::Ldtk.parse_hex_color("#GG0000").should be_nil           # non-hex characters
    Flock::Ldtk.parse_hex_color("#FF88").should be_nil             # wrong length
    Flock::Ldtk.parse_hex_color("").should be_nil
  end

  it "parses multi-world projects (worlds[]) and flattens levels" do
    json = <<-JSON
    { "jsonVersion": "1.5.3", "defaultGridSize": 16, "bgColor": "#000000", "externalLevels": false,
      "defs": { "tilesets": [], "layers": [], "entities": [], "enums": [] },
      "levels": [],
      "worlds": [
        { "identifier": "Overworld", "iid": "w1", "worldLayout": "GridVania", "worldGridWidth": 256, "worldGridHeight": 256,
          "levels": [ { "identifier": "A", "iid": "a", "uid": 0, "worldX": 0, "worldY": 0, "pxWid": 16, "pxHei": 16, "fieldInstances": [], "layerInstances": [] } ] },
        { "identifier": "Dungeon", "iid": "w2", "worldLayout": "Free", "worldGridWidth": 0, "worldGridHeight": 0,
          "levels": [ { "identifier": "B", "iid": "b", "uid": 1, "worldX": 0, "worldY": 0, "pxWid": 16, "pxHei": 16, "fieldInstances": [], "layerInstances": [] } ] }
      ]
    }
    JSON
    p = Flock::Ldtk::Project.parse(json)
    p.worlds.size.should eq(2)
    p.worlds[0].identifier.should eq("Overworld")
    p.worlds[0].world_layout.should eq("GridVania")
    p.levels.map(&.identifier).should eq(["A", "B"]) # flattened across worlds
  end

  it "parses level neighbours and resolves them" do
    json = <<-JSON
    { "jsonVersion": "1.5.3", "defaultGridSize": 16, "bgColor": "#000000", "externalLevels": false,
      "defs": { "tilesets": [], "layers": [], "entities": [], "enums": [] },
      "levels": [
        { "identifier": "A", "iid": "a", "uid": 0, "worldX": 0, "worldY": 0, "pxWid": 16, "pxHei": 16, "fieldInstances": [], "layerInstances": [],
          "__neighbours": [ { "levelIid": "b", "dir": "e" } ] },
        { "identifier": "B", "iid": "b", "uid": 1, "worldX": 16, "worldY": 0, "pxWid": 16, "pxHei": 16, "fieldInstances": [], "layerInstances": [],
          "__neighbours": [ { "levelIid": "a", "dir": "w" } ] }
      ]
    }
    JSON
    p = Flock::Ldtk::Project.parse(json)
    a = p.level("A").not_nil!
    a.neighbours.should eq([{"b", "e"}])
    p.neighbours(a).map(&.identifier).should eq(["B"])
    p.level_by_iid("b").not_nil!.identifier.should eq("B")
  end

  it "loads external levels (.ldtkl) referenced by the project" do
    dir = File.tempname("flock_ldtk")
    Dir.mkdir_p(dir)
    File.write(File.join(dir, "Level_0.ldtkl"), <<-JSON)
    { "identifier": "Level_0", "iid": "l", "uid": 0, "worldX": 0, "worldY": 0, "pxWid": 32, "pxHei": 32,
      "fieldInstances": [],
      "layerInstances": [ { "__identifier": "Tiles", "__type": "Tiles", "__cWid": 2, "__cHei": 2,
        "__gridSize": 16, "layerDefUid": 10, "pxTotalOffsetX": 0, "pxTotalOffsetY": 0, "__opacity": 1,
        "visible": true, "__tilesetRelPath": "s.png", "__tilesetDefUid": 1,
        "gridTiles": [ { "px": [0,0], "src": [0,0], "f": 0, "t": 0 } ],
        "autoLayerTiles": [], "intGridCsv": [], "entityInstances": [] } ] }
    JSON
    File.write(File.join(dir, "world.ldtk"), <<-JSON)
    { "jsonVersion": "1.5.3", "defaultGridSize": 16, "bgColor": "#000000", "externalLevels": true,
      "defs": {
        "tilesets": [ { "uid": 1, "identifier": "S", "relPath": "s.png", "pxWid": 32, "pxHei": 32, "tileGridSize": 16 } ],
        "layers": [ { "uid": 10, "identifier": "Tiles", "type": "Tiles" } ], "entities": [], "enums": [] },
      "levels": [ { "identifier": "Level_0", "iid": "l", "uid": 0, "worldX": 0, "worldY": 0,
        "pxWid": 32, "pxHei": 32, "externalRelPath": "Level_0.ldtkl", "layerInstances": null } ] }
    JSON

    p = Flock::Ldtk::Project.load(File.join(dir, "world.ldtk"))
    lvl = p.levels.first
    lvl.external_rel_path.should eq("Level_0.ldtkl")
    tiles = lvl.layers.find { |l| l.identifier == "Tiles" }.not_nil!
    tiles.tiles.size.should eq(1) # pulled from the .ldtkl

    File.delete(File.join(dir, "Level_0.ldtkl"))
    File.delete(File.join(dir, "world.ldtk"))
    Dir.delete(dir)
  end

  it "reads root levels when `worlds` is an empty array (single-world projects)" do
    p = Flock::Ldtk::Project.parse(PROJECT.sub(%("levels": [), %("worlds": [], "levels": [)))
    p.worlds.size.should eq(1)
    p.levels.map(&.identifier).should eq(["Level_0"])
  end

  it "accepts an entity whose __tile is null" do
    json = PROJECT.sub(%({ "tilesetUid": 1, "x": 0, "y": 0, "w": 16, "h": 16 }), "null")
    json.should contain(%("__tile": null))
    ent = Flock::Ldtk::Project.parse(json).levels.first.layers.first.entities.first
    ent.identifier.should eq("Player")
    ent.tile.should be_nil
  end

  it "lays linear worlds out end to end (LDtk writes worldX/worldY = -1)" do
    level = ->(n : String) {
      %({ "identifier": "#{n}", "iid": "#{n}", "uid": 0, "worldX": -1, "worldY": -1, "pxWid": 100, "pxHei": 40, "layerInstances": [] })
    }
    levels = "[#{level.call("A")}, #{level.call("B")}, #{level.call("C")}]"
    pos = ->(json : String) { Flock::Ldtk::Project.parse(json).levels.map { |l| {l.world_x, l.world_y} } }

    pos.call(%({ "defs": {}, "worldLayout": "LinearHorizontal", "worlds": [], "levels": #{levels} }))
      .should eq([{0, 0}, {100, 0}, {200, 0}])
    pos.call(%({ "defs": {}, "worldLayout": "LinearVertical", "worlds": [], "levels": #{levels} }))
      .should eq([{0, 0}, {0, 40}, {0, 80}])
    # Multi-worlds: the layout is per world.
    pos.call(%({ "defs": {}, "levels": [], "worlds": [ { "worldLayout": "LinearHorizontal", "levels": #{levels} } ] }))
      .should eq([{0, 0}, {100, 0}, {200, 0}])
    # Manual layouts keep the file's positions.
    pos.call(%({ "defs": {}, "worldLayout": "Free", "levels": #{levels} })).should eq([{-1, -1}] * 3)
  end

  it "reads entity def colors (hex strings)" do
    Flock::Ldtk::Project.parse(PROJECT).entity_def("Player").not_nil!.color.should eq("#00FF00")
  end

  it "raises LdtkError for a non-object root and for out-of-range integers" do
    expect_raises(Flock::Ldtk::LdtkError) { Flock::Ldtk::Project.parse("[]") }
    expect_raises(Flock::Ldtk::LdtkError) do
      Flock::Ldtk::Project.parse(PROJECT.sub(%("pxWid": 64, "pxHei": 64, "__bg), %("pxWid": 99999999999, "pxHei": 64, "__bg)))
    end
  end

  it "reads worldDepth, defaulting to 0" do
    Flock::Ldtk::Project.parse(PROJECT).levels.first.world_depth.should eq(0)
    Flock::Ldtk::Project.parse(PROJECT.sub(%("worldX": 0), %("worldDepth": 2, "worldX": 0)))
      .levels.first.world_depth.should eq(2)
  end
end
