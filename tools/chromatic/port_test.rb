require "minitest/autorun"
require "tmpdir"
require_relative "port"

class ChromaticPortTest < Minitest::Test
  IOREG = <<~OUT.freeze
    +-o USB2.0 Hub@01100000  <class IOUSBHostDevice, id 0x1>
      {
        "USB Product Name" = "USB2.0 Hub"
      }
    +-o Chromatic - Player 1@01110000  <class IOUSBHostDevice, id 0x2>
      {
        "USB Product Name" = "Chromatic - Player 1"
        "idVendor" = 14158
      }
      +-o IOUSBHostInterface@2  <class IOUSBHostInterface>
        +-o AppleUSBACMData  <class AppleUSBACMData>
          +-o IOModemSerialStreamSync  <class IOModemSerialStreamSync>
            +-o IOSerialBSDClient  <class IOSerialBSDClient>
                {
                  "IOCalloutDevice" = "/dev/cu.usbmodem1101"
                }
    +-o GWU2X@01120000  <class IOUSBHostDevice, id 0x3>
      {
        "USB Product Name" = "GWU2X"
      }
      +-o IOSerialBSDClient  <class IOSerialBSDClient>
          {
            "IOCalloutDevice" = "/dev/cu.usbserial-0001"
          }
  OUT

  def test_ioreg_picks_chromatic_only
    assert_equal ["/dev/cu.usbmodem1101"], ChromaticPort.from_ioreg(IOREG)
  end

  def test_env_override
    assert_equal "/dev/ttyX", ChromaticPort.find(env: { "CHROMATIC_PORT" => "/dev/ttyX" })
  end

  def test_sysfs_by_vendor_id
    Dir.mktmpdir do |root|
      %w[ttyACM0 ttyACM1].each_with_index do |tty, i|
        usb = File.join(root, "devices", "usb#{i}")
        intf = File.join(usb, "#{i}-1:1.0")
        FileUtils.mkdir_p intf
        File.write(File.join(usb, "idVendor"), i.zero? ? "2e8a\n" : "374e\n")
        FileUtils.mkdir_p File.join(root, "class", tty)
        File.symlink(intf, File.join(root, "class", tty, "device"))
      end
      assert_equal ["/dev/ttyACM1"], ChromaticPort.from_sysfs(File.join(root, "class"))
    end
  end
end
