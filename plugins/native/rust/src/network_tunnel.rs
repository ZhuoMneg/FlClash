use std::fs::{self, OpenOptions};
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{IpAddr, Ipv4Addr, Shutdown, SocketAddr, TcpStream};
use std::os::windows::fs::{MetadataExt, OpenOptionsExt};
use std::os::windows::io::AsRawSocket;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde::Deserialize;
use serde_json::json;
use sha2::{Digest, Sha256};
use socket2::{Domain, Protocol, Socket, Type};
use tokio::net::{TcpSocket, UdpSocket};
use tokio::sync::watch;
use tokio::time::{sleep, timeout};
use windows_sys::Win32::NetworkManagement::IpHelper::{
    ConvertInterfaceAliasToLuid, ConvertInterfaceLuidToIndex, GetBestInterfaceEx,
};
use windows_sys::Win32::NetworkManagement::Ndis::NET_LUID_LH;
use windows_sys::Win32::Networking::WinSock::{setsockopt, IPPROTO_IP, IP_UNICAST_IF};
use windows_sys::Win32::Storage::FileSystem::{
    FILE_ATTRIBUTE_REPARSE_POINT, FILE_FLAG_OPEN_REPARSE_POINT,
};

const LOCAL_PORT: u16 = 51832;
const DIRECTORY_TIMEOUT: Duration = Duration::from_secs(4);

#[derive(Clone, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
struct Directory {
    host: String,
    #[serde(default = "directory_port")]
    port: u16,
    pin: String,
    #[serde(default)]
    token: String,
}

fn directory_port() -> u16 {
    27034
}

#[derive(Clone, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
struct Config {
    enabled: bool,
    extension: bool,
    host: String,
    port: u16,
    pin: String,
    token: String,
    #[serde(default)]
    public_key: String,
    #[serde(default)]
    cache_directory: String,
    #[serde(default)]
    interface: String,
    #[serde(default)]
    fallbacks: Vec<Directory>,
}

#[derive(Deserialize)]
struct Endpoint {
    ip: Ipv4Addr,
    port: u16,
    handshake_age: Option<i64>,
    server_time: i64,
}

#[derive(Default)]
struct State {
    home: Option<SocketAddr>,
    client: Option<SocketAddr>,
    generation: u64,
    cache_error: bool,
    physical: String,
    interface: String,
    directory_index: Option<usize>,
    last_query: Option<u64>,
    last_reply: Option<u64>,
    sent: u64,
    received: u64,
    error: String,
    error_code: String,
}

impl State {
    fn reset_interface(&mut self) {
        self.generation += 1;
        self.clear_interface();
    }

    fn clear_interface(&mut self) {
        self.last_reply = None;
        self.directory_index = None;
        self.physical.clear();
        self.interface.clear();
    }

    fn bind_failed(&mut self, error: String) {
        self.clear_interface();
        self.error_code = "interfaceBindFailed".into();
        self.error = error;
    }
}

struct Session {
    config: Config,
    state: Arc<Mutex<State>>,
    wake: watch::Sender<Update>,
    worker: thread::JoinHandle<()>,
}

#[derive(Clone)]
struct Update {
    generation: u64,
    config: Arc<Config>,
}

static SESSION: Mutex<Option<Session>> = Mutex::new(None);

fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}

fn public_ip(ip: Ipv4Addr) -> bool {
    let [a, b, _, _] = ip.octets();
    !(ip.is_private()
        || ip.is_loopback()
        || ip.is_link_local()
        || ip.is_multicast()
        || ip.is_unspecified()
        || ip.is_broadcast()
        || a == 0
        || (a == 100 && (64..=127).contains(&b))
        || (a == 198 && (18..=19).contains(&b)))
}

fn validate_directory(dir: &Directory, token_length: usize) -> Result<(), String> {
    let ip: Ipv4Addr = dir.host.parse().map_err(|_| "invalid directory IPv4")?;
    let pin = hex::decode(&dir.pin).map_err(|_| "invalid directory pin")?;
    if !public_ip(ip)
        || dir.port == 0
        || pin.len() != 32
        || !(40..=512).contains(&token_length)
        || dir.token.contains(['\r', '\n'])
    {
        return Err("invalid directory credentials".into());
    }
    Ok(())
}

fn primary(config: &Config) -> Directory {
    Directory {
        host: config.host.clone(),
        port: config.port,
        pin: config.pin.clone(),
        token: config.token.clone(),
    }
}

fn cache_path(config: &Config) -> Option<PathBuf> {
    let root = PathBuf::from(&config.cache_directory);
    if !root.is_absolute()
        || fs::symlink_metadata(&root).ok()?.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0
    {
        return None;
    }
    let identity = format!(
        "{}:{}{}{}",
        config.host, config.port, config.pin, config.public_key
    );
    let hash = Sha256::digest(identity.as_bytes());
    Some(root.join(format!("network-tunnel-{}.json", hex::encode(&hash[..8]))))
}

fn cached_endpoint(config: &Config) -> Option<SocketAddr> {
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(FILE_FLAG_OPEN_REPARSE_POINT)
        .open(cache_path(config)?)
        .ok()?;
    let metadata = file.metadata().ok()?;
    if !metadata.is_file() || metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0 {
        return None;
    }
    let mut data = Vec::new();
    file.take(4097).read_to_end(&mut data).ok()?;
    if data.len() > 4096 {
        return None;
    }
    let value: serde_json::Value = serde_json::from_slice(&data).ok()?;
    let ip: Ipv4Addr = value.get("ip")?.as_str()?.parse().ok()?;
    let port = u16::try_from(value.get("port")?.as_u64()?).ok()?;
    (public_ip(ip) && port != 0).then_some(SocketAddr::new(ip.into(), port))
}

fn save_endpoint(config: &Config, home: SocketAddr) -> std::io::Result<()> {
    let Some(path) = cache_path(config) else {
        return Ok(());
    };
    let data = json!({"ip": home.ip().to_string(), "port": home.port()}).to_string();
    let nonce = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    let temporary = path.with_file_name(format!(".tunnel-cache-{}-{nonce}", std::process::id()));
    let mut file = fs::File::create_new(&temporary)?;
    let result = file.write_all(data.as_bytes());
    drop(file);
    result
        .and_then(|_| fs::rename(&temporary, path))
        .inspect_err(|_| {
            let _ = fs::remove_file(&temporary);
        })
}

fn bind_interface(socket: &Socket, index: u32) -> Result<(), String> {
    let index = index.to_be();
    let result = unsafe {
        setsockopt(
            socket.as_raw_socket() as usize,
            IPPROTO_IP,
            IP_UNICAST_IF,
            (&index as *const u32).cast(),
            std::mem::size_of::<u32>() as i32,
        )
    };
    if result != 0 {
        return Err(std::io::Error::last_os_error().to_string());
    }
    Ok(())
}

type InterfaceResolver = fn(&str, &str) -> Result<(String, Ipv4Addr, u32), String>;

fn physical_interface(preferred: &str, host: &str) -> Result<(String, Ipv4Addr, u32), String> {
    let mut candidates = Vec::new();
    let destination: SocketAddr = format!("{host}:0")
        .parse()
        .map_err(|_| "invalid directory IPv4")?;
    let address = socket2::SockAddr::from(destination);
    let mut best = 0;
    unsafe {
        GetBestInterfaceEx(address.as_ptr().cast(), &mut best);
    }
    for adapter in ipconfig::get_adapters().map_err(|e| e.to_string())? {
        let name = adapter.friendly_name();
        let lower = format!("{} {}", name, adapter.description()).to_lowercase();
        let blocked: &[&str] = if preferred.is_empty() {
            &[
                "wireguard",
                "wintun",
                "flclash",
                "tailscale",
                "virtual",
                "vmware",
                "vethernet",
                "atrust",
            ]
        } else {
            &["wintun", "flclash"]
        };
        if (!preferred.is_empty() && name != preferred)
            || blocked.iter().any(|word| lower.contains(word))
            || adapter.oper_status() != ipconfig::OperStatus::IfOperStatusUp
            || adapter.physical_address().is_none()
        {
            continue;
        }
        let Some(ip) = adapter.ip_addresses().iter().find_map(|ip| match ip {
            IpAddr::V4(ip) if !ip.is_loopback() && !ip.is_unspecified() && !ip.is_link_local() => {
                Some(*ip)
            }
            _ => None,
        }) else {
            continue;
        };
        let alias: Vec<u16> = name.encode_utf16().chain(Some(0)).collect();
        let mut luid = NET_LUID_LH::default();
        let mut index = 0;
        let ok = unsafe {
            ConvertInterfaceAliasToLuid(alias.as_ptr(), &mut luid) == 0
                && ConvertInterfaceLuidToIndex(&luid, &mut index) == 0
        };
        if ok {
            let has_gateway = adapter
                .gateways()
                .iter()
                .any(|gateway| matches!(gateway, IpAddr::V4(v4) if !v4.is_unspecified()));
            let priority = (index != best, !has_gateway, adapter.ipv4_metric());
            candidates.push((priority, name.to_string(), ip, index));
        }
    }
    candidates.sort_by_key(|item| item.0);
    candidates
        .into_iter()
        .next()
        .map(|(_, name, ip, index)| (name, ip, index))
        .ok_or_else(|| "no physical IPv4 interface available".into())
}

struct CloseOnDrop(TcpStream);

impl Drop for CloseOnDrop {
    fn drop(&mut self) {
        let _ = self.0.shutdown(Shutdown::Both);
    }
}

async fn query_to(
    dir: Directory,
    local: Ipv4Addr,
    index: u32,
    destination: SocketAddr,
) -> Result<SocketAddr, String> {
    let socket =
        Socket::new(Domain::IPV4, Type::STREAM, Some(Protocol::TCP)).map_err(|e| e.to_string())?;
    bind_interface(&socket, index)?;
    socket
        .bind(&SocketAddr::new(local.into(), 0).into())
        .map_err(|e| e.to_string())?;
    socket.set_nonblocking(true).map_err(|e| e.to_string())?;
    let tcp = TcpSocket::from_std_stream(socket.into())
        .connect(destination)
        .await
        .map_err(|e| e.to_string())?
        .into_std()
        .map_err(|e| e.to_string())?;
    tcp.set_nonblocking(false).map_err(|e| e.to_string())?;
    // Cancelling the async lookup also unblocks Schannel on its worker.
    let _close = CloseOnDrop(tcp.try_clone().map_err(|e| e.to_string())?);
    tokio::task::spawn_blocking(move || query_tls(dir, tcp))
        .await
        .map_err(|e| e.to_string())?
}

fn query_tls(dir: Directory, tcp: TcpStream) -> Result<SocketAddr, String> {
    let tls = native_tls::TlsConnector::builder()
        .min_protocol_version(Some(native_tls::Protocol::Tlsv12))
        .danger_accept_invalid_certs(true)
        .danger_accept_invalid_hostnames(true)
        .build()
        .map_err(|e| e.to_string())?;
    let mut stream = tls.connect(&dir.host, tcp).map_err(|e| e.to_string())?;
    let certificate = stream
        .peer_certificate()
        .map_err(|e| e.to_string())?
        .ok_or("missing directory certificate")?
        .to_der()
        .map_err(|e| e.to_string())?;
    let expected = hex::decode(&dir.pin).map_err(|_| "invalid directory pin")?;
    let actual = Sha256::digest(certificate);
    if expected.len() != actual.len()
        || actual
            .iter()
            .zip(expected.iter())
            .fold(0u8, |diff, (a, b)| diff | (a ^ b))
            != 0
    {
        return Err("directory certificate mismatch".into());
    }
    write!(stream, "GET /v1/endpoint HTTP/1.0\r\nHost: {}:{}\r\nAuthorization: Bearer {}\r\nConnection: close\r\n\r\n", dir.host, dir.port, dir.token)
        .map_err(|e| e.to_string())?;
    read_response(stream)
}

fn read_response(stream: impl Read) -> Result<SocketAddr, String> {
    let mut reader = BufReader::new(stream.take(8192 + 4096 * 6 + 64));
    let mut head = String::new();
    let mut line = String::new();
    loop {
        line.clear();
        reader.read_line(&mut line).map_err(|e| e.to_string())?;
        if line.is_empty() {
            return Err("invalid directory response".into());
        }
        head.push_str(&line);
        if head.len() > 8192 {
            return Err("invalid directory response size".into());
        }
        if line == "\r\n" {
            break;
        }
    }
    let mut status = head
        .split("\r\n")
        .next()
        .unwrap_or_default()
        .split_whitespace();
    if !matches!(status.next(), Some("HTTP/1.0" | "HTTP/1.1")) {
        return Err("invalid directory response".into());
    }
    let code = status
        .next()
        .and_then(|v| v.parse::<u16>().ok())
        .ok_or("invalid directory response")?;
    if code != 200 {
        return Err(format!("directory HTTP {code}"));
    }
    let mut body = Vec::new();
    if head.lines().any(|line| {
        line.to_ascii_lowercase().starts_with("transfer-encoding:")
            && line.to_ascii_lowercase().contains("chunked")
    }) {
        loop {
            line.clear();
            reader.read_line(&mut line).map_err(|e| e.to_string())?;
            let count =
                usize::from_str_radix(line.trim().split(';').next().unwrap_or_default(), 16)
                    .map_err(|_| "invalid chunk size")?;
            if count == 0 {
                break;
            }
            if count > 4096 - body.len() {
                return Err("invalid directory response size".into());
            }
            let start = body.len();
            body.resize(start + count, 0);
            reader
                .read_exact(&mut body[start..])
                .map_err(|e| e.to_string())?;
            let mut newline = [0; 2];
            reader.read_exact(&mut newline).map_err(|e| e.to_string())?;
            if newline != *b"\r\n" {
                return Err("invalid chunk ending".into());
            }
        }
    } else if let Some(value) = head
        .lines()
        .filter_map(|line| line.split_once(':'))
        .find_map(|(key, value)| {
            key.eq_ignore_ascii_case("content-length")
                .then_some(value.trim())
        })
    {
        let length = value
            .parse::<usize>()
            .map_err(|_| "invalid directory response size")?;
        if length > 4096 {
            return Err("invalid directory response size".into());
        }
        body.resize(length, 0);
        reader.read_exact(&mut body).map_err(|e| e.to_string())?;
    } else {
        reader
            .take(4097)
            .read_to_end(&mut body)
            .map_err(|e| e.to_string())?;
    }
    if body.len() > 4096 {
        return Err("invalid directory response size".into());
    }
    let endpoint: Endpoint =
        serde_json::from_slice(&body).map_err(|_| "invalid directory response")?;
    let age = (now() as i64).abs_diff(endpoint.server_time);
    if !matches!(endpoint.handshake_age, Some(0..=200)) || age > 900 {
        return Err("directory result is stale; check system clock".into());
    }
    if !public_ip(endpoint.ip) || endpoint.port == 0 {
        return Err("invalid home endpoint".into());
    }
    Ok(SocketAddr::new(endpoint.ip.into(), endpoint.port))
}

async fn discover<F, Fut>(config: &Config, mut fetch: F) -> Result<(SocketAddr, usize), String>
where
    F: FnMut(Directory) -> Fut,
    Fut: std::future::Future<Output = Result<SocketAddr, String>>,
{
    let directories = std::iter::once(primary(config)).chain(config.fallbacks.iter().cloned());
    let mut errors = Vec::new();
    for (index, mut directory) in directories.enumerate() {
        if directory.token.is_empty() {
            directory.token = config.token.clone();
        }
        let result = timeout(DIRECTORY_TIMEOUT, fetch(directory))
            .await
            .unwrap_or_else(|_| Err("directory request timed out".into()));
        match result {
            Ok(endpoint) => return Ok((endpoint, index)),
            Err(error) => errors.push(format!("directory {}: {error}", index + 1)),
        }
    }
    Err(errors.join("; "))
}

struct Binding {
    generation: u64,
    ip: Ipv4Addr,
    index: u32,
    socket: UdpSocket,
}

fn bind_outer(ip: Ipv4Addr, index: u32) -> Result<UdpSocket, String> {
    let socket =
        Socket::new(Domain::IPV4, Type::DGRAM, Some(Protocol::UDP)).map_err(|e| e.to_string())?;
    bind_interface(&socket, index)?;
    socket
        .bind(&SocketAddr::new(ip.into(), 0).into())
        .map_err(|e| e.to_string())?;
    let _ = socket.set_recv_buffer_size(4 << 20);
    let _ = socket.set_send_buffer_size(1 << 20);
    socket.set_nonblocking(true).map_err(|e| e.to_string())?;
    UdpSocket::from_std(socket.into()).map_err(|e| e.to_string())
}

fn rebind(
    interface: Result<(String, Ipv4Addr, u32), String>,
    state: &Mutex<State>,
    current: &mut Option<Binding>,
    generation: u64,
) -> Result<(), String> {
    let (name, ip, index) = interface?;
    if current
        .as_ref()
        .is_some_and(|v| v.generation == generation && v.ip == ip && v.index == index)
    {
        return Ok(());
    }
    let socket = bind_outer(ip, index)?;
    let mut state = state.lock().unwrap();
    if state.generation != generation {
        return Ok(());
    }
    *current = Some(Binding {
        generation,
        ip,
        index,
        socket,
    });
    state.physical = ip.to_string();
    state.interface = name;
    state.last_reply = None;
    state.directory_index = None;
    if state.error_code == "interfaceBindFailed" {
        state.error.clear();
        state.error_code.clear();
    }
    Ok(())
}

async fn relay(local: &UdpSocket, binding: &Binding, state: &Mutex<State>) -> std::io::Result<()> {
    let mut outgoing = vec![0; 65536];
    let mut incoming = vec![0; 65536];
    loop {
        tokio::select! {
            packet = local.recv_from(&mut outgoing) => {
                let (size, source) = match packet {
                    Err(e) if e.kind() == std::io::ErrorKind::ConnectionReset => continue,
                    packet => packet?,
                };
                if !source.ip().is_loopback() || size < 16 || !(1..=4).contains(&outgoing[0])
                    || outgoing[1..4] != [0, 0, 0] {
                    continue;
                }
                loop {
                    binding.socket.writable().await?;
                    let mut state = state.lock().unwrap();
                    if state.generation != binding.generation { return Ok(()) }
                    state.client = Some(source);
                    let Some(home) = state.home else { break };
                    match binding.socket.try_send_to(&outgoing[..size], home) {
                        Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => continue,
                        Err(e) => return Err(e),
                        Ok(n) => state.sent += n as u64,
                    }
                    break;
                }
            }
            packet = binding.socket.recv_from(&mut incoming) => {
                let (size, source) = packet?;
                loop {
                    local.writable().await?;
                    let mut state = state.lock().unwrap();
                    if state.generation != binding.generation { return Ok(()) }
                    if state.home != Some(source) { break }
                    let Some(client) = state.client else { break };
                    match local.try_send_to(&incoming[..size], client) {
                        Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => continue,
                        Err(e) if e.kind() == std::io::ErrorKind::ConnectionReset => state.client = None,
                        Err(e) => return Err(e),
                        Ok(n) => {
                            state.received += n as u64;
                            state.last_reply = Some(now());
                        }
                    }
                    break;
                }
            }
        }
    }
}

fn delay(failures: u32) -> Duration {
    if failures == 0 {
        return Duration::from_secs(10);
    }
    let jitter = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .subsec_nanos()
        % 500;
    Duration::from_secs(1u64 << failures.min(5)) + Duration::from_millis(jitter.into())
}

async fn run(
    local: UdpSocket,
    state: Arc<Mutex<State>>,
    mut wake: watch::Receiver<Update>,
    resolve: InterfaceResolver,
) {
    let mut changed = wake.clone();
    let mut binding = None;
    let mut failures = 0;
    while wake.has_changed().is_ok() {
        let Update { generation, config } = wake.borrow_and_update().clone();
        let interface = resolve(&config.interface, &config.host);
        if let Err(error) = rebind(interface, &state, &mut binding, generation) {
            binding = None;
            {
                let mut state = state.lock().unwrap();
                if state.generation != generation {
                    continue;
                }
                state.bind_failed(error);
            }
            failures += 1;
            tokio::select! {
                _ = wake.changed() => (),
                _ = sleep(delay(failures)) => (),
            }
            continue;
        }
        let Some(bound) = &binding else { continue };
        if bound.generation != generation || state.lock().unwrap().generation != generation {
            continue;
        }
        let lookup = async {
            let result = discover(&config, |dir| async move {
                let destination = format!("{}:{}", dir.host, dir.port)
                    .parse()
                    .map_err(|_| "invalid directory address")?;
                query_to(dir, bound.ip, bound.index, destination).await
            })
            .await;
            {
                let mut state = state.lock().unwrap();
                if state.generation != generation {
                    return;
                }
                match result {
                    Ok((home, index)) => {
                        if state.home != Some(home) {
                            state.last_reply = None;
                            state.cache_error = save_endpoint(&config, home).is_err();
                        }
                        state.home = Some(home);
                        state.last_query = Some(now());
                        state.directory_index = Some(index);
                        state.error.clear();
                        state.error_code.clear();
                        failures = 0;
                    }
                    Err(error) => {
                        state.directory_index = None;
                        state.error_code = "directoryLookupFailed".into();
                        state.error = error;
                        failures += 1;
                    }
                }
            }
            tokio::select! {
                _ = wake.changed() => (),
                _ = sleep(delay(failures)) => (),
            }
        };
        tokio::select! {
            biased;
            _ = changed.wait_for(|value| value.generation != generation) => (),
            _ = lookup => (),
            result = relay(&local, bound, &state) => {
                binding = None;
                if let Err(error) = result {
                    let mut state = state.lock().unwrap();
                    if state.generation == generation { state.bind_failed(format!("network tunnel UDP: {error}")); }
                }
            }
        }
    }
}

impl Session {
    fn start(config: Config, port: u16, resolve: InterfaceResolver) -> Result<Self, String> {
        let socket = Socket::new(Domain::IPV4, Type::DGRAM, Some(Protocol::UDP))
            .map_err(|e| e.to_string())?;
        let _ = socket.set_recv_buffer_size(4 << 20);
        socket
            .bind(&SocketAddr::new(Ipv4Addr::LOCALHOST.into(), port).into())
            .map_err(|e| e.to_string())?;
        socket.set_nonblocking(true).map_err(|e| e.to_string())?;
        let runtime = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .map_err(|e| e.to_string())?;
        let local = {
            let _scope = runtime.enter();
            UdpSocket::from_std(socket.into()).map_err(|e| e.to_string())?
        };
        let state = Arc::new(Mutex::new(State {
            home: cached_endpoint(&config),
            ..State::default()
        }));
        let (wake, receiver) = watch::channel(Update {
            generation: 0,
            config: Arc::new(config.clone()),
        });
        let worker = {
            let state = state.clone();
            thread::Builder::new()
                .spawn(move || {
                    runtime.block_on(run(local, state, receiver, resolve));
                    runtime.shutdown_background();
                })
                .map_err(|e| e.to_string())?
        };
        Ok(Session {
            config,
            state,
            wake,
            worker,
        })
    }

    fn stop(self) {
        drop(self.wake);
        self.worker.join().expect("network tunnel worker");
    }

    fn reconfigure(&mut self, config: Config) -> Result<(), String> {
        let mut previous = self.config.clone();
        previous.extension = config.extension;
        if previous != config {
            let home = cached_endpoint(&config);
            let mut state = self.state.lock().unwrap();
            let generation = state.generation + 1;
            self.wake
                .send(Update {
                    generation,
                    config: Arc::new(config.clone()),
                })
                .map_err(|_| "network tunnel worker stopped")?;
            *state = State {
                generation,
                home,
                ..State::default()
            };
        }
        self.config = config;
        Ok(())
    }

    fn network_changed(&self) -> bool {
        let generation = {
            let mut state = self.state.lock().unwrap();
            state.reset_interface();
            state.generation
        };
        self.wake
            .send_modify(|update| update.generation = generation);
        !self.wake.is_closed()
    }
}

pub fn configure(config_json: &str) -> Result<(), String> {
    let config: Config = serde_json::from_str(config_json).map_err(|e| e.to_string())?;
    if !config.enabled {
        stop();
        return Ok(());
    }
    validate_directory(&primary(&config), config.token.len())?;
    if config.fallbacks.len() > 4 {
        return Err("at most 4 fallback directories are allowed".into());
    }
    for directory in &config.fallbacks {
        let token_length = if directory.token.is_empty() {
            config.token.len()
        } else {
            directory.token.chars().count()
        };
        validate_directory(directory, token_length)?;
    }
    let mut current = SESSION.lock().unwrap();
    if let Some(active) = current
        .as_mut()
        .filter(|session| !session.worker.is_finished())
    {
        return active.reconfigure(config);
    }
    if let Some(previous) = current.take() {
        previous.stop();
    }
    *current = Some(Session::start(config, LOCAL_PORT, physical_interface)?);
    Ok(())
}

pub fn status() -> String {
    let current = SESSION.lock().unwrap();
    let Some(session) = current.as_ref() else {
        return json!({"running": false}).to_string();
    };
    let state = session.state.lock().unwrap();
    let mut result = json!({"running": true, "enabled": session.config.enabled,
        "extension": session.config.extension, "physical": state.physical,
        "sent": state.sent, "received": state.received, "error": state.error});
    if state.cache_error {
        result["cacheError"] = json!(true);
    }
    if let Some(home) = state.home {
        result["home"] = json!(home.to_string());
    }
    if let Some(value) = state.last_query {
        result["lastQuery"] = json!(value);
    }
    if let Some(value) = state.last_reply {
        result["lastReply"] = json!(value);
    }
    if let Some(value) = state.directory_index {
        result["directoryIndex"] = json!(value);
    }
    if !state.error_code.is_empty() {
        result["errorCode"] = json!(state.error_code);
    }
    result.to_string()
}

pub fn refresh() -> bool {
    let current = SESSION.lock().unwrap();
    let Some(session) = current.as_ref() else {
        return false;
    };
    session.wake.send_modify(|_| ());
    !session.wake.is_closed()
}

pub fn network_changed() -> bool {
    SESSION
        .lock()
        .unwrap()
        .as_ref()
        .is_some_and(Session::network_changed)
}

pub fn stop() {
    let mut current = SESSION.lock().unwrap();
    if let Some(session) = current.take() {
        session.stop();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::{TcpListener, UdpSocket as TestSocket};
    use std::os::windows::process::CommandExt;
    use std::process::{Child, Command, Stdio};

    struct TestChild(Child);

    impl Drop for TestChild {
        fn drop(&mut self) {
            let _ = self.0.kill();
            let _ = self.0.wait();
        }
    }

    fn config() -> Config {
        serde_json::from_value(json!({
            "enabled": true, "extension": true, "host": "192.0.2.10", "port": 27034,
            "pin": "00".repeat(32), "token": "x".repeat(40), "publicKey": "test",
            "fallbacks": [{"host": "198.51.100.20", "pin": "11".repeat(32)}]
        }))
        .unwrap()
    }

    #[tokio::test]
    async fn directories_are_tried_in_order_with_their_own_credentials() {
        let mut config = config();
        let home = "203.0.113.30:15140".parse().unwrap();
        let mut attempts = 0;
        let result = discover(&config, |directory| {
            attempts += 1;
            assert_eq!(directory.token, config.token);
            assert_eq!(directory.port, 27034);
            std::future::ready(if directory.host == config.host {
                Err("directory HTTP 503".into())
            } else {
                Ok(home)
            })
        })
        .await
        .unwrap();
        assert_eq!((result, attempts), ((home, 1), 2));
        let primary = discover(&config, |directory| {
            assert_eq!(directory.host, config.host);
            std::future::ready(Ok(home))
        })
        .await
        .unwrap();
        assert_eq!(primary, (home, 0));
        config.fallbacks[0].token = "f".repeat(40);
        let errors = discover(&config, |directory| {
            if directory.host != config.host {
                assert_eq!(directory.token, config.fallbacks[0].token);
            }
            std::future::ready(Err("unavailable".into()))
        })
        .await
        .unwrap_err();
        assert_eq!(errors, "directory 1: unavailable; directory 2: unavailable");
    }

    #[test]
    fn rejects_invalid_fallbacks_before_starting_the_worker() {
        let mut data = json!({
            "enabled": true, "extension": true, "host": "192.0.2.10", "port": 27034,
            "pin": "00".repeat(32), "token": "x".repeat(40)
        });
        let mut fallback = json!({"host": "198.51.100.20", "pin": "11".repeat(32)});
        data["fallbacks"] = json!(vec![fallback.clone(); 5]);
        assert!(configure(&data.to_string()).is_err());
        for bad_token in [
            "é".repeat(39),
            "x".repeat(513),
            format!("{}\r", "x".repeat(40)),
        ] {
            fallback["token"] = json!(bad_token);
            data["fallbacks"] = json!([fallback]);
            assert!(configure(&data.to_string()).is_err());
        }
    }

    #[test]
    fn directory_rejects_stale_private_and_oversized_responses() {
        fn response(data: &serde_json::Value) -> Result<SocketAddr, String> {
            let body = data.to_string();
            let message = format!(
                "HTTP/1.1 200 OK\r\nContent-Length: {}\r\n\r\n{body}",
                body.len()
            );
            read_response(message.as_bytes())
        }
        let mut data = json!({"ip":"203.0.113.30", "port":15140, "server_time": now()});
        assert!(response(&data).is_err());
        for age in [json!(null), json!(-1), json!(201)] {
            data["handshake_age"] = age;
            assert!(response(&data).is_err());
        }
        data["handshake_age"] = json!(0);
        assert_eq!(
            response(&data).unwrap(),
            "203.0.113.30:15140".parse().unwrap()
        );
        data["server_time"] = json!(i64::MIN);
        assert!(response(&data).is_err());
        data["server_time"] = json!(now());
        for ip in [
            "0.0.0.1",
            "10.0.0.1",
            "127.0.0.1",
            "100.64.0.1",
            "198.18.0.1",
            "192.168.0.1",
        ] {
            data["ip"] = json!(ip);
            assert!(response(&data).is_err());
        }
        for message in [
            "HTTP/1.1 503 Bad Gateway\r\n\r\n",
            "HTTP/1.1 200 OK\r\nContent-Length: 4097\r\n\r\n",
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n1\r\na\r\nffffffffffffffff\r\n",
        ] {
            assert!(read_response(message.as_bytes()).is_err());
        }
    }

    #[test]
    fn cache_is_bound_to_the_peer_and_only_retains_valid_addresses() {
        let mut config = config();
        let root = std::env::temp_dir().join(format!(
            "flclash-tunnel-cache-{}-{}",
            std::process::id(),
            now()
        ));
        fs::create_dir(&root).unwrap();
        config.cache_directory = root.to_string_lossy().into_owned();
        let path = cache_path(&config).unwrap();
        for port in [15140, 51820] {
            let home = SocketAddr::from(([203, 0, 113, 30], port));
            save_endpoint(&config, home).unwrap();
            assert_eq!(cached_endpoint(&config), Some(home));
        }
        let data = fs::read_to_string(&path).unwrap();
        assert!(!data.contains(&config.token));
        let mut other = config.clone();
        other.public_key = "other".into();
        assert!(cached_endpoint(&other).is_none());
        for value in [
            r#"{"ip":"10.0.0.1","port":123}"#,
            r#"{"ip":"203.0.113.3","port":0}"#,
        ] {
            fs::write(&path, value).unwrap();
            assert!(cached_endpoint(&config).is_none());
        }
        fs::write(&path, format!("{data}{}", " ".repeat(4097))).unwrap();
        assert!(cached_endpoint(&config).is_none());
        fs::remove_file(&path).unwrap();
        fs::remove_dir(root).unwrap();
    }

    #[tokio::test]
    async fn switch_and_stop_cancel_a_pending_lookup_and_release_the_listener() {
        fn loopback(_: &str, _: &str) -> Result<(String, Ipv4Addr, u32), String> {
            let address = socket2::SockAddr::from(SocketAddr::from(([127, 0, 0, 1], 0)));
            let mut index = 0;
            assert_eq!(
                unsafe { GetBestInterfaceEx(address.as_ptr().cast(), &mut index) },
                0
            );
            Ok(("loopback".into(), Ipv4Addr::LOCALHOST, index))
        }
        let directory = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let mut config = config();
        config.host = "127.0.0.1".into();
        config.port = directory.local_addr().unwrap().port();
        config.fallbacks.clear();
        let local = TestSocket::bind("127.0.0.1:0")
            .unwrap()
            .local_addr()
            .unwrap();
        let mut session = Session::start(config.clone(), local.port(), loopback).unwrap();
        let (first, _) = timeout(Duration::from_secs(2), directory.accept())
            .await
            .unwrap()
            .unwrap();
        let peer = UdpSocket::bind("127.0.0.1:0").await.unwrap();
        let home = peer.local_addr().unwrap();
        {
            let mut state = session.state.lock().unwrap();
            state.last_reply = Some(now());
            state.directory_index = Some(1);
            state.home = Some(home);
        }
        assert!(session.network_changed());
        let (second, _) = timeout(Duration::from_secs(2), directory.accept())
            .await
            .unwrap()
            .unwrap();
        {
            let state = session.state.lock().unwrap();
            assert_eq!(state.home, Some(home));
            assert!(state.last_reply.is_none());
            assert!(state.directory_index.is_none());
            assert!(state.error_code.is_empty());
        }
        let client = UdpSocket::bind("127.0.0.1:0").await.unwrap();
        let mut packet = [0; 16];
        packet[0] = 4;
        client.send_to(&packet, local).await.unwrap();
        let mut buffer = [0; 32];
        timeout(Duration::from_secs(2), peer.recv_from(&mut buffer))
            .await
            .unwrap()
            .unwrap();
        config.extension = false;
        session.reconfigure(config.clone()).unwrap();
        assert_eq!(session.state.lock().unwrap().home, Some(home));
        let next = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        config.port = next.local_addr().unwrap().port();
        config.public_key = "another".into();
        session.reconfigure(config.clone()).unwrap();
        let (third, _) = timeout(Duration::from_secs(2), next.accept())
            .await
            .unwrap()
            .unwrap();
        {
            let state = session.state.lock().unwrap();
            assert!(state.home.is_none());
            assert!(state.client.is_none());
            assert_eq!(state.sent, 0);
            assert_eq!(state.generation, 2);
        }
        assert!(TestSocket::bind(local).is_err());
        session.stop();
        let replacement = Session::start(config, local.port(), loopback).unwrap();
        replacement.stop();
        TestSocket::bind(local).unwrap();
        drop((first, second, third));
    }

    fn test_relay(home: SocketAddr) -> (SocketAddr, Arc<Mutex<State>>, impl FnOnce()) {
        let runtime = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();
        let (local, outer) = runtime.block_on(async {
            (
                UdpSocket::bind("127.0.0.1:0").await.unwrap(),
                UdpSocket::bind("127.0.0.1:0").await.unwrap(),
            )
        });
        let address = local.local_addr().unwrap();
        let state = Arc::new(Mutex::new(State {
            home: Some(home),
            ..State::default()
        }));
        let shared = state.clone();
        let (stop, done) = tokio::sync::oneshot::channel();
        let worker = thread::spawn(move || {
            runtime.block_on(async {
                let binding = Binding {
                    socket: outer,
                    ip: Ipv4Addr::LOCALHOST,
                    index: 0,
                    generation: 0,
                };
                tokio::select! {
                    _ = done => (),
                    result = relay(&local, &binding, &shared) => result.unwrap(),
                }
            });
        });
        (address, state, move || {
            stop.send(()).unwrap();
            worker.join().unwrap();
        })
    }

    #[test]
    fn forwards_datagrams_between_local_client_and_peer() {
        let client = TestSocket::bind("127.0.0.1:0").unwrap();
        let peer = TestSocket::bind("127.0.0.1:0").unwrap();
        let other = TestSocket::bind("127.0.0.1:0").unwrap();
        client
            .set_read_timeout(Some(Duration::from_secs(2)))
            .unwrap();
        peer.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
        let (local, state, stop) = test_relay(peer.local_addr().unwrap());
        let packet = [1, 0, 0, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12];
        client.send_to(&packet, local).unwrap();
        let mut buf = [0; 128];
        let (size, from) = peer.recv_from(&mut buf).unwrap();
        assert_eq!(&buf[..size], &packet);
        other.send_to(&[9; 16], from).unwrap();
        peer.send_to(&packet, from).unwrap();
        let (size, _) = client.recv_from(&mut buf).unwrap();
        assert_eq!(&buf[..size], &packet);
        stop();
        let status = state.lock().unwrap();
        assert_eq!((status.sent, status.received), (16, 16));
        assert!(status.last_reply.is_some());
        TestSocket::bind(local).unwrap();
    }

    #[test]
    #[ignore = "requires temporary WG_E2E_PEER and WG_E2E_CORE executables"]
    fn concord_wireguard_through_directory_relay() {
        const CREATE_NO_WINDOW: u32 = 0x08000000;
        let mut peer = TestChild(
            Command::new(std::env::var("WG_E2E_PEER").unwrap())
                .creation_flags(CREATE_NO_WINDOW)
                .stdout(Stdio::null())
                .stderr(Stdio::piped())
                .spawn()
                .unwrap(),
        );
        let mut readiness = String::new();
        BufReader::new(peer.0.stderr.take().unwrap())
            .read_line(&mut readiness)
            .unwrap();
        let keys: serde_json::Value = serde_json::from_str(&readiness).unwrap();
        let peer_port = keys["port"].as_u64().unwrap() as u16;
        let (local, state, stop) =
            test_relay(SocketAddr::new(Ipv4Addr::LOCALHOST.into(), peer_port));
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let mixed_port = listener.local_addr().unwrap().port();
        drop(listener);
        let dir = std::env::temp_dir().join(format!("flclash-wg-{}-{}", std::process::id(), now()));
        std::fs::create_dir_all(&dir).unwrap();
        let input = dir.join("input.json");
        let config = json!({
            "mixed-port": mixed_port, "bind-address": "127.0.0.1", "allow-lan": false,
            "ipv6": false, "geo-auto-update": false, "log-level": "warning", "mode": "rule",
            "tun": {"enable": false}, "dns": {"enable": false},
            "proxies": [{"name": "WG-E2E", "type": "wireguard", "ip": "10.254.231.2",
                "mtu": 1280, "udp": true, "private-key": keys["clientPrivate"],
                "peers": [{"server": "127.0.0.1", "port": local.port(),
                    "public-key": keys["serverPublic"], "allowed-ips": ["0.0.0.0/0"]}]}],
            "rules": ["MATCH,WG-E2E"]
        });
        std::fs::write(&input, config.to_string()).unwrap();
        let core = TestChild(
            Command::new(std::env::var("WG_E2E_CORE").unwrap())
                .creation_flags(CREATE_NO_WINDOW)
                .args(["run", "-c"])
                .arg(&input)
                .arg("-d")
                .arg(&dir)
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .spawn()
                .unwrap(),
        );
        let nonce = format!("{}-{}", std::process::id(), now());
        let proxy = format!("socks5h://127.0.0.1:{mixed_port}");
        let url = format!("http://10.254.231.1:8080/?nonce={nonce}");
        let start = std::time::Instant::now();
        let output = loop {
            let result = Command::new("curl.exe")
                .creation_flags(CREATE_NO_WINDOW)
                .args([
                    "-s",
                    "--max-time",
                    "4",
                    "--noproxy",
                    "unused.test",
                    "--proxy",
                    &proxy,
                    &url,
                ])
                .output()
                .unwrap();
            if result.status.success() {
                break result;
            }
            assert!(
                start.elapsed() < Duration::from_secs(20),
                "Concord test did not connect"
            );
            thread::sleep(Duration::from_millis(100));
        };
        assert_eq!(
            String::from_utf8(output.stdout).unwrap(),
            format!("wireguard-e2e:{nonce}")
        );
        let stats = state.lock().unwrap();
        assert!(stats.sent > 0 && stats.received > 0 && stats.last_reply.is_some());
        drop(stats);
        drop(core);
        drop(peer);
        stop();
        let _ = std::fs::remove_dir_all(dir);
    }

    #[tokio::test]
    #[ignore = "requires temporary WG_TEST_P12 and WG_TEST_CERT files"]
    async fn directory_pin_is_checked_before_authorization_and_chunked_response_is_decoded() {
        let identity = std::fs::read(std::env::var("WG_TEST_P12").unwrap()).unwrap();
        let cert = std::fs::read(std::env::var("WG_TEST_CERT").unwrap()).unwrap();
        let der = native_tls::Certificate::from_pem(&cert)
            .unwrap()
            .to_der()
            .unwrap();
        let pin = hex::encode(Sha256::digest(der));
        let acceptor = native_tls::TlsAcceptor::builder(
            native_tls::Identity::from_pkcs12(&identity, "test").unwrap(),
        )
        .build()
        .unwrap();
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let destination = listener.local_addr().unwrap();
        let address = socket2::SockAddr::from(destination);
        let mut index = 0;
        assert_eq!(
            unsafe { GetBestInterfaceEx(address.as_ptr().cast(), &mut index) },
            0
        );
        let server = thread::spawn(move || {
            for valid in [false, true] {
                let (tcp, _) = listener.accept().unwrap();
                let mut stream = acceptor.accept(tcp).unwrap();
                let mut received = [0; 1024];
                let n = stream.read(&mut received).unwrap_or(0);
                if !valid {
                    assert_eq!(n, 0, "token sent before pin validation");
                    continue;
                }
                let mut request = received[..n].to_vec();
                while !request.ends_with(b"\r\n\r\n") {
                    let n = stream.read(&mut received).unwrap();
                    assert_ne!(n, 0);
                    request.extend_from_slice(&received[..n]);
                }
                assert!(String::from_utf8_lossy(&request).contains("Authorization: Bearer "));
                let body = format!(
                    "{{\"ip\":\"8.8.8.8\",\"port\":51820,\"handshake_age\":0,\"server_time\":{}}}",
                    now()
                );
                write!(
                    stream,
                    "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n{:x}\r\n{}\r\n0\r\n\r\n",
                    body.len(),
                    body
                )
                .unwrap();
            }
        });
        let config = Config {
            enabled: true,
            extension: true,
            host: "127.0.0.1".into(),
            port: destination.port(),
            pin: "00".repeat(32),
            token: "x".repeat(40),
            public_key: String::new(),
            cache_directory: String::new(),
            interface: String::new(),
            fallbacks: vec![Directory {
                host: "127.0.0.1".into(),
                port: destination.port(),
                pin,
                token: String::new(),
            }],
        };
        let result = discover(&config, |directory| {
            query_to(directory, Ipv4Addr::LOCALHOST, index, destination)
        })
        .await
        .unwrap();
        assert_eq!(result, ("8.8.8.8:51820".parse().unwrap(), 1));
        server.join().unwrap();
    }
}
