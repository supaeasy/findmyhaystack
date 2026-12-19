use std::{env, fs, path::PathBuf};
fn main() {
    println!("cargo:rustc-check-cfg=cfg(pico2)");
    let memory = match env::var("TARGET").unwrap().as_str() {
        "thumbv6m-none-eabi" => {
            "MEMORY {
            BOOT2 : ORIGIN = 0x10000000, LENGTH = 256
            FLASH : ORIGIN = 0x10000100, LENGTH = 2048K - 256
            RAM : ORIGIN = 0x20000000, LENGTH = 264K
        }
        SECTIONS { .boot2 : { KEEP(*(.boot2)); } > BOOT2 } INSERT BEFORE .vector_table;"
        }
        "thumbv8m.main-none-eabihf" => {
            println!("cargo:rustc-cfg=pico2");
            "MEMORY {
                FLASH : ORIGIN = 0x10000000, LENGTH = 4096K
                RAM : ORIGIN = 0x20000000, LENGTH = 512K
            }
            SECTIONS { .start_block : { KEEP(*(.start_block)); } > FLASH } INSERT AFTER .vector_table;
            _stext = ADDR(.start_block) + SIZEOF(.start_block);"
        }
        _ => return,
    };
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    fs::write(out.join("memory.x"), memory).unwrap();
    println!("cargo:rustc-link-search={}", out.display());
    println!("cargo:rustc-link-arg=-Tlink.x");
    println!("cargo:rerun-if-changed=build.rs");
}
