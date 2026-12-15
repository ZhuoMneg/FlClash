#[cfg(windows)]
pub fn configure_network_tunnel(config_json: String) -> Result<(), String> {
    crate::network_tunnel::configure(&config_json)
}

#[cfg(not(windows))]
pub fn configure_network_tunnel(_config_json: String) -> Result<(), String> {
    Err("Network tunnel is supported on Windows only".into())
}

#[cfg(windows)]
pub fn network_tunnel_status() -> String {
    crate::network_tunnel::status()
}

#[cfg(not(windows))]
pub fn network_tunnel_status() -> String {
    "{\"running\":false}".into()
}

#[cfg(windows)]
pub fn refresh_network_tunnel() -> bool {
    crate::network_tunnel::refresh()
}

#[cfg(windows)]
pub fn network_tunnel_network_changed() -> bool {
    crate::network_tunnel::network_changed()
}

#[cfg(not(windows))]
pub fn network_tunnel_network_changed() -> bool {
    false
}

#[cfg(not(windows))]
pub fn refresh_network_tunnel() -> bool {
    false
}

#[cfg(windows)]
pub fn stop_network_tunnel() {
    crate::network_tunnel::stop();
}

#[cfg(not(windows))]
pub fn stop_network_tunnel() {}
