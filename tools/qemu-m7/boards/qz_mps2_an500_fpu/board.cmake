set(SUPPORTED_EMU_PLATFORMS qemu)
set(QEMU_CPU_TYPE cortex-m7)
set(QEMU_BOARD_FLAGS
  -cpu ${QEMU_CPU_TYPE}
  -machine mps2-an500
  -vga none
  # The image starts with its vector table at 0x60000000 (the dts). The
  # machine's ARMv7M container passes init-nsvtor to the CPU, so it is set
  # there, not on cortex-m7-arm-cpu (QEMU 8.2).
  -global armv7m.init-nsvtor=0x60000000
  )
include(${ZEPHYR_BASE}/boards/common/qemu.board.cmake)
