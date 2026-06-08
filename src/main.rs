#![no_std]
#![no_main]

#[macro_use]
mod print;
mod trap;

use core::{arch::asm, panic::PanicInfo};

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

unsafe extern "C" {
    static mut __bss: u8;
    static mut __bss_end: u8;
        static mut __heap: u8;
    static mut __heap_end: u8;
}

fn main() -> ! {
    unsafe {
        let bss_start = &raw mut __bss;
        let bss_size = (&raw mut __bss_end as usize) - (&raw mut __bss as usize);
        core::ptr::write_bytes(bss_start, 0, bss_size);

        asm!("csrw stvec, {}", in(reg) trap::trap_handler as *const () as usize);
        
        asm!("unimp");
    }
    println!("Entering infinite loop...");
    loop {

    }
}

#[panic_handler]
pub fn panic_handler(info: &PanicInfo) -> ! {
    println!("panic: {}", info);
    loop {
        unsafe {
            core::arch::asm!("wfi"); // Wait for an interrupt
        }
    }
}