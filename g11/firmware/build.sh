#!/usr/bin/env bash
# Build the G11 ARM Cortex-A9 bare-metal application.
# Default toolchain is the Zephyr SDK arm-zephyr-eabi GCC on the FPGA host.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ARM_CC="${ARM_CC:-arm-zephyr-eabi-gcc}"
ARM_OBJCOPY="${ARM_OBJCOPY:-$(dirname "$ARM_CC")/arm-zephyr-eabi-objcopy}"
ARM_SIZE="${ARM_SIZE:-$(dirname "$ARM_CC")/arm-zephyr-eabi-size}"
OUT="${G11_FW_OUT:-$HERE/build}"
mkdir -p "$OUT"
cd "$HERE"
"$ARM_CC" -O2 -marm -mcpu=cortex-a9 -mfloat-abi=soft -nostdlib -ffreestanding \
  -fno-builtin -fno-stack-protector -fno-pic -fno-unwind-tables \
  -fno-asynchronous-unwind-tables -Wall -Wextra -std=gnu11 \
  -T linker.ld -Wl,--build-id=none -Wl,-Map="$OUT/tc11_fw.map" \
  -o "$OUT/tc11_fw.elf" start.S cache.c g11_math.c g11_ref.c firmware.c -lgcc
"$ARM_OBJCOPY" -O binary "$OUT/tc11_fw.elf" "$OUT/tc11_fw.bin"
"$ARM_SIZE" "$OUT/tc11_fw.elf" | tee "$OUT/tc11_fw.size"
sha256sum "$OUT/tc11_fw.elf" "$OUT/tc11_fw.bin" | tee "$OUT/tc11_fw.sha256"
