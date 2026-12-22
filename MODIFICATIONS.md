# FlClash 0.9.6 · main

This Windows variant ports the custom main desktop from ed2d8c69. It retains the floating sidebar, blue selection, fixed dashboard and original application and tray icons. The separate dashboard editor and usage statistics are available in Tools.

The upstream baseline is concord-net/FlClash v0.9.6 (dc3f6201). The 隧道 page configures primary and fallback directories. A local Rust relay discovers the peer and binds the selected physical interface. Concord runs WireGuard and uses it as the dialer for the selected static subscription. Turning off the relay alone keeps this route in place. Turn off the route extension to restore the original outbound paths. Dynamic proxy providers are unsupported for this feature.

New backups omit tunnel credentials. Restoration preserves the current device's tunnel settings when credentials are absent. Windows update checks lead to the matching fork workflow. See [Windows build instructions](WINDOWS_BUILD.md) for reproducible build inputs.

Original copyright and license notices remain in place.
