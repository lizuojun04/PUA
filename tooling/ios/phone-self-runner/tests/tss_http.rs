#![allow(dead_code, unexpected_cfgs)]

pub use idevice::{IdeviceError, ReadWrite};

#[path = "../.upstream/idevice/src/http.rs"]
mod http;
