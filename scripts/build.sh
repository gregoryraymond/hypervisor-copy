#!/bin/sh

set -euo pipefail

ARCH_SUFF=i
ARCH=32

SCRIPT_DIR=$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )
pushd $SCRIPT_DIR

RUSTFLAGS="-C link-arg=-Thypervisor.ld -C linker=rust-lld" \
  cargo build --bin hypervisor --target riscv$ARCH$ARCH_SUFF-unknown-none-elf

cp ../target/riscv$ARCH$ARCH_SUFF-unknown-none-elf/debug/hypervisor hypervisor.elf

qemu-system-riscv"${ARCH}" \
    -machine virt \
    -cpu rv$ARCH \
    -bios default \
    -smp 1 \
    -m 128M \
    -nographic \
    -d cpu_reset,unimp,guest_errors,int -D qemu.log \
    -serial mon:stdio \
    --no-reboot \
    -kernel hypervisor.elf

popd