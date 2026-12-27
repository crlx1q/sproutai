//! One allocator across both the native and the WebAssembly boundary.
//! Every result starts with a 4-byte little-endian length followed by UTF-8 JSON.
use std::ptr;

const MAX_INPUT: usize = 4 * 1024 * 1024;
const MAX_OUTPUT: usize = 16 * 1024 * 1024;

#[no_mangle]
pub extern "C" fn sprout_abi() -> u32 {
    1
}

#[no_mangle]
pub extern "C" fn sprout_alloc(size: u32) -> *mut u8 {
    if size == 0 || size as usize > MAX_INPUT {
        return ptr::null_mut();
    }
    Box::into_raw(vec![0u8; size as usize].into_boxed_slice()).cast::<u8>()
}

/// # Safety
/// Pass a live allocation returned by sprout_alloc or sprout_run, with its
/// exact byte length (including the four-byte header for a result) exactly once.
#[no_mangle]
pub unsafe extern "C" fn sprout_free(buffer: *mut u8, size: u32) {
    if !buffer.is_null() && size > 0 && size as usize <= MAX_OUTPUT + 4 {
        drop(Box::from_raw(ptr::slice_from_raw_parts_mut(
            buffer,
            size as usize,
        )));
    }
}

/// # Safety
/// The host owns at least size initialized bytes beginning at input.
/// The input remains caller-owned. The returned buffer is owned by the caller.
#[no_mangle]
pub unsafe extern "C" fn sprout_run(input: *const u8, size: u32) -> *mut u8 {
    if input.is_null() || size == 0 || size as usize > MAX_INPUT {
        return ptr::null_mut();
    }
    let bytes = std::slice::from_raw_parts(input, size as usize);
    let output = std::panic::catch_unwind(|| crate::run_bytes(bytes))
        .unwrap_or_else(|_| br#"{"error":"core failure"}"#.to_vec());
    if output.len() > MAX_OUTPUT {
        return ptr::null_mut();
    }
    let mut buffer = Vec::with_capacity(output.len() + 4);
    buffer.extend_from_slice(&(output.len() as u32).to_le_bytes());
    buffer.extend_from_slice(&output);
    Box::into_raw(buffer.into_boxed_slice()).cast::<u8>()
}
