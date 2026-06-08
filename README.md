<a id="top"></a>

# hypervisor

[![Status](https://img.shields.io/badge/status-experimental-e8a33d?style=flat-square)](#-about)
[![Language](https://img.shields.io/badge/Rust-no__std-orange?style=flat-square)](https://www.rust-lang.org)
[![Edition](https://img.shields.io/badge/edition-2024-orange?style=flat-square)](https://doc.rust-lang.org/edition-guide/)
[![ISA](https://img.shields.io/badge/ISA-RISC--V%20RV32-5277C3?style=flat-square)](https://riscv.org)
[![Boot](https://img.shields.io/badge/boot-OpenSBI%20%2F%20SBI-1d76db?style=flat-square)](https://github.com/riscv-software-src/opensbi)
[![Emulator](https://img.shields.io/badge/runs%20on-QEMU%20virt-ff6600?style=flat-square)](https://www.qemu.org)

A from-scratch **RISC-V hypervisor kernel** written in pure `no_std`
Rust. It boots in supervisor (S-) mode on top of [OpenSBI](https://github.com/riscv-software-src/opensbi),
installs its own trap vector, and decodes and reports every exception
the hart can raise — the groundwork a hypervisor needs before it can
trap-and-emulate a guest.

> 🧪 **This is an early-stage skeleton, not yet a working VMM.**
> What runs today: SBI boot handoff → stack + `.bss` setup → S-mode
> trap vector install → a deliberate illegal-instruction self-test
> that exercises the handler, prints a decoded diagnostic over the SBI
> console, and halts. The RISC-V H-extension virtualization layer
> (VS-mode, two-stage translation, guest entry) is the [roadmap](#-roadmap).

The whole thing is three small source files (`main.rs`, `trap.rs`,
`print.rs`), a linker script that places the image at `0x8020_0000`,
and a [`justfile`](justfile) that builds for `riscv32i` and boots the
result under QEMU's `virt` machine. No build system beyond Cargo, no
external crates — just the core library and inline assembly.

## Table of contents

- [🧭 About](#-about)
- [✨ What it does](#-what-it-does)
- [🧠 How it works](#-how-it-works)
- [🧱 Memory layout](#-memory-layout)
- [🪤 Trap handling](#-trap-handling)
- [📟 Console output](#-console-output)
- [🚀 Quick start](#-quick-start)
- [📂 Layout](#-layout)
- [🧰 Local development](#-local-development)
- [🐛 Debugging](#-debugging)
- [🚧 Roadmap](#-roadmap)
- [🤝 Contributing](#-contributing)
- [☕ Support the project](#-support-the-project)
- [📃 License](#-license)

## 🧭 About

This is a bare-metal RISC-V kernel that aims to grow into a type-1
hypervisor using the RISC-V **H (hypervisor) extension**. A hypervisor
lives in HS-mode, runs guests in virtualized supervisor (VS) mode, and
intercepts the things a guest isn't allowed to do directly — so the
very first capability it needs is a solid, well-instrumented trap path.
That is what this repository implements right now.

There is no OS, no allocator in use, and no virtualization yet. The
program is deliberately minimal so the boot-to-trap pipeline is
auditable end to end: you can read `main.rs`, follow every instruction
into `trap.rs`, and see exactly what the hardware reports when an
exception fires. Everything else gets built on top of this.

The trap decode table in [`src/trap.rs`](src/trap.rs) already
enumerates the hypervisor-specific causes — *environment call from
VS-mode*, *instruction / load / store guest-page fault*, *virtual
instruction* — so the scaffolding is shaped for where this is going,
not just where it is.

## ✨ What it does

Today, end to end:

- **Boots under SBI.** `ENTRY(boot)` is the ELF entry point; OpenSBI
  hands control to it in S-mode at `0x8020_0000`.
- **Sets up its own stack** from the `__stack_top` symbol the linker
  script reserves (1 MiB), then jumps to `main`.
- **Zeroes `.bss`** between the `__bss` / `__bss_end` linker symbols
  before any Rust code that might rely on zero-initialized statics.
- **Installs an S-mode trap vector** by writing the address of
  `trap_handler` into the `stvec` CSR (direct mode).
- **Self-tests the trap path** by executing `unimp`, a guaranteed
  illegal instruction, to prove traps are dispatched correctly.
- **Decodes and reports the trap.** The handler reads `scause`,
  `sepc`, and `stval`, maps the cause to a human-readable string, and
  panics with a single diagnostic line.
- **Prints over the SBI console** using the SBI legacy `putchar` call,
  wired into a `core::fmt::Write` implementation and a `println!`
  macro.
- **Halts cleanly.** The panic handler emits the message and parks the
  hart in a `wfi` loop.

Expected output on a correct run (the address and `stval` reflect the
`unimp` encoding):

```text
panic: panicked at src/trap.rs:50:5:
trap handler: illegal instruction at 0x80200fe0 (stval=0xc0001073)
```

## 🧠 How it works

The boot-to-halt pipeline, step by step:

| # | Where | What happens |
|---|-------|--------------|
| 1 | QEMU | Loads OpenSBI (M-mode firmware) and the kernel ELF at `0x8020_0000`. |
| 2 | OpenSBI | Initializes the platform, delegates exceptions to S-mode, and jumps to the ELF entry in S-mode. |
| 3 | `boot` (`.text.boot`) | `la sp, __stack_top` to set the stack pointer, then `j main`. |
| 4 | `main` | Zeroes `.bss`, writes `trap_handler` into `stvec`, executes `unimp`. |
| 5 | hardware | `unimp` raises *illegal instruction*; the hart vectors to `stvec`. |
| 6 | `trap_handler` | Reads `scause` / `sepc` / `stval`, decodes the cause, `panic!`s. |
| 7 | `panic_handler` | Prints `panic: …` over SBI, then loops on `wfi`. |

The entry stub is the only hand-written assembly in the boot path:

```rust
#[unsafe(no_mangle)]
#[unsafe(link_section = ".text.boot")]
pub extern "C" fn boot() -> ! {
    unsafe {
        asm!(
            "la sp, __stack_top",
            "j {main}",
            main = sym main,
            options(noreturn)
        )
    }
}
```

> ⚠️ **Trap-vector alignment matters.** `stvec`'s low two bits are the
> trap **MODE** field, so the handler's address *must* be 4-byte
> aligned (mode `0` = direct). The linker script places `.text.stvec`
> behind an explicit `ALIGN(4)` ahead of the greedy `*(.text.*)` glob
> for exactly this reason — an unaligned vector encodes a reserved mode
> that the hardware rejects, leaving `stvec` at `0` and the deliberate
> `unimp` trapping forever.

## 🧱 Memory layout

Defined entirely in [`hypervisor.ld`](hypervisor.ld). The image is
linked to load and run at `0x8020_0000` — the address OpenSBI jumps to
on the QEMU `virt` machine.

| Region | Contents | Notes |
|--------|----------|-------|
| `0x8020_0000` | `.text` | `.text.boot` first (entry), then `.text.stvec` (4-byte aligned), then the rest. |
| ↓ | `.rodata` | `ALIGN(4)`. |
| ↓ | `.data` | `ALIGN(4)`. |
| ↓ | `.bss` | bracketed by `__bss` / `__bss_end`, zeroed at boot. |
| ↓ | **stack** | 1 MiB, top exported as `__stack_top`. |
| ↓ | **heap** | 100 MiB reserved as `__heap` / `__heap_end` — region only; no allocator is wired up yet. |

`.eh_frame` is discarded — there is no unwinder in a `no_std` kernel.

## 🪤 Trap handling

[`src/trap.rs`](src/trap.rs) installs a single S-mode handler that
reads the cause/context CSRs via a small `read_csr!` macro and turns
the numeric `scause` into a readable string. The full decode table:

| `scause` | Exception |
|---------:|-----------|
| 0  | instruction address misaligned |
| 1  | instruction access fault |
| 2  | illegal instruction |
| 3  | breakpoint |
| 4  | load address misaligned |
| 5  | load access fault |
| 6  | store/AMO address misaligned |
| 7  | store/AMO access fault |
| 8  | environment call from U/VU-mode |
| 9  | environment call from HS-mode |
| 10 | environment call from VS-mode |
| 11 | environment call from M-mode |
| 12 | instruction page fault |
| 13 | load page fault |
| 15 | store/AMO page fault |
| 20 | instruction guest-page fault |
| 21 | load guest-page fault |
| 22 | virtual instruction |
| 23 | store/AMO guest-page fault |

The handler currently treats every trap as fatal: it `panic!`s with
the decoded cause, `sepc`, and `stval`. It does **not** yet save or
restore guest context — that is the next milestone toward emulation.

## 📟 Console output

There is no UART driver. [`src/print.rs`](src/print.rs) talks to the
firmware instead, using the SBI **legacy console putchar** call
(`a7 = 1`) via `ecall`:

```rust
pub fn sbi_putchar(ch: u8) {
    unsafe {
        asm!(
            "ecall",
            in("a6") 0,
            in("a7") 1,
            inout("a0") ch as usize => _,
            out("a1") _
        );
    }
}
```

That single primitive backs a `core::fmt::Write` implementation, which
in turn backs a `println!` macro — so the rest of the kernel can format
freely without knowing anything about the console.

## 🚀 Quick start

### Prerequisites

- A Rust toolchain (`rust-toolchain.toml` pins **stable** and adds the
  `riscv32i-unknown-none-elf` target automatically).
- [`just`](https://github.com/casey/just) — the command runner.
- `qemu-system-riscv32`.
- **RISC-V 32-bit OpenSBI firmware.** The recipes pass `-bios default`,
  which works only if your QEMU bundles the `riscv32` OpenSBI build.
  Many distributions ship only the `riscv64` firmware — see
  [Debugging](#-debugging) if you hit *"Unable to find the RISC-V
  BIOS"*.

### Build and run

```sh
just run     # build for riscv32 + boot under QEMU with logging
```

The `run` recipe builds the kernel, copies it to `hypervisor.elf`, and
boots it under QEMU with exception logging enabled (`-d` → `qemu.log`).
To boot just the SBI firmware with no kernel (a quick sanity check):

```sh
just firmware
```

Run `just` on its own to list every recipe.

### Build only

```sh
RUSTFLAGS="-C link-arg=-Thypervisor.ld -C linker=rust-lld" \
  cargo build --bin hypervisor --target riscv32i-unknown-none-elf
```

## 📂 Layout

```
hypervisor-copy/
├── Cargo.toml             # crate manifest (edition 2024, single [[bin]], no deps)
├── Cargo.lock
├── rust-toolchain.toml    # pins stable + the riscv32i-unknown-none-elf target
├── hypervisor.ld          # linker script — load at 0x8020_0000, stack + heap, stvec alignment
├── justfile               # task runner: build / run / firmware / fmt / clippy / check / clean
├── src/
│   ├── main.rs            # boot entry, .bss zeroing, stvec setup, unimp trap self-test
│   ├── trap.rs            # S-mode trap handler + full scause decode table
│   └── print.rs           # SBI console putchar + Printer (fmt::Write) + println! macro
└── .vscode/
    ├── launch.json        # LLDB launch config that runs `just run`
    └── settings.json      # rust-analyzer target = riscv32i-unknown-none-elf
```

## 🧰 Local development

The project is plain Cargo, wrapped in a [`justfile`](justfile) that
sets the two RUSTFLAGS the build needs (`-Thypervisor.ld` to use the
custom linker script, `rust-lld` as the linker). Useful recipes:

```sh
just         # list all recipes
just build   # compile + copy hypervisor.elf
just fmt     # cargo fmt
just clippy  # clippy against the riscv32i target
just check   # cargo check (also runs the linker script)
just clean   # remove build artifacts + qemu.log
```

`rust-analyzer` is preconfigured for the `riscv32i` target via
`.vscode/settings.json`, so editor diagnostics match the build.

## 🐛 Debugging

`just run` boots QEMU with rich tracing and writes it to `qemu.log`:

```
-d cpu_reset,unimp,guest_errors,int -D qemu.log
```

That captures every `riscv_cpu_do_interrupt` event (cause, `epc`,
`tval`), illegal-instruction decodes, and CPU reset register dumps —
which is how you confirm the trap path is behaving (e.g. a single
`illegal_instruction` at the `unimp`, not a runaway loop).

**"Unable to find the RISC-V BIOS `opensbi-riscv32-generic-fw_dynamic.bin`"** —
your QEMU doesn't bundle 32-bit OpenSBI. Point `-bios` at a `riscv32`
firmware explicitly, e.g.:

```sh
qemu-system-riscv32 -machine virt -cpu rv32 \
  -bios /path/to/riscv32/opensbi/generic/fw_dynamic.bin \
  -smp 1 -m 128M -nographic --no-reboot \
  -serial mon:stdio -kernel hypervisor.elf
```

The `.vscode/launch.json` LLDB configuration runs `just run` under the
debugger for source-level stepping.

## 🚧 Roadmap

Where this is headed, roughly in order:

- **Context save/restore** in the trap handler instead of a fatal
  panic — the precondition for emulating anything.
- **SBI consumer wrappers** beyond `putchar` (timer, shutdown, hart
  state) and a tidy SBI call abstraction.
- **Paging** — set up `satp`, identity-map the kernel, replace the
  reserved heap region with a real allocator.
- **H-extension bring-up** — enable the hypervisor extension, run a
  trivial payload in **VS-mode**, and handle VS-mode ecalls.
- **Two-stage translation** via `hgatp` so a guest gets its own
  address space.
- **Trap-and-emulate** of guest-page faults and virtual instructions
  (the causes already in the decode table), then loading and launching
  a real guest image.

> Note: the RISC-V H extension is most commonly exercised on **RV64**.
> This repo currently targets **RV32** (`riscv32i`); revisiting the
> target may be part of the H-extension milestone.

## 🤝 Contributing

Issues and PRs welcome. Because the codebase is tiny and low-level, the
most useful contributions are the ones that move a [roadmap](#-roadmap)
item forward without growing the boot path's surface area: keep the
boot-to-trap pipeline auditable, prefer inline assembly only where a
CSR or privileged instruction genuinely requires it, and read addresses
and sizes from the linker symbols rather than hardcoding them.

If you change the trap path, capture a `qemu.log` before and after and
describe the difference — the interrupt trace is the honest record of
what the hardware actually did.

## ☕ Support the project

If this saved you the first painful week of getting a RISC-V Rust
kernel to boot, trap, and print under SBI, a coffee keeps weekend
hacking time available for the virtualization work.

[![Buy me a coffee](https://img.shields.io/badge/buy_me_a_coffee-FFDD00?logo=buy-me-a-coffee&logoColor=000&style=for-the-badge)](https://buymeacoffee.com/gregoryraymond)
[![GitHub Sponsors](https://img.shields.io/badge/GitHub-sponsor-EA4AAA?logo=github-sponsors&logoColor=white&style=for-the-badge)](https://github.com/sponsors/gregoryraymond)

## 📃 License

No license file is committed yet, so no usage rights are granted by
default. If you'd like to use or build on this, open an issue — the
likely outcome is dual **MIT OR Apache-2.0** to match the sister
[`slint-mobile-components`](https://github.com/gregoryraymond/slint-mobile-components)
project.

---

<sub>[↑ Back to top](#top)</sub>
