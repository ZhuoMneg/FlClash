use crate::service::owner::{owner_sid_arguments, service_command, ServiceCommand};
use crate::service::peer::{process_sid, serve_until};

use anyhow::{bail, Context, Result};
use once_cell::sync::OnceCell;
use std::ffi::{c_void, OsStr, OsString};
use std::fs::{self, File, Metadata, OpenOptions};
use std::io::{self, Seek};
use std::os::windows::{
    ffi::OsStrExt,
    fs::{MetadataExt, OpenOptionsExt},
    io::AsRawHandle,
};
use std::path::{Component, Path, PathBuf, Prefix};
use std::ptr::{null, null_mut};
use std::thread::sleep;
use std::time::{Duration, Instant};

use tokio::runtime::Runtime;
use tokio::sync::watch;
use windows_sys::Win32::Foundation::{CloseHandle, LocalFree, ERROR_SUCCESS};
use windows_sys::Win32::Security::Authorization::{
    ConvertSidToStringSidW, GetNamedSecurityInfoW, SE_FILE_OBJECT,
};
use windows_sys::Win32::Security::{
    AclSizeInformation, GetAce, GetAclInformation, ACCESS_ALLOWED_ACE, ACE_HEADER,
    ACL_SIZE_INFORMATION, DACL_SECURITY_INFORMATION, INHERIT_ONLY_ACE, OWNER_SECURITY_INFORMATION,
};
use windows_sys::Win32::Storage::FileSystem::{
    DELETE, FILE_APPEND_DATA, FILE_ATTRIBUTE_REPARSE_POINT, FILE_DELETE_CHILD,
    FILE_FLAG_OPEN_REPARSE_POINT, FILE_SHARE_READ, FILE_WRITE_DATA, WRITE_DAC, WRITE_OWNER,
};
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::System::Memory::{
    CreateFileMappingW, MapViewOfFile, UnmapViewOfFile, FILE_MAP_READ, PAGE_READONLY,
};
use windows_sys::Win32::System::Registry::{
    RegGetValueW, HKEY_LOCAL_MACHINE, RRF_RT_REG_SZ, RRF_SUBKEY_WOW6464KEY,
};

use windows_service::{
    define_windows_service,
    service::{
        Service, ServiceAccess, ServiceAction, ServiceActionType, ServiceControl,
        ServiceControlAccept, ServiceErrorControl, ServiceExitCode, ServiceFailureActions,
        ServiceFailureResetPeriod, ServiceInfo, ServiceStartType, ServiceState, ServiceStatus,
        ServiceType,
    },
    service_control_handler::{self, ServiceControlHandlerResult},
    service_dispatcher,
    service_manager::{ServiceManager, ServiceManagerAccess},
};

const SERVICE_NAME: &str = "FlClashHelperService";
const HELPER_EXE: &str = "FlClashHelperService.exe";
const CORE_EXE: &str = env!("CORE_NAME");
const MANAGED_DIRECTORY: &str = "FlClashHelper";
const MODIFY_FILE: u32 = DELETE | WRITE_DAC | WRITE_OWNER | FILE_WRITE_DATA | FILE_APPEND_DATA;
const MODIFY_DIRECTORY: u32 = MODIFY_FILE | FILE_DELETE_CHILD;
const SERVICE_TYPE: ServiceType = ServiceType::OWN_PROCESS;
const SERVICE_OPERATION_TIMEOUT: Duration = Duration::from_secs(10);
const SERVICE_POLL_INTERVAL: Duration = Duration::from_millis(100);
const SERVICE_RESTART_DELAY: Duration = Duration::from_secs(5);
const SERVICE_FAILURE_RESET_PERIOD: Duration = Duration::from_secs(24 * 60 * 60);

const ERROR_SERVICE_ALREADY_RUNNING: i32 = 1056;
const ERROR_SERVICE_DOES_NOT_EXIST: i32 = 1060;
const ERROR_SERVICE_CANNOT_ACCEPT_CTRL: i32 = 1061;
const ERROR_SERVICE_NOT_ACTIVE: i32 = 1062;
const ERROR_SERVICE_MARKED_FOR_DELETE: i32 = 1072;

static OWNER_SID: OnceCell<String> = OnceCell::new();

pub fn main() -> Result<()> {
    match service_command(std::env::args_os().skip(1))? {
        ServiceCommand::Run { owner_sid } => start_service(owner_sid).map_err(Into::into),
        ServiceCommand::Install { owner_pid } => install_service(owner_pid),
        ServiceCommand::Uninstall => uninstall_service(),
    }
}

fn start_service(owner_sid: String) -> windows_service::Result<()> {
    let _ = OWNER_SID.set(owner_sid);
    service_dispatcher::start(SERVICE_NAME, ffi_service_main)
}

define_windows_service!(ffi_service_main, service_main);

fn service_main(_arguments: Vec<OsString>) {
    let _ = run_windows_service();
}

fn run_windows_service() -> Result<()> {
    let owner_sid = OWNER_SID
        .get()
        .cloned()
        .context("the helper service has no owner")?;
    let (shutdown_tx, mut shutdown_rx) = watch::channel(false);
    let status_handle = service_control_handler::register(
        SERVICE_NAME,
        move |event| -> ServiceControlHandlerResult {
            match event {
                ServiceControl::Interrogate => ServiceControlHandlerResult::NoError,
                ServiceControl::Stop => {
                    let _ = shutdown_tx.send(true);
                    ServiceControlHandlerResult::NoError
                }
                _ => ServiceControlHandlerResult::NotImplemented,
            }
        },
    )
    .context("register helper service control handler")?;

    status_handle
        .set_service_status(service_status(
            ServiceState::StartPending,
            ServiceControlAccept::empty(),
            1,
            SERVICE_OPERATION_TIMEOUT,
            0,
        ))
        .context("report helper service startup")?;

    let runtime = match Runtime::new() {
        Ok(runtime) => runtime,
        Err(error) => {
            let _ = status_handle.set_service_status(service_status(
                ServiceState::Stopped,
                ServiceControlAccept::empty(),
                0,
                Duration::default(),
                1,
            ));
            return Err(error).context("create helper runtime");
        }
    };

    let shutdown_status_handle = status_handle;
    let running_status_handle = status_handle;
    let service_result = runtime.block_on(serve_until(
        owner_sid,
        async move {
            if !*shutdown_rx.borrow() {
                let _ = shutdown_rx.changed().await;
            }
            let _ = shutdown_status_handle.set_service_status(service_status(
                ServiceState::StopPending,
                ServiceControlAccept::empty(),
                1,
                SERVICE_OPERATION_TIMEOUT,
                0,
            ));
        },
        move || {
            running_status_handle
                .set_service_status(service_status(
                    ServiceState::Running,
                    ServiceControlAccept::STOP,
                    0,
                    Duration::default(),
                    0,
                ))
                .context("report helper service running")
        },
    ));
    let exit_code = u32::from(service_result.is_err());
    let status_result = status_handle.set_service_status(service_status(
        ServiceState::Stopped,
        ServiceControlAccept::empty(),
        0,
        Duration::default(),
        exit_code,
    ));

    service_result.context("run helper service")?;
    status_result.context("report helper service stopped")?;
    Ok(())
}

fn install_service(owner_pid: u32) -> Result<()> {
    let executable_path = std::env::current_exe().context("resolve helper executable path")?;
    let install_in_place = ensure_safe_service_path(&executable_path).is_ok();
    let owner_sid = process_sid(owner_pid)
        .with_context(|| format!("read the account of process {owner_pid}"))?;
    let staged_install = if install_in_place {
        None
    } else {
        Some(StagedInstall::prepare(&executable_path)?)
    };
    let manager = ServiceManager::local_computer(
        None::<&str>,
        ServiceManagerAccess::CONNECT | ServiceManagerAccess::CREATE_SERVICE,
    )
    .context("open Windows service manager")?;
    remove_existing_service(&manager)?;
    let executable_path = match staged_install {
        Some(install) => install.publish()?,
        None => executable_path,
    };

    let service_info = ServiceInfo {
        name: OsString::from(SERVICE_NAME),
        display_name: OsString::from(SERVICE_NAME),
        service_type: SERVICE_TYPE,
        start_type: ServiceStartType::AutoStart,
        error_control: ServiceErrorControl::Normal,
        executable_path,
        launch_arguments: owner_sid_arguments(&owner_sid),
        dependencies: Vec::new(),
        account_name: None,
        account_password: None,
    };
    let service = manager
        .create_service(
            &service_info,
            ServiceAccess::QUERY_STATUS | ServiceAccess::START | ServiceAccess::CHANGE_CONFIG,
        )
        .context("create helper service")?;
    service
        .update_failure_actions(crash_recovery())
        .context("configure helper service recovery")?;
    if let Err(error) = service.start::<&OsStr>(&[]) {
        if !has_error_code(&error, ERROR_SERVICE_ALREADY_RUNNING) {
            return Err(error).context("start helper service");
        }
    }
    wait_for_running(&service)
}

fn managed_directory() -> Result<PathBuf> {
    let key = wide(OsStr::new(r"SOFTWARE\Microsoft\Windows\CurrentVersion"));
    let value = wide(OsStr::new("CommonFilesDir"));
    let mut buffer = vec![0u16; 32768];
    let mut bytes = (buffer.len() * size_of::<u16>()) as u32;
    let status = unsafe {
        RegGetValueW(
            HKEY_LOCAL_MACHINE,
            key.as_ptr(),
            value.as_ptr(),
            RRF_RT_REG_SZ | RRF_SUBKEY_WOW6464KEY,
            null_mut(),
            buffer.as_mut_ptr().cast(),
            &mut bytes,
        )
    };
    if status != ERROR_SUCCESS {
        return Err(io::Error::from_raw_os_error(status as i32))
            .context("read CommonFilesDir from HKLM");
    }
    let common_files = String::from_utf16(&buffer[..bytes as usize / size_of::<u16>()])
        .context("decode CommonFilesDir from HKLM")?;
    managed_path(Path::new(common_files.trim_end_matches('\0')))
}

fn managed_path(common_files: &Path) -> Result<PathBuf> {
    if !common_files.is_absolute()
        || !matches!(common_files.components().next(), Some(Component::Prefix(prefix))
            if matches!(prefix.kind(), Prefix::Disk(_) | Prefix::VerbatimDisk(_)))
        || common_files.parent().is_none()
        || common_files
            .components()
            .any(|part| matches!(part, Component::ParentDir))
    {
        bail!("CommonFilesDir must be an absolute local directory");
    }
    Ok(common_files.join(MANAGED_DIRECTORY))
}

fn wide(value: &OsStr) -> Vec<u16> {
    value.encode_wide().chain(Some(0)).collect()
}

struct StagedInstall {
    directory: PathBuf,
    helper: File,
    core: File,
}

impl StagedInstall {
    fn prepare(executable: &Path) -> Result<Self> {
        let source_directory = executable
            .parent()
            .context("helper executable has no parent")?;
        for directory in source_directory.ancestors() {
            reject_reparse_point(directory, &fs::symlink_metadata(directory)?)?;
        }
        let helper = open_staging_source(executable)?;
        ensure_running_image(&helper)?;
        let mut core = open_staging_source(&source_directory.join(CORE_EXE))?;
        verify_staging_core(&mut core, env!("CORE_SHA256"))?;
        let directory = managed_directory()?;
        ensure_safe_directories(
            directory
                .parent()
                .context("missing Common Files directory")?,
        )
        .context("unsafe Common Files directory")?;
        match fs::symlink_metadata(&directory) {
            Ok(_) => {
                ensure_safe_directories(&directory).context("unsafe managed Helper directory")?
            }
            Err(error) if error.kind() == io::ErrorKind::NotFound => {}
            Err(error) => return Err(error).context("inspect managed Helper directory"),
        }
        Ok(Self {
            directory,
            helper,
            core,
        })
    }

    fn publish(mut self) -> Result<PathBuf> {
        match fs::create_dir(&self.directory) {
            Ok(()) => {}
            Err(error) if error.kind() == io::ErrorKind::AlreadyExists => {}
            Err(error) => return Err(error).context("create managed Helper directory"),
        }
        ensure_safe_directories(&self.directory).context("unsafe managed Helper directory")?;
        let executable = self.directory.join(HELPER_EXE);
        publish_binary(&mut self.core, &self.directory.join(CORE_EXE))?;
        publish_binary(&mut self.helper, &executable)?;
        ensure_safe_service_path(&executable).context("unsafe managed Helper installation")?;
        Ok(executable)
    }
}

fn open_staging_source(path: &Path) -> Result<File> {
    let file = OpenOptions::new()
        .read(true)
        .share_mode(FILE_SHARE_READ)
        .custom_flags(FILE_FLAG_OPEN_REPARSE_POINT)
        .open(path)
        .with_context(|| format!("open bundled binary {}", path.display()))?;
    let metadata = file.metadata()?;
    reject_reparse_point(path, &metadata)?;
    if !metadata.is_file() {
        bail!("bundled binary is not a regular file: {}", path.display());
    }
    Ok(file)
}

#[link(name = "ntdll")]
extern "system" {
    fn NtAreMappedFilesTheSame(image: *const c_void, file: *const c_void) -> i32;
}

fn ensure_running_image(file: &File) -> Result<()> {
    let mapping = unsafe {
        CreateFileMappingW(
            file.as_raw_handle() as isize,
            null(),
            PAGE_READONLY,
            0,
            0,
            null(),
        )
    };
    if mapping == 0 {
        return Err(io::Error::last_os_error()).context("map the bundled Helper executable");
    }
    let view = unsafe { MapViewOfFile(mapping, FILE_MAP_READ, 0, 0, 1) };
    let view_error = view.Value.is_null().then(io::Error::last_os_error);
    unsafe { CloseHandle(mapping) };
    if let Some(error) = view_error {
        return Err(error).context("view the bundled Helper executable");
    }
    // The portable directory can change after UAC approves the running image.
    let image = unsafe { GetModuleHandleW(null()) };
    let same_file =
        image != 0 && unsafe { NtAreMappedFilesTheSame(image as *const c_void, view.Value) } == 0;
    unsafe { UnmapViewOfFile(view) };
    if !same_file {
        bail!("bundled Helper does not match the elevated executable");
    }
    Ok(())
}

fn verify_staging_core(core: &mut File, expected: &str) -> Result<()> {
    if !expected.is_empty() {
        if super::hub::sha256_file(core).context("hash the bundled Core executable")? != expected {
            bail!("bundled Core executable SHA256 mismatch");
        }
        core.rewind()
            .context("rewind the verified Core executable")?;
    }
    Ok(())
}

fn publish_binary(source: &mut File, destination: &Path) -> Result<()> {
    let temporary = destination.with_extension(format!("tmp-{}", std::process::id()));
    let mut output = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&temporary)
        .with_context(|| format!("create managed binary {}", temporary.display()))?;
    let result = (|| -> Result<()> {
        io::copy(source, &mut output)?;
        output.sync_all()?;
        drop(output);
        ensure_safe_acl(&temporary, MODIFY_FILE)?;
        fs::rename(&temporary, destination)?;
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_file(&temporary);
    }
    result.with_context(|| format!("publish managed binary {}", destination.display()))
}

fn trusted_sid(sid: *mut std::ffi::c_void) -> Result<bool> {
    let mut value = null_mut();
    if sid.is_null() || unsafe { ConvertSidToStringSidW(sid, &mut value) } == 0 {
        bail!("unable to inspect service file owner or ACL");
    }
    let mut length = 0;
    unsafe {
        while *value.add(length) != 0 {
            length += 1;
        }
    }
    let text = unsafe { String::from_utf16_lossy(std::slice::from_raw_parts(value, length)) };
    unsafe { LocalFree(value.cast()) };
    Ok(trusted_sid_text(&text))
}

fn trusted_sid_text(text: &str) -> bool {
    matches!(
        text,
        "S-1-5-18"
            | "S-1-5-32-544"
            | "S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464"
    )
}

fn ensure_safe_acl(path: &Path, disallowed: u32) -> Result<()> {
    let metadata =
        std::fs::symlink_metadata(path).with_context(|| format!("inspect {}", path.display()))?;
    reject_reparse_point(path, &metadata)?;
    let name = wide(path.as_os_str());
    let mut owner = null_mut();
    let mut dacl = null_mut();
    let mut descriptor = null_mut();
    let status = unsafe {
        GetNamedSecurityInfoW(
            name.as_ptr(),
            SE_FILE_OBJECT,
            OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION,
            &mut owner,
            null_mut(),
            &mut dacl,
            null_mut(),
            &mut descriptor,
        )
    };
    if status != ERROR_SUCCESS {
        bail!(
            "unable to inspect service path permissions: {}",
            path.display()
        );
    }
    let result = (|| -> Result<()> {
        if dacl.is_null() || !trusted_sid(owner)? {
            bail!("untrusted owner or missing ACL: {}", path.display());
        }
        let mut info: ACL_SIZE_INFORMATION = unsafe { std::mem::zeroed() };
        if unsafe {
            GetAclInformation(
                dacl,
                (&mut info as *mut ACL_SIZE_INFORMATION).cast(),
                std::mem::size_of::<ACL_SIZE_INFORMATION>() as u32,
                AclSizeInformation,
            )
        } == 0
        {
            bail!("unable to inspect service path ACL: {}", path.display());
        }
        if info.AceCount == 0 {
            bail!("empty service path ACL: {}", path.display());
        }
        for index in 0..info.AceCount {
            let mut raw = null_mut();
            if unsafe { GetAce(dacl, index, &mut raw) } == 0 || raw.is_null() {
                bail!("unable to inspect service path ACL: {}", path.display());
            }
            let header = unsafe { &*(raw as *const ACE_HEADER) };
            if !matches!(header.AceType, 0 | 1) {
                bail!("unsupported service path ACL: {}", path.display());
            }
            if u32::from(header.AceFlags) & INHERIT_ONLY_ACE != 0 {
                continue;
            }
            if header.AceType == 0 {
                let ace = unsafe { &*(raw as *const ACCESS_ALLOWED_ACE) };
                let write_mask = disallowed | 0x4000_0000 | 0x1000_0000;
                if ace.Mask & write_mask != 0
                    && !trusted_sid((&ace.SidStart as *const u32).cast_mut().cast())?
                {
                    bail!(
                        "service path can be modified by a non-administrator: {}",
                        path.display()
                    );
                }
            }
        }
        Ok(())
    })();
    unsafe { LocalFree(descriptor.cast()) };
    result
}

fn reject_reparse_point(path: &Path, metadata: &Metadata) -> Result<()> {
    if metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0 {
        bail!("service path contains a reparse point: {}", path.display());
    }
    Ok(())
}

fn ensure_safe_service_path(executable: &Path) -> Result<()> {
    let parent = executable
        .parent()
        .context("helper executable has no parent")?;
    ensure_safe_directories(parent)?;
    ensure_safe_acl(executable, MODIFY_FILE)?;
    ensure_safe_acl(&parent.join(CORE_EXE), MODIFY_FILE)
}

fn ensure_safe_directories(parent: &Path) -> Result<()> {
    for (index, directory) in parent.ancestors().enumerate() {
        let forbidden = if index == 0 {
            MODIFY_DIRECTORY
        } else {
            DELETE | WRITE_DAC | WRITE_OWNER | FILE_DELETE_CHILD
        };
        ensure_safe_acl(directory, forbidden)?;
    }
    let windows_temp = std::env::var_os("SystemRoot").map(|root| PathBuf::from(root).join("Temp"));
    let path = parent.canonicalize()?;
    if std::iter::once(std::env::temp_dir())
        .chain(windows_temp)
        .any(|temp| {
            temp.canonicalize()
                .is_ok_and(|temp| path_is_within(&path, &temp))
        })
    {
        bail!(
            "service directory is inside a temporary directory: {}",
            parent.display()
        );
    }
    Ok(())
}

fn path_is_within(path: &Path, directory: &Path) -> bool {
    let mut components = path.components();
    directory.components().all(|part| {
        components.next().is_some_and(|value| {
            value
                .as_os_str()
                .to_string_lossy()
                .eq_ignore_ascii_case(&part.as_os_str().to_string_lossy())
        })
    })
}

#[cfg(test)]
mod path_security_tests {
    use super::{
        ensure_running_image, ensure_safe_acl, managed_path, open_staging_source, path_is_within,
        trusted_sid_text, verify_staging_core, MODIFY_FILE,
    };
    use std::io::Read;
    use std::path::Path;

    #[test]
    fn trusts_only_system_administrators_and_trusted_installer() {
        assert!(trusted_sid_text("S-1-5-18"));
        assert!(trusted_sid_text("S-1-5-32-544"));
        assert!(trusted_sid_text(
            "S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464"
        ));
        assert!(!trusted_sid_text("S-1-1-0"));
        assert!(!trusted_sid_text("S-1-5-11"));
        assert!(!trusted_sid_text("S-1-5-32-545"));
        assert!(!trusted_sid_text("S-1-5-21-1-2-3-1001"));
    }

    #[test]
    fn checks_actual_windows_file_acls_without_changing_them() {
        let temporary =
            std::env::temp_dir().join(format!("flclash-acl-test-{}", std::process::id()));
        std::fs::write(&temporary, b"temporary").expect("create temporary file");
        let untrusted = ensure_safe_acl(&temporary, MODIFY_FILE);
        std::fs::remove_file(&temporary).expect("remove temporary file");
        assert!(
            untrusted.is_err(),
            "user-writable temporary file was accepted"
        );

        let windows = std::env::var_os("SystemRoot").expect("SystemRoot");
        let system_file = std::path::PathBuf::from(windows)
            .join("System32")
            .join("cmd.exe");
        ensure_safe_acl(&system_file, MODIFY_FILE).expect("system file ACL should be accepted");
    }

    #[test]
    fn managed_path_requires_an_absolute_local_common_files_directory() {
        assert_eq!(
            managed_path(Path::new(r"C:\Program Files\Common Files")).unwrap(),
            Path::new(r"C:\Program Files\Common Files\FlClashHelper"),
        );
        for path in [
            r"C:\",
            r"C:Common Files",
            r"\\server\share\Common Files",
            r"C:\parent\..\dir",
        ] {
            assert!(managed_path(Path::new(path)).is_err(), "accepted {path}");
        }
    }

    #[test]
    fn identifies_temporary_ancestors_by_component() {
        let directory = Path::new(r"C:\Windows\Temp");
        assert!(path_is_within(
            Path::new(r"c:\WINDOWS\TEMP\FlClash"),
            directory
        ));
        assert!(!path_is_within(
            Path::new(r"C:\Windows\Temporary\FlClash"),
            directory
        ));
    }

    #[test]
    fn stages_only_the_running_helper_image() {
        let executable = std::env::current_exe().unwrap();
        let helper = open_staging_source(&executable).unwrap();
        ensure_running_image(&helper).unwrap();

        let other = open_staging_source(Path::new(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/Cargo.toml"
        )))
        .unwrap();
        assert!(ensure_running_image(&other).is_err());
    }

    #[test]
    fn verifies_the_core_source_and_rewinds_the_handle_used_for_copy() {
        let executable = std::env::current_exe().unwrap();
        let mut source = open_staging_source(&executable).unwrap();
        let hash = super::super::hub::sha256_file(&mut source).unwrap();
        std::io::Seek::rewind(&mut source).unwrap();
        verify_staging_core(&mut source, &hash).unwrap();
        let mut signature = [0; 2];
        source.read_exact(&mut signature).unwrap();
        assert_eq!(&signature, b"MZ");
        std::io::Seek::rewind(&mut source).unwrap();
        assert!(verify_staging_core(&mut source, "unexpected").is_err());
    }
}

/// The SCM side of the Linux unit's `Restart=on-failure`; a clean stop stays stopped.
fn crash_recovery() -> ServiceFailureActions {
    let restart = ServiceAction {
        action_type: ServiceActionType::Restart,
        delay: SERVICE_RESTART_DELAY,
    };
    ServiceFailureActions {
        reset_period: ServiceFailureResetPeriod::After(SERVICE_FAILURE_RESET_PERIOD),
        reboot_msg: None,
        command: None,
        actions: Some(vec![restart.clone(), restart.clone(), restart]),
    }
}

fn uninstall_service() -> Result<()> {
    let manager = ServiceManager::local_computer(None::<&str>, ServiceManagerAccess::CONNECT)
        .context("open Windows service manager")?;
    remove_existing_service(&manager)?;
    if let Ok(directory) = managed_directory() {
        if ensure_safe_directories(&directory).is_ok() {
            let _ = fs::remove_file(directory.join(HELPER_EXE));
            let _ = fs::remove_file(directory.join(CORE_EXE));
            let _ = fs::remove_dir(directory);
        }
    }
    Ok(())
}

fn remove_existing_service(manager: &ServiceManager) -> Result<()> {
    let access = ServiceAccess::QUERY_STATUS | ServiceAccess::STOP | ServiceAccess::DELETE;
    let service = match manager.open_service(SERVICE_NAME, access) {
        Ok(service) => service,
        Err(error) if has_error_code(&error, ERROR_SERVICE_DOES_NOT_EXIST) => return Ok(()),
        Err(error) if has_error_code(&error, ERROR_SERVICE_MARKED_FOR_DELETE) => {
            return wait_for_deletion(manager)
        }
        Err(error) => return Err(error).context("open existing helper service"),
    };

    stop_service(&service)?;
    if let Err(error) = service.delete() {
        if !has_error_code(&error, ERROR_SERVICE_MARKED_FOR_DELETE)
            && !has_error_code(&error, ERROR_SERVICE_DOES_NOT_EXIST)
        {
            return Err(error).context("delete helper service");
        }
    }
    drop(service);
    wait_for_deletion(manager)
}

fn stop_service(service: &Service) -> Result<()> {
    let started_at = Instant::now();
    loop {
        let state = service
            .query_status()
            .context("query helper service before stopping")?
            .current_state;
        if state == ServiceState::Stopped {
            return Ok(());
        }
        if state != ServiceState::StopPending {
            if let Err(error) = service.stop() {
                if has_error_code(&error, ERROR_SERVICE_NOT_ACTIVE) {
                    return Ok(());
                }
                if !has_error_code(&error, ERROR_SERVICE_CANNOT_ACCEPT_CTRL) {
                    return Err(error).context("stop helper service");
                }
            }
        }
        if started_at.elapsed() >= SERVICE_OPERATION_TIMEOUT {
            bail!("timed out waiting for helper service to stop from {state:?}");
        }
        sleep(SERVICE_POLL_INTERVAL);
    }
}

fn wait_for_deletion(manager: &ServiceManager) -> Result<()> {
    let started_at = Instant::now();
    loop {
        match manager.open_service(SERVICE_NAME, ServiceAccess::QUERY_STATUS) {
            Err(error) if has_error_code(&error, ERROR_SERVICE_DOES_NOT_EXIST) => return Ok(()),
            Err(error) if !has_error_code(&error, ERROR_SERVICE_MARKED_FOR_DELETE) => {
                return Err(error).context("check helper service deletion")
            }
            Ok(service) => drop(service),
            Err(_) => {}
        }
        if started_at.elapsed() >= SERVICE_OPERATION_TIMEOUT {
            bail!("timed out waiting for helper service deletion");
        }
        sleep(SERVICE_POLL_INTERVAL);
    }
}

fn wait_for_running(service: &Service) -> Result<()> {
    let started_at = Instant::now();
    loop {
        let state = service
            .query_status()
            .context("query helper service after starting")?
            .current_state;
        match state {
            ServiceState::Running => return Ok(()),
            ServiceState::Stopped => bail!("helper service stopped during startup"),
            _ => {}
        }
        if started_at.elapsed() >= SERVICE_OPERATION_TIMEOUT {
            bail!("timed out waiting for helper service to run from {state:?}");
        }
        sleep(SERVICE_POLL_INTERVAL);
    }
}

fn has_error_code(error: &windows_service::Error, code: i32) -> bool {
    matches!(error, windows_service::Error::Winapi(error) if error.raw_os_error() == Some(code))
}

fn service_status(
    current_state: ServiceState,
    controls_accepted: ServiceControlAccept,
    checkpoint: u32,
    wait_hint: Duration,
    exit_code: u32,
) -> ServiceStatus {
    ServiceStatus {
        service_type: SERVICE_TYPE,
        current_state,
        controls_accepted,
        exit_code: ServiceExitCode::Win32(exit_code),
        checkpoint,
        wait_hint,
        process_id: None,
    }
}
