use crate::service::hub::CoreOwner;
use crate::service::owner::{owner_sid_arguments, service_command, ServiceCommand};
use crate::service::peer::{process_sid, serve_until};

use anyhow::{bail, Context, Result};
use std::ffi::{c_void, OsStr, OsString};
use std::fs::{self, File, Metadata, OpenOptions};
use std::io::{self, Seek};
use std::os::windows::{
    ffi::{OsStrExt, OsStringExt},
    fs::{MetadataExt, OpenOptionsExt},
    io::AsRawHandle,
};
use std::path::{Component, Path, PathBuf, Prefix};
use std::ptr::{null, null_mut};
use std::thread::sleep;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use tokio::runtime::Runtime;
use tokio::sync::watch;
use windows_sys::Win32::Foundation::{
    CloseHandle, LocalFree, ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND, ERROR_SUCCESS, HANDLE,
    WAIT_ABANDONED, WAIT_OBJECT_0,
};
use windows_sys::Win32::Security::Authorization::{
    ConvertSidToStringSidW, ConvertStringSecurityDescriptorToSecurityDescriptorW,
    GetNamedSecurityInfoW, SE_FILE_OBJECT,
};
use windows_sys::Win32::Security::{
    AclSizeInformation, GetAce, GetAclInformation, ACCESS_ALLOWED_ACE, ACE_HEADER,
    ACL_SIZE_INFORMATION, DACL_SECURITY_INFORMATION, INHERIT_ONLY_ACE, OWNER_SECURITY_INFORMATION,
    PROTECTED_DACL_SECURITY_INFORMATION, SECURITY_ATTRIBUTES,
};
use windows_sys::Win32::Storage::FileSystem::{
    GetDriveTypeW, MoveFileExW, DELETE, FILE_APPEND_DATA, FILE_ATTRIBUTE_REPARSE_POINT,
    FILE_DELETE_CHILD, FILE_FLAG_OPEN_REPARSE_POINT, FILE_SHARE_READ, FILE_WRITE_DATA,
    MOVEFILE_DELAY_UNTIL_REBOOT, WRITE_DAC, WRITE_OWNER,
};
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::System::Memory::{
    CreateFileMappingW, MapViewOfFile, UnmapViewOfFile, FILE_MAP_READ, PAGE_READONLY,
};
use windows_sys::Win32::System::Registry::{
    RegCloseKey, RegCreateKeyExW, RegDeleteKeyW, RegGetValueW, RegSetKeySecurity, RegSetValueExW,
    HKEY_LOCAL_MACHINE, KEY_SET_VALUE, KEY_WOW64_64KEY, REG_OPTION_NON_VOLATILE, REG_SZ,
    RRF_NOEXPAND, RRF_RT_REG_EXPAND_SZ, RRF_RT_REG_SZ, RRF_SUBKEY_WOW6464KEY,
};
use windows_sys::Win32::System::Threading::{
    CreateMutexW, ReleaseMutex, WaitForSingleObject, INFINITE,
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
const LIFECYCLE_MUTEX: &str = r"Global\FlClashHelperServiceLifecycleLock";
const HELPER_EXE: &str = "FlClashHelperService.exe";
const CORE_EXE: &str = env!("CORE_NAME");
const MANAGED_DIRECTORY: &str = "FlClashHelper";
const MANAGED_SOURCE_KEY: &str =
    r"SYSTEM\CurrentControlSet\Services\FlClashHelperService\ManagedSource";
const INSTALL_ORIGIN: &str = "InstallOriginDir";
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

#[link(name = "kernel32")]
extern "system" {
    fn ExpandEnvironmentStringsW(source: *const u16, destination: *mut u16, size: u32) -> u32;
}

#[link(name = "advapi32")]
extern "system" {
    fn ChangeServiceConfigW(
        service: isize,
        service_type: u32,
        start_type: u32,
        error_control: u32,
        binary_path: *const u16,
        load_order_group: *const u16,
        tag: *mut u32,
        dependencies: *const u16,
        account: *const u16,
        password: *const u16,
        display_name: *const u16,
    ) -> i32;
}

pub fn main() -> Result<()> {
    match service_command(std::env::args_os().skip(1))? {
        ServiceCommand::Run { .. } => {
            service_dispatcher::start(SERVICE_NAME, ffi_service_main).map_err(Into::into)
        }
        ServiceCommand::Install { owner_pid } => install_service(owner_pid),
        ServiceCommand::Uninstall => uninstall_service(),
    }
}

struct LifecycleLock(HANDLE);

impl LifecycleLock {
    fn acquire() -> Result<Self> {
        let acl = wide(OsStr::new("D:P(A;;GA;;;SY)(A;;GA;;;BA)"));
        let mut descriptor = null_mut();
        if unsafe {
            ConvertStringSecurityDescriptorToSecurityDescriptorW(
                acl.as_ptr(),
                1,
                &mut descriptor,
                null_mut(),
            )
        } == 0
        {
            return Err(io::Error::last_os_error()).context("build helper lifecycle mutex ACL");
        }
        let attributes = SECURITY_ATTRIBUTES {
            nLength: size_of::<SECURITY_ATTRIBUTES>() as u32,
            lpSecurityDescriptor: descriptor,
            bInheritHandle: 0,
        };
        let handle =
            unsafe { CreateMutexW(&attributes, 0, wide(OsStr::new(LIFECYCLE_MUTEX)).as_ptr()) };
        let creation_error = (handle == 0).then(io::Error::last_os_error);
        unsafe { LocalFree(descriptor.cast()) };
        if let Some(error) = creation_error {
            return Err(error).context("open helper lifecycle mutex");
        }
        // CreateMutexW also returns a valid handle when ERROR_ALREADY_EXISTS is set.
        if !matches!(
            unsafe { WaitForSingleObject(handle, INFINITE) },
            WAIT_OBJECT_0 | WAIT_ABANDONED
        ) {
            let error = io::Error::last_os_error();
            unsafe { CloseHandle(handle) };
            return Err(error).context("acquire helper lifecycle mutex");
        }
        Ok(Self(handle))
    }
}

impl Drop for LifecycleLock {
    fn drop(&mut self) {
        unsafe {
            ReleaseMutex(self.0);
            CloseHandle(self.0);
        }
    }
}

define_windows_service!(ffi_service_main, service_main);

fn service_main(_arguments: Vec<OsString>) {
    if let Err(error) = run_windows_service() {
        eprintln!("FlClash Helper service: {error:#}");
    }
}

fn run_windows_service() -> Result<()> {
    let ServiceCommand::Run { owner_sid } = service_command(std::env::args_os().skip(1))? else {
        bail!("the helper service has no owner");
    };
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
    let service_result = owner_profile(&owner_sid).and_then(|profile| {
        runtime.block_on(serve_until(
            CoreOwner {
                sid: owner_sid,
                profile,
                token: None,
            },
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
        ))
    });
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
    let _lock = LifecycleLock::acquire()?;
    let executable_path = std::env::current_exe().context("resolve helper executable path")?;
    let owner_sid = process_sid(owner_pid)
        .with_context(|| format!("read the account of process {owner_pid}"))?;
    let managed_root = managed_directory()?;
    let in_place = ensure_safe_service_path(&executable_path).is_ok()
        && !path_is_within(&executable_path, &managed_root);
    let manager = ServiceManager::local_computer(
        None::<&str>,
        ServiceManagerAccess::CONNECT | ServiceManagerAccess::CREATE_SERVICE,
    )
    .context("open Windows service manager")?;
    let origin = if in_place {
        None
    } else if path_is_within(&executable_path, &managed_root) {
        Some(PathBuf::from(registry_string(
            MANAGED_SOURCE_KEY,
            INSTALL_ORIGIN,
            RRF_RT_REG_SZ,
        )?))
    } else {
        Some(normalize_local_directory(
            executable_path
                .parent()
                .context("helper source directory")?,
        )?)
    };
    let executable_path = if in_place {
        executable_path
    } else {
        StagedInstall::prepare(&executable_path, &managed_root)?.publish()?
    };
    let result = activate_service(&manager, &executable_path, &owner_sid, origin.as_deref());
    if result.is_ok() {
        collect_managed_versions(&manager, &managed_root, Some(&executable_path), None);
    } else if !in_place && !registration_may_reference(&manager, &executable_path) {
        if let Some(directory) = executable_path.parent() {
            remove_managed_binaries(directory, None);
        }
    }
    result
}

fn activate_service(
    manager: &ServiceManager,
    path: &Path,
    owner_sid: &str,
    origin: Option<&Path>,
) -> Result<()> {
    let existing_access = ServiceAccess::QUERY_CONFIG
        | ServiceAccess::QUERY_STATUS
        | ServiceAccess::STOP
        | ServiceAccess::CHANGE_CONFIG
        | ServiceAccess::START;
    match manager.open_service(SERVICE_NAME, existing_access) {
        Ok(service) => return replace_service(&service, path, owner_sid, origin),
        Err(error) if has_error_code(&error, ERROR_SERVICE_DOES_NOT_EXIST) => {}
        Err(error) if has_error_code(&error, ERROR_SERVICE_MARKED_FOR_DELETE) => {
            wait_for_deletion(manager)?
        }
        Err(error) => return Err(error).context("open existing helper service"),
    }
    let service_info = ServiceInfo {
        name: OsString::from(SERVICE_NAME),
        display_name: OsString::from(SERVICE_NAME),
        service_type: SERVICE_TYPE,
        start_type: ServiceStartType::AutoStart,
        error_control: ServiceErrorControl::Normal,
        executable_path: path.to_owned(),
        launch_arguments: owner_sid_arguments(owner_sid),
        dependencies: Vec::new(),
        account_name: None,
        account_password: None,
    };
    let service = manager
        .create_service(&service_info, existing_access | ServiceAccess::DELETE)
        .context("create helper service")?;
    let result = start_configured_service(&service, origin);
    if let Err(error) = result {
        let stopped = stop_service(&service);
        let deleted = service
            .delete()
            .context("delete failed helper registration");
        drop(service);
        return match stopped
            .and(deleted)
            .and_then(|()| wait_for_deletion(manager))
        {
            Ok(()) => Err(error),
            Err(cleanup) => {
                Err(error.context(format!("could not remove failed registration: {cleanup:#}")))
            }
        };
    }
    Ok(())
}

fn service_image_path(path: &Path, owner_sid: &str) -> OsString {
    let mut command = OsString::from("\"");
    command.push(path);
    command.push("\"");
    for argument in owner_sid_arguments(owner_sid) {
        command.push(" ");
        command.push(argument);
    }
    command
}

fn change_service_image(service: &Service, image: &OsStr) -> Result<()> {
    // QueryServiceConfigW returns the full command line. Restore it byte-for-byte.
    let image = wide(image);
    let unchanged = u32::MAX;
    if unsafe {
        ChangeServiceConfigW(
            service.raw_handle(),
            unchanged,
            unchanged,
            unchanged,
            image.as_ptr(),
            null(),
            null_mut(),
            null(),
            null(),
            null(),
            null(),
        )
    } == 0
    {
        return Err(io::Error::last_os_error()).context("change helper service image path");
    }
    Ok(())
}

fn replace_service(service: &Service, path: &Path, sid: &str, origin: Option<&Path>) -> Result<()> {
    let original = service
        .query_config()
        .context("read original helper configuration")?;
    let mut recovery = service
        .get_failure_actions()
        .context("read original helper recovery actions")?;
    recovery.actions.get_or_insert_with(Vec::new);
    let was_running = !matches!(
        service.query_status()?.current_state,
        ServiceState::Stopped | ServiceState::StopPending
    );
    switch_service_image(
        original.executable_path.as_os_str(),
        &service_image_path(path, sid),
        was_running,
        |operation| match operation {
            UpgradeOperation::Stop => stop_service(service),
            UpgradeOperation::SetImage(image) => change_service_image(service, image),
            UpgradeOperation::StartNew => start_configured_service(service, origin),
            UpgradeOperation::RestoreRecovery => service
                .update_failure_actions(recovery.clone())
                .context("restore helper recovery actions"),
            UpgradeOperation::RestartOriginal => start_and_wait(service),
        },
    )
}

enum UpgradeOperation<'a> {
    Stop,
    SetImage(&'a OsStr),
    StartNew,
    RestoreRecovery,
    RestartOriginal,
}

fn switch_service_image(
    original: &OsStr,
    next: &OsStr,
    was_running: bool,
    mut operate: impl FnMut(UpgradeOperation<'_>) -> Result<()>,
) -> Result<()> {
    operate(UpgradeOperation::Stop)?;
    let updated = operate(UpgradeOperation::SetImage(next))
        .and_then(|()| operate(UpgradeOperation::StartNew));
    if let Err(error) = updated {
        let stop_result = operate(UpgradeOperation::Stop);
        let image_result = operate(UpgradeOperation::SetImage(original));
        let recovery_result = operate(UpgradeOperation::RestoreRecovery);
        let restart_result = if was_running && stop_result.is_ok() && image_result.is_ok() {
            operate(UpgradeOperation::RestartOriginal)
        } else {
            Ok(())
        };
        let failures: Vec<_> = [stop_result, image_result, recovery_result, restart_result]
            .into_iter()
            .filter_map(Result::err)
            .map(|failure| format!("{failure:#}"))
            .collect();
        return if failures.is_empty() {
            Err(error)
        } else {
            Err(error.context(format!(
                "helper upgrade rollback failed: {}",
                failures.join(", ")
            )))
        };
    }
    Ok(())
}

fn registration_may_reference(manager: &ServiceManager, path: &Path) -> bool {
    match manager.open_service(SERVICE_NAME, ServiceAccess::QUERY_CONFIG) {
        Ok(service) => service.query_config().map_or(true, |config| {
            config
                .executable_path
                .to_string_lossy()
                .to_lowercase()
                .contains(path.to_string_lossy().to_lowercase().as_str())
        }),
        Err(error) => !has_error_code(&error, ERROR_SERVICE_DOES_NOT_EXIST),
    }
}

fn start_configured_service(service: &Service, origin: Option<&Path>) -> Result<()> {
    service
        .update_failure_actions(crash_recovery())
        .context("configure helper service recovery")?;
    start_and_wait(service)?;
    set_managed_source(origin)
}

fn start_and_wait(service: &Service) -> Result<()> {
    if let Err(error) = service.start::<&OsStr>(&[]) {
        if !has_error_code(&error, ERROR_SERVICE_ALREADY_RUNNING) {
            return Err(error).context("start helper service");
        }
    }
    wait_for_running(service)
}

fn managed_directory() -> Result<PathBuf> {
    let common_files = registry_string(
        r"SOFTWARE\Microsoft\Windows\CurrentVersion",
        "CommonFilesDir",
        RRF_RT_REG_SZ,
    )?;
    managed_path(Path::new(&common_files))
}

fn registry_string(key: &str, value: &str, flags: u32) -> Result<OsString> {
    let name = value;
    let key = wide(OsStr::new(key));
    let value = wide(OsStr::new(value));
    let mut buffer = vec![0u16; 32768];
    let mut bytes = (buffer.len() * size_of::<u16>()) as u32;
    let status = unsafe {
        RegGetValueW(
            HKEY_LOCAL_MACHINE,
            key.as_ptr(),
            value.as_ptr(),
            flags | RRF_SUBKEY_WOW6464KEY,
            null_mut(),
            buffer.as_mut_ptr().cast(),
            &mut bytes,
        )
    };
    if status != ERROR_SUCCESS {
        return Err(io::Error::from_raw_os_error(status as i32))
            .with_context(|| format!("read {name} from HKLM"));
    }
    let length = buffer[..bytes as usize / size_of::<u16>()]
        .iter()
        .position(|&unit| unit == 0)
        .context("registry string is not terminated")?;
    Ok(OsString::from_wide(&buffer[..length]))
}

fn owner_profile(sid: &str) -> Result<PathBuf> {
    let key = format!(r"SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\{sid}");
    let profile = registry_string(
        &key,
        "ProfileImagePath",
        RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ | RRF_NOEXPAND,
    )?;
    let source = wide(&profile);
    let length = unsafe { ExpandEnvironmentStringsW(source.as_ptr(), null_mut(), 0) };
    if length == 0 {
        return Err(io::Error::last_os_error()).context("expand owner ProfileImagePath");
    }
    let mut expanded = vec![0; length as usize];
    let written =
        unsafe { ExpandEnvironmentStringsW(source.as_ptr(), expanded.as_mut_ptr(), length) };
    if written == 0 || written > length {
        bail!("could not expand owner ProfileImagePath");
    }
    let profile = PathBuf::from(OsString::from_wide(&expanded[..written as usize - 1]));
    if !matches!(profile.components().next(), Some(Component::Prefix(prefix)) if matches!(prefix.kind(), Prefix::Disk(_)))
        || !profile.is_absolute()
        || profile.parent().is_none()
        || profile
            .components()
            .any(|part| matches!(part, Component::ParentDir))
    {
        bail!("owner ProfileImagePath must be an absolute local profile directory");
    }
    let drive = profile.ancestors().last().context("owner profile drive")?;
    // DRIVE_REMOVABLE, DRIVE_FIXED, or DRIVE_RAMDISK.
    if !matches!(
        unsafe { GetDriveTypeW(wide(drive.as_os_str()).as_ptr()) },
        2 | 3 | 6
    ) {
        bail!("owner ProfileImagePath is not on a local drive");
    }
    for directory in profile.ancestors() {
        let metadata =
            fs::symlink_metadata(directory).context("inspect owner profile directory")?;
        reject_reparse_point(directory, &metadata)?;
        if !metadata.is_dir() {
            bail!("owner profile path contains a non-directory");
        }
    }
    Ok(profile)
}

fn normalize_local_directory(path: &Path) -> Result<PathBuf> {
    let canonical = path
        .canonicalize()
        .with_context(|| format!("normalize directory {}", path.display()))?;
    let mut units: Vec<u16> = canonical.as_os_str().encode_wide().collect();
    if matches!(canonical.components().next(), Some(Component::Prefix(prefix)) if matches!(prefix.kind(), Prefix::VerbatimDisk(_)))
    {
        units.drain(..4);
    } else if !matches!(canonical.components().next(), Some(Component::Prefix(prefix)) if matches!(prefix.kind(), Prefix::Disk(_)))
    {
        bail!("not an absolute local directory: {}", path.display());
    }
    Ok(PathBuf::from(OsString::from_wide(&units)))
}

fn set_managed_source(origin: Option<&Path>) -> Result<()> {
    let key = wide(OsStr::new(MANAGED_SOURCE_KEY));
    let Some(origin) = origin else {
        let status = unsafe { RegDeleteKeyW(HKEY_LOCAL_MACHINE, key.as_ptr()) };
        if !matches!(
            status,
            ERROR_SUCCESS | ERROR_FILE_NOT_FOUND | ERROR_PATH_NOT_FOUND
        ) {
            return Err(io::Error::from_raw_os_error(status as i32))
                .context("delete ManagedSource");
        }
        return Ok(());
    };
    let mut descriptor = null_mut();
    let acl = wide(OsStr::new("D:P(A;;KA;;;SY)(A;;KA;;;BA)"));
    if unsafe {
        ConvertStringSecurityDescriptorToSecurityDescriptorW(
            acl.as_ptr(),
            1,
            &mut descriptor,
            null_mut(),
        )
    } == 0
    {
        return Err(io::Error::last_os_error()).context("build ManagedSource registry ACL");
    }
    let attributes = SECURITY_ATTRIBUTES {
        nLength: size_of::<SECURITY_ATTRIBUTES>() as u32,
        lpSecurityDescriptor: descriptor,
        bInheritHandle: 0,
    };
    let mut handle = 0;
    let mut status = unsafe {
        RegCreateKeyExW(
            HKEY_LOCAL_MACHINE,
            key.as_ptr(),
            0,
            null(),
            REG_OPTION_NON_VOLATILE,
            KEY_SET_VALUE | KEY_WOW64_64KEY | WRITE_DAC,
            &attributes,
            &mut handle,
            null_mut(),
        )
    };
    if status == ERROR_SUCCESS {
        status = unsafe {
            RegSetKeySecurity(
                handle,
                DACL_SECURITY_INFORMATION | PROTECTED_DACL_SECURITY_INFORMATION,
                descriptor,
            )
        };
        if status == ERROR_SUCCESS {
            let value = wide(origin.as_os_str());
            status = unsafe {
                RegSetValueExW(
                    handle,
                    wide(OsStr::new(INSTALL_ORIGIN)).as_ptr(),
                    0,
                    REG_SZ,
                    value.as_ptr().cast(),
                    (value.len() * size_of::<u16>()) as u32,
                )
            };
        }
        unsafe { RegCloseKey(handle) };
    }
    unsafe { LocalFree(descriptor.cast()) };
    if status != ERROR_SUCCESS {
        return Err(io::Error::from_raw_os_error(status as i32))
            .context("record managed Helper installation origin");
    }
    Ok(())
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
    fn prepare(executable: &Path, directory: &Path) -> Result<Self> {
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
        ensure_safe_directories(
            directory
                .parent()
                .context("missing Common Files directory")?,
        )
        .context("unsafe Common Files directory")?;
        match fs::symlink_metadata(directory) {
            Ok(_) => {
                ensure_safe_directories(directory).context("unsafe managed Helper directory")?
            }
            Err(error) if error.kind() == io::ErrorKind::NotFound => {}
            Err(error) => return Err(error).context("inspect managed Helper directory"),
        }
        Ok(Self {
            directory: directory.to_owned(),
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
        let hash = env!("CORE_SHA256").get(..12).unwrap_or("000000000000");
        let timestamp = SystemTime::now().duration_since(UNIX_EPOCH)?.as_nanos();
        let name = format!("v-{hash}-{}-{timestamp}", std::process::id());
        publish_version(&self.directory, &name, |directory| {
            ensure_safe_directories(directory).context("unsafe managed version directory")?;
            publish_binary(&mut self.core, &directory.join(CORE_EXE))?;
            let executable = directory.join(HELPER_EXE);
            publish_binary(&mut self.helper, &executable)?;
            ensure_safe_service_path(&executable).context("unsafe managed Helper installation")
        })
    }
}

fn publish_version(
    root: &Path,
    name: &str,
    publish: impl FnOnce(&Path) -> Result<()>,
) -> Result<PathBuf> {
    if !is_version_directory(OsStr::new(name)) {
        bail!("invalid managed version directory name");
    }
    let directory = root.join(name);
    fs::create_dir(&directory).context("create managed version directory")?;
    if let Err(error) = publish(&directory) {
        remove_managed_binaries(&directory, None);
        return Err(error);
    }
    Ok(directory.join(HELPER_EXE))
}

fn is_version_directory(name: &OsStr) -> bool {
    let Some(name) = name.to_str().and_then(|name| name.strip_prefix("v-")) else {
        return false;
    };
    let mut parts = name.split('-');
    let hash = parts.next().unwrap_or_default();
    hash.len() == 12
        && hash.bytes().all(|unit| unit.is_ascii_hexdigit())
        && parts.next().is_some_and(|pid| pid.parse::<u32>().is_ok())
        && parts
            .next()
            .is_some_and(|time| time.parse::<u128>().is_ok())
        && parts.next().is_none()
}

fn collect_managed_versions(
    manager: &ServiceManager,
    root: &Path,
    active: Option<&Path>,
    running_uninstaller: Option<&Path>,
) {
    if ensure_safe_directories(root).is_err() {
        return;
    }
    for_each_retired_version(root, active, |directory| {
        if ensure_safe_directories(directory).is_ok()
            && !registration_may_reference(manager, &directory.join(HELPER_EXE))
        {
            remove_managed_binaries(directory, running_uninstaller);
        }
    });
    if active.is_none_or(|path| {
        !path
            .parent()
            .is_some_and(|parent| path_is_within(parent, root) && path_is_within(root, parent))
    }) && !registration_may_reference(manager, &root.join(HELPER_EXE))
    {
        remove_managed_binaries(root, running_uninstaller);
    }
}

fn for_each_retired_version(root: &Path, active: Option<&Path>, mut retire: impl FnMut(&Path)) {
    if let Ok(entries) = fs::read_dir(root) {
        for entry in entries.flatten() {
            let directory = entry.path();
            if is_version_directory(&entry.file_name())
                && active.is_none_or(|path| !path_is_within(path, &directory))
                && entry.file_type().is_ok_and(|kind| kind.is_dir())
            {
                retire(&directory);
            }
        }
    }
}

fn remove_managed_binaries(directory: &Path, running_uninstaller: Option<&Path>) {
    if !fs::symlink_metadata(directory).is_ok_and(|metadata| {
        metadata.is_dir() && reject_reparse_point(directory, &metadata).is_ok()
    }) {
        return;
    }
    let mut deferred = false;
    for name in [CORE_EXE, HELPER_EXE] {
        let path = directory.join(name);
        if !fs::symlink_metadata(&path).is_ok_and(|metadata| {
            metadata.is_file() && reject_reparse_point(&path, &metadata).is_ok()
        }) {
            continue;
        }
        if fs::remove_file(&path).is_err()
            && running_uninstaller.is_some_and(|running| {
                path_is_within(running, &path) && path_is_within(&path, running)
            })
        {
            deferred = unsafe {
                MoveFileExW(
                    wide(path.as_os_str()).as_ptr(),
                    null(),
                    MOVEFILE_DELAY_UNTIL_REBOOT,
                )
            } != 0;
        }
    }
    if fs::remove_dir(directory).is_err() && deferred {
        unsafe {
            MoveFileExW(
                wide(directory.as_os_str()).as_ptr(),
                null(),
                MOVEFILE_DELAY_UNTIL_REBOOT,
            )
        };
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
    let mut output = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(destination)
        .with_context(|| format!("create managed binary {}", destination.display()))?;
    io::copy(source, &mut output)?;
    output.sync_all()?;
    ensure_safe_acl(destination, MODIFY_FILE)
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
    use super::*;
    use std::io::Read;

    #[test]
    fn rollback_restores_image_and_recovery_when_stopping_the_new_service_fails() {
        let original = OsStr::new("original image");
        let next = OsStr::new("new image");
        let mut stopped = false;
        let mut image_restored = false;
        let mut recovery_restored = false;
        let result = switch_service_image(original, next, true, |operation| {
            match operation {
                UpgradeOperation::Stop if stopped => bail!("fixture rollback stop failed"),
                UpgradeOperation::Stop => stopped = true,
                UpgradeOperation::SetImage(image) if image == original => image_restored = true,
                UpgradeOperation::SetImage(_) => {}
                UpgradeOperation::StartNew => bail!("fixture start failed"),
                UpgradeOperation::RestoreRecovery => recovery_restored = true,
                UpgradeOperation::RestartOriginal => panic!("restarted after failed rollback stop"),
            }
            Ok(())
        });
        let error = format!("{:#}", result.unwrap_err());
        assert!(image_restored && recovery_restored);
        assert!(
            error.contains("fixture start failed")
                && error.contains("fixture rollback stop failed")
        );
    }

    #[test]
    fn failed_upgrade_restores_the_original_image_and_running_state() {
        let original =
            OsStr::new(r#""C:\old path\FlClashHelperService.exe" --owner-sid S-1-5-21-100"#);
        let next = OsStr::new(r#""C:\new path\FlClashHelperService.exe" --owner-sid S-1-5-21-101"#);
        for fail_switch in [true, false] {
            for was_running in [true, false] {
                let mut image = original.to_owned();
                let mut running = was_running;
                let mut recovery_restored = false;
                let mut restart_count = 0;
                let result = switch_service_image(original, next, was_running, |operation| {
                    match operation {
                        UpgradeOperation::Stop => running = false,
                        UpgradeOperation::SetImage(value) => {
                            assert!(!running);
                            if value == next && fail_switch {
                                bail!("fixture switch failure");
                            }
                            image = value.to_owned();
                        }
                        UpgradeOperation::StartNew => {
                            assert_eq!(image, next);
                            running = true;
                            bail!("fixture start failure");
                        }
                        UpgradeOperation::RestoreRecovery => recovery_restored = true,
                        UpgradeOperation::RestartOriginal => {
                            assert!(recovery_restored);
                            assert_eq!(image, original);
                            restart_count += 1;
                            running = true;
                        }
                    }
                    Ok(())
                });
                assert!(result.is_err());
                assert!(recovery_restored);
                assert_eq!(image, original);
                assert_eq!(running, was_running);
                assert_eq!(restart_count, usize::from(was_running));
            }
        }
    }

    #[test]
    fn publishes_a_complete_upgrade_and_retires_only_old_version_directories() -> Result<()> {
        let root =
            std::env::temp_dir().join(format!("flclash-version-test-{}", std::process::id()));
        fs::create_dir(&root)?;
        struct Cleanup(PathBuf);
        impl Drop for Cleanup {
            fn drop(&mut self) {
                let _ = fs::remove_dir_all(&self.0);
            }
        }
        let _cleanup = Cleanup(root.clone());
        let old_version = "v-0123456789ab-11-100";
        let new_version = "v-0123456789ab-12-200";
        let write_binaries = |dir: &Path| -> Result<()> {
            fs::write(dir.join(HELPER_EXE), b"helper")?;
            fs::write(dir.join(CORE_EXE), b"core")?;
            Ok(())
        };
        let previous = publish_version(&root, old_version, write_binaries)?;
        let failed = publish_version(&root, "v-0123456789ab-12-199", |dir| {
            fs::write(dir.join(CORE_EXE), b"partial")?;
            bail!("fixture publish failure");
        });
        assert!(failed.is_err());
        assert!(!root.join("v-0123456789ab-12-199").exists());
        assert!(previous.is_file());
        let active = publish_version(&root, new_version, write_binaries)?;
        assert_eq!(fs::read(&active)?, b"helper");
        assert_eq!(fs::read(active.with_file_name(CORE_EXE))?, b"core");
        assert!(publish_version(&root, new_version, |_| panic!("active path was reused")).is_err());
        let unrelated = root.join("unrelated");
        fs::create_dir(&unrelated)?;
        for_each_retired_version(&root, Some(&active), |directory| {
            remove_managed_binaries(directory, None)
        });
        assert!(!previous.exists());
        assert!(active.is_file());
        assert!(unrelated.is_dir());
        Ok(())
    }

    #[test]
    fn service_image_preserves_spaced_path_and_registered_owner() {
        let image = service_image_path(
            Path::new(r"C:\Program Files\FlClashHelperService.exe"),
            "S-1-5-21-100",
        );
        assert_eq!(
            image,
            "\"C:\\Program Files\\FlClashHelperService.exe\" --owner-sid S-1-5-21-100"
        );
    }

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
    let _lock = LifecycleLock::acquire()?;
    let manager = ServiceManager::local_computer(None::<&str>, ServiceManagerAccess::CONNECT)
        .context("open Windows service manager")?;
    if let Some(expected) =
        std::env::var_os("FLCLASH_HELPER_UNINSTALL_IMAGE").filter(|value| !value.is_empty())
    {
        match manager.open_service(SERVICE_NAME, ServiceAccess::QUERY_CONFIG) {
            Ok(service) if service.query_config()?.executable_path.as_os_str() != expected => {
                return Ok(())
            }
            Ok(_) => {}
            Err(error)
                if has_error_code(&error, ERROR_SERVICE_DOES_NOT_EXIST)
                    || has_error_code(&error, ERROR_SERVICE_MARKED_FOR_DELETE) =>
            {
                return Ok(())
            }
            Err(error) => return Err(error).context("verify helper uninstall registration"),
        }
    }
    remove_existing_service(&manager)?;
    if let Ok(directory) = managed_directory() {
        let executable = std::env::current_exe().ok();
        collect_managed_versions(&manager, &directory, None, executable.as_deref());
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
