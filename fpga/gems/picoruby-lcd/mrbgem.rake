MRuby::Gem::Specification.new('picoruby-lcd') do |spec|
  spec.license = 'MIT'
  spec.author  = 'R2P2-dev-harness'
  spec.summary = 'LCD.put(x, y, c) of the board model (20x9 text screen), logged to stderr'

  spec.add_dependency 'picoruby-gpio'
end
