require "minitest/autorun"
require_relative "pins"

class Esp32PinsTest < Minitest::Test
  def test_the_idf_must_be_the_one_r2p2_esp32_names
    assert_nil Esp32Pins.check_idf!("ARG ESP_IDF_DOCKER_TAG=v#{Esp32Pins::IDF_VERSION}\nFROM espressif/idf:${ESP_IDF_DOCKER_TAG}\n")
    ["ARG ESP_IDF_DOCKER_TAG=v0.0.1\n", ""].each { |dockerfile| assert_raises(RuntimeError) { Esp32Pins.check_idf!(dockerfile) } }
  end
end
