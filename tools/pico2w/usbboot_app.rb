require "machine"
# Enter the ROM USB bootloader so the host can flash with picotool.
Machine.reboot(bootloader: true)
