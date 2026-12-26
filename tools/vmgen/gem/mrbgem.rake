MRuby::Gem::Specification.new('picoruby-vmgen_bench') do |spec|
  spec.license = 'MIT'
  spec.author  = 'bash0C7'
  spec.summary = 'Run the same mruby bytecode on this VM and on the VM generated from the one-chip mruby microcode'
  # Require-free (no Ruby half): VMGen registers at mrb_open.
  spec.cc.flags << %w[-O2 -fno-strict-aliasing -fwrapv -ffp-contract=off]
  spec.cc.defines << 'MEM_BYTES' << 'VM_CAPTURE'
end
