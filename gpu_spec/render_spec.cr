# Specs of the render layer. They need a GPU adapter, SDL3 and `shards install`, so they live
# outside spec/ (which stays headless):
#
#   crystal spec gpu_spec
require "spec"
require "file_utils"
require "../src/flock-ldtk"

GPU = Flock.headless_context(8, 8)
DIR = File.tempname("flock_ldtk_gpu")

# A 2x2 24-bit white BMP.
def write_bmp(path : String) : Nil
  le = IO::ByteFormat::LittleEndian
  File.open(path, "wb") do |io|
    io.write("BM".to_slice)
    {70_u32, 0_u32, 54_u32, 40_u32}.each { |v| io.write_bytes(v, le) }
    {2_i32, 2_i32}.each { |v| io.write_bytes(v, le) }
    {1_u16, 24_u16}.each { |v| io.write_bytes(v, le) }
    {0_u32, 16_u32, 2835_u32, 2835_u32, 0_u32, 0_u32}.each { |v| io.write_bytes(v, le) }
    2.times { io.write(Bytes[255, 255, 255, 255, 255, 255, 0, 0]) }
  end
end

def level(name : String, bg : String, depth : Int32 = 0) : String
  %({ "identifier": "#{name}", "iid": "#{name}", "uid": 0, "worldX": 0, "worldY": 0, "pxWid": 16, "pxHei": 16,
      "worldDepth": #{depth}, "bgRelPath": "#{bg}", "layerInstances": [] })
end

def project(*levels : String) : Flock::Ldtk::Project
  Flock::Ldtk::Project.parse(%({ "defs": {}, "worldLayout": "Free", "levels": [#{levels.join(",")}] }), DIR)
end

describe "Flock::Ldtk.render" do
  before_all do
    Dir.mkdir_p(DIR)
    write_bmp(File.join(DIR, "bg.bmp"))
  end
  after_all { FileUtils.rm_rf(DIR) }

  it "loads a background image shared by several levels once" do
    world = Flock::World.new
    owned = Flock::Ldtk.render(project(level("A", "bg.bmp"), level("B", "bg.bmp")), world, GPU)
    owned.size.should eq(1)
    owned.each(&.release)
  end

  it "despawns what it spawned and re-raises when an image is missing" do
    world = Flock::World.new
    kept = world.spawn
    world.add(kept, Flock::Sprite.new(Flock::Vec2.new(1, 1)))
    expect_raises(Exception, /missing\.bmp/) do
      Flock::Ldtk.render(project(level("A", "bg.bmp"), level("B", "missing.bmp")), world, GPU)
    end
    world.storage(Flock::Sprite).entities.should eq([kept])
  end

  it "stacks levels by worldDepth" do
    world = Flock::World.new
    # "Above" comes first in the file but sits at a greater depth.
    pr = Flock::Ldtk::Project.parse(%({ "defs": {}, "levels": [
      { "identifier": "Above", "uid": 0, "worldDepth": 1, "pxWid": 30, "pxHei": 16, "layerInstances": [] },
      { "identifier": "Below", "uid": 1, "worldDepth": 0, "pxWid": 20, "pxHei": 16, "layerInstances": [] } ] }))
    Flock::Ldtk.render(pr, world, GPU)
    z = {} of Float32 => Float32
    world.query(Flock::Sprite) { |_e, s| z[s.value.size.x] = s.value.z }
    z[30.0f32].should be > z[20.0f32]
  end

  it "refuses a second install" do
    File.write(File.join(DIR, "w.ldtk"), %({ "defs": {}, "levels": [] }))
    app = Flock::App.new
    app.world.insert_resource(GPU)
    2.times { Flock::Ldtk.install(app, File.join(DIR, "w.ldtk")) }
    expect_raises(Exception, /called twice/) { app.startup }
  end
end
