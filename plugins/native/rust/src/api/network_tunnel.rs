pub fn configure_network_tunnel(config_json: String) -> Result<(), String> {
    #[cfg(windows)]
    return crate::network_tunnel::configure(&config_json);
    #[cfg(not(windows))]
    {
        let _ = config_json;
        Err("Network tunnel is supported on Windows only".into())
    }
}

pub fn network_tunnel_status() -> String {
    #[cfg(windows)]
    return crate::network_tunnel::status();
    #[cfg(not(windows))]
    "{\"running\":false}".into()
}

pub fn refresh_network_tunnel() -> bool {
    #[cfg(windows)]
    return crate::network_tunnel::refresh();
    #[cfg(not(windows))]
    false
}

pub fn network_tunnel_network_changed() -> bool {
    #[cfg(windows)]
    return crate::network_tunnel::network_changed();
    #[cfg(not(windows))]
    false
}

pub fn stop_network_tunnel() {
    #[cfg(windows)]
    crate::network_tunnel::stop();
}
