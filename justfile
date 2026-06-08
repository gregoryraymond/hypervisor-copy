# RISC-V hypervisor — task runner
#
# Run `just` (or `just --list`) to see every recipe.
# --- configuration -----------------------------------------------------------
# Target ISA: width ("32"/"64") and base-ISA suffix ("i", "gc", ...).

arch := "32"
arch_suff := "i"
target := "riscv" + arch + arch_suff + "-unknown-none-elf"
elf := "hypervisor.elf"

# Use the custom linker script and rust-lld.

rustflags := "-C link-arg=-Thypervisor.ld -C linker=rust-lld"

# --- recipes -----------------------------------------------------------------

# List available recipes.
default:
    @just --list

# Compile the kernel and copy the ELF to hypervisor.elf.
build:
    RUSTFLAGS="{{ rustflags }}" cargo build --bin hypervisor --target {{ target }}
    cp target/{{ target }}/debug/hypervisor {{ elf }}

# Build, then boot under QEMU with exception logging to qemu.log.
run: build
    qemu-system-riscv{{ arch }} \
        -machine virt \
        -cpu rv{{ arch }} \
        -bios default \
        -smp 1 \
        -m 128M \
        -nographic \
        -d cpu_reset,unimp,guest_errors,int -D qemu.log \
        -serial mon:stdio \
        --no-reboot \
        -kernel {{ elf }}

# Boot just the SBI firmware under QEMU (no kernel) — firmware sanity check.
firmware:
    qemu-system-riscv{{ arch }} \
        -machine virt \
        -bios default \
        -nographic \
        -serial mon:stdio \
        --no-reboot

# Format the source.
fmt:
    cargo fmt

# Lint with clippy against the bare-metal target.
clippy:
    RUSTFLAGS="{{ rustflags }}" cargo clippy --bin hypervisor --target {{ target }}

# Type-check (also runs the linker script via the build).
check:
    RUSTFLAGS="{{ rustflags }}" cargo check --bin hypervisor --target {{ target }}

# Remove build artifacts and logs.
clean:
    cargo clean
    rm -f {{ elf }} qemu.log
