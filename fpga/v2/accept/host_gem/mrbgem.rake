# accept の host の VM (build_config/fpga-accept.rb) にだけ入れる、mruby の test の C の helper (乖離表 D31)。
# mruby は test の C を mrbtest にだけ link するので、同じ C の file をこの gem の src/helpers.c から読み込む
MRuby::Gem::Specification.new("fpga-accept-helpers") do |spec|
  spec.license = "MIT"
  spec.author = "bash0C7"
  spec.summary = "C helpers of mruby's own tests, for the acceptance host VM"

  mruby = File.join(MRUBY_ROOT, "mrbgems", "picoruby-mruby", "lib", "mruby", "mrbgems")
  spec.cc.include_paths << File.join(mruby, "mruby-test") << File.join(mruby, "mruby-task", "test") << File.join(mruby, "mruby-task", "include")
end
