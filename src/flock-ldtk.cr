# flock-ldtk — parse LDtk projects and render them with the Flock engine.
#
#   require "flock-ldtk"
#
#   project = Flock::Ldtk::Project.load("assets/world.ldtk")
#   textures = Flock::Ldtk.render(project, world, gpu)
#
# The parser (`Flock::Ldtk::Project`) is pure Crystal and can be used headless via
# `require "flock/ldtk/ldtk"`; this entry point also pulls in the Flock renderer, which
# needs the native GPU/window stack (sibling shard, relative path).
require "./flock/ldtk/ldtk"
require "./flock/ldtk/render"
