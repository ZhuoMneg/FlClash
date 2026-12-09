package core

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"unsafe"

	"golang.org/x/sys/windows"
)

type confinedHome struct {
	authz   uintptr
	profile string
	home    string
}

var privilegedHome atomic.Pointer[confinedHome]

const (
	directoryAccess = windows.FILE_READ_ATTRIBUTES | windows.FILE_TRAVERSE
	ownerHomeAccess = windows.FILE_GENERIC_READ | windows.FILE_TRAVERSE | windows.FILE_WRITE_DATA | windows.FILE_APPEND_DATA
	confinedShare   = windows.FILE_SHARE_READ | windows.FILE_SHARE_WRITE
	helperTokenEnv  = "FLCLASH_HELPER_OWNER_TOKEN"
)

func helperPathGuardEnabled() bool { return os.Getenv(helperOwnerSIDEnv) != "" }

func prepareConfinedHome(path string) (string, error) {
	if !helperPathGuardEnabled() {
		return path, nil
	}
	inherited := os.Getenv(helperTokenEnv) != ""
	var context uintptr
	if inherited {
		var err error
		context, err = inheritedOwnerAccess()
		if err != nil {
			return "", fmt.Errorf("resolve Helper owner's Windows groups: %w", err)
		}
	}
	profileTree, err := openConfinedDirectory(os.Getenv(helperUserProfileEnv), directoryAccess)
	if err != nil {
		return "", fmt.Errorf("invalid Helper user profile: %w", err)
	}
	defer profileTree.close()
	profile, err := finalConfinedPath(profileTree.handle())
	if err != nil {
		return "", err
	}
	if filepath.Dir(profile) == profile || isSystemDirectory(profile) {
		return "", os.ErrPermission
	}
	homeTree, err := openConfinedDirectory(path, directoryAccess|windows.READ_CONTROL)
	if err != nil {
		return "", fmt.Errorf("invalid Core home: %w", err)
	}
	defer homeTree.close()
	home, err := finalConfinedPath(homeTree.handle())
	if err != nil {
		return "", err
	}
	if !strictlyBelow(home, profile) || isSystemDirectory(home) {
		return "", fmt.Errorf("Core home must be inside the Helper owner's profile: %w", os.ErrPermission)
	}
	scope := &confinedHome{authz: context, profile: profile, home: home}
	if !inherited {
		scope.authz, err = newOwnerAccessContext(windows.GetCurrentProcessToken())
		if err != nil {
			return "", fmt.Errorf("resolve Helper owner's Windows groups: %w", err)
		}
		runtime.AddCleanup(scope, freeOwnerAccessContext, scope.authz)
	}
	if err := scope.checkAccess(homeTree.handle(), ownerHomeAccess); err != nil {
		return "", fmt.Errorf("Core home access for Helper owner: %w", err)
	}
	privilegedHome.Store(scope)
	return home, nil
}

func isSystemDirectory(path string) bool {
	for _, name := range []string{"SystemRoot", "ProgramFiles", "ProgramFiles(x86)", "ProgramW6432", "ProgramData"} {
		if value := os.Getenv(name); value != "" {
			root := filepath.Clean(value)
			if strings.EqualFold(path, root) || strictlyBelow(strings.ToUpper(path), strings.ToUpper(root)) {
				return true
			}
		}
	}
	return false
}

func strictlyBelow(path, directory string) bool {
	return strings.HasPrefix(path, strings.TrimRight(directory, `\`)+`\`) && path != directory
}

func localPath(path string) (string, error) {
	path = strings.ReplaceAll(path, "/", `\`)
	if len(path) < 3 || path[1:3] != `:\` ||
		!(path[0] >= 'A' && path[0] <= 'Z' || path[0] >= 'a' && path[0] <= 'z') {
		return "", fmt.Errorf("expected absolute local disk path: %w", os.ErrPermission)
	}
	for part := range strings.SplitSeq(path[3:], `\`) {
		if part != "" && part != "." && !validPathComponent(part) {
			return "", fmt.Errorf("invalid Windows path component %q: %w", part, os.ErrPermission)
		}
	}
	return filepath.Clean(path), nil
}

func validPathComponent(part string) bool {
	return part != "" && !strings.ContainsAny(part, "\x00:/\\") && strings.TrimRight(part, ". ") == part
}

type directoryHandles []windows.Handle

func (tree directoryHandles) handle() windows.Handle { return tree[len(tree)-1] }

func (tree directoryHandles) close() {
	for i := len(tree) - 1; i >= 0; i-- {
		_ = windows.CloseHandle(tree[i])
	}
}

func openConfinedDirectory(path string, access uint32) (directoryHandles, error) {
	path, err := localPath(path)
	if err != nil {
		return nil, err
	}
	drive, err := windows.UTF16PtrFromString(path[:3])
	if err != nil {
		return nil, err
	}
	switch windows.GetDriveType(drive) {
	case windows.DRIVE_FIXED, windows.DRIVE_REMOVABLE, windows.DRIVE_RAMDISK:
	default:
		return nil, fmt.Errorf("path must be on a local disk: %w", os.ErrPermission)
	}
	rootAccess := uint32(directoryAccess)
	if len(path) == 3 {
		rootAccess |= access
	}
	root, err := windows.CreateFile(drive, rootAccess, confinedShare, nil, windows.OPEN_EXISTING,
		windows.FILE_FLAG_BACKUP_SEMANTICS|windows.FILE_FLAG_OPEN_REPARSE_POINT, 0)
	if err != nil {
		return nil, err
	}
	tree := directoryHandles{root}
	if err := checkFileAttributes(root); err != nil {
		tree.close()
		return nil, err
	}
	if len(path) == 3 {
		return tree, nil
	}
	parts := strings.Split(path[3:], `\`)
	for i, part := range parts {
		desired := uint32(directoryAccess)
		if i == len(parts)-1 {
			desired |= access
		}
		handle, err := openConfinedChild(tree.handle(), part, desired, windows.FILE_OPEN, windows.FILE_DIRECTORY_FILE)
		if err != nil {
			tree.close()
			return nil, err
		}
		tree = append(tree, handle)
	}
	return tree, nil
}

func openConfinedChild(parent windows.Handle, name string, access, disposition, options uint32) (windows.Handle, error) {
	if !validPathComponent(name) {
		return 0, os.ErrPermission
	}
	child, err := windows.NewNTUnicodeString(name)
	if err != nil {
		return 0, err
	}
	attributes := windows.OBJECT_ATTRIBUTES{
		RootDirectory: parent,
		ObjectName:    child,
		Attributes:    windows.OBJ_CASE_INSENSITIVE | windows.OBJ_DONT_REPARSE,
	}
	attributes.Length = uint32(unsafe.Sizeof(attributes))
	var handle windows.Handle
	var status windows.IO_STATUS_BLOCK
	// Hold ancestors open without FILE_SHARE_DELETE and resolve each child from its parent handle.
	err = windows.NtCreateFile(&handle, access|windows.SYNCHRONIZE, &attributes, &status, nil,
		windows.FILE_ATTRIBUTE_NORMAL, confinedShare, disposition,
		options|windows.FILE_OPEN_REPARSE_POINT|windows.FILE_SYNCHRONOUS_IO_NONALERT, 0, 0)
	if err != nil {
		if status, ok := err.(windows.NTStatus); ok {
			return 0, status.Errno()
		}
		return 0, err
	}
	if err := checkFileAttributes(handle); err != nil {
		_ = windows.CloseHandle(handle)
		return 0, err
	}
	return handle, nil
}

func checkFileAttributes(handle windows.Handle) error {
	var info windows.ByHandleFileInformation
	if err := windows.GetFileInformationByHandle(handle, &info); err != nil {
		return err
	}
	if info.FileAttributes&windows.FILE_ATTRIBUTE_REPARSE_POINT != 0 {
		return fmt.Errorf("Windows reparse point: %w", os.ErrPermission)
	}
	return nil
}

func finalConfinedPath(handle windows.Handle) (string, error) {
	buffer := make([]uint16, windows.MAX_PATH)
	for {
		size, err := windows.GetFinalPathNameByHandle(handle, &buffer[0], uint32(len(buffer)), 0)
		if err != nil {
			return "", err
		}
		if size >= uint32(len(buffer)) {
			buffer = make([]uint16, size+1)
			continue
		}
		return localPath(strings.TrimPrefix(windows.UTF16ToString(buffer[:size]), `\\?\`))
	}
}

var (
	authzDLL               = windows.NewLazySystemDLL("authz.dll")
	authzInitializeManager = authzDLL.NewProc("AuthzInitializeResourceManager")
	authzInitializeContext = authzDLL.NewProc("AuthzInitializeContextFromToken")
	authzFreeContext       = authzDLL.NewProc("AuthzFreeContext")
	authzCheck             = authzDLL.NewProc("AuthzAccessCheck")
	authzManager           = sync.OnceValues(func() (uintptr, error) {
		const noAudit = 1
		var manager uintptr
		result, _, err := authzInitializeManager.Call(noAudit, 0, 0, 0, 0, uintptr(unsafe.Pointer(&manager)))
		if result == 0 {
			return 0, err
		}
		return manager, nil
	})
)

var inheritedOwnerAccess = sync.OnceValues(func() (uintptr, error) {
	value, err := strconv.ParseUint(os.Getenv(helperTokenEnv), 10, strconv.IntSize)
	handle := windows.Handle(value)
	if err != nil || handle == 0 || handle == windows.InvalidHandle {
		return 0, os.ErrInvalid
	}
	defer windows.CloseHandle(handle)
	if err := windows.SetHandleInformation(handle, windows.HANDLE_FLAG_INHERIT, 0); err != nil {
		return 0, err
	}
	return newOwnerAccessContext(windows.Token(handle))
})

func newOwnerAccessContext(token windows.Token) (uintptr, error) {
	owner, err := windows.StringToSid(os.Getenv(helperOwnerSIDEnv))
	if err != nil {
		return 0, fmt.Errorf("invalid Helper owner SID: %w", err)
	}
	manager, err := authzManager()
	if err != nil {
		return 0, err
	}
	user, err := token.GetTokenUser()
	if err != nil {
		return 0, err
	}
	if !user.User.Sid.Equals(owner) {
		return 0, os.ErrPermission
	}
	var context, result uintptr
	// The zero LUID is passed by value and occupies two stack arguments on x86.
	if unsafe.Sizeof(uintptr(0)) == 4 {
		result, _, err = authzInitializeContext.Call(0, uintptr(token), manager, 0, 0, 0, 0, uintptr(unsafe.Pointer(&context)))
	} else {
		result, _, err = authzInitializeContext.Call(0, uintptr(token), manager, 0, 0, 0, uintptr(unsafe.Pointer(&context)))
	}
	if result == 0 {
		return 0, err
	}
	return context, nil
}

func freeOwnerAccessContext(context uintptr) {
	authzFreeContext.Call(context)
}

func (scope *confinedHome) checkAccess(handle windows.Handle, required uint32) error {
	descriptor, err := windows.GetSecurityInfo(handle, windows.SE_FILE_OBJECT,
		windows.OWNER_SECURITY_INFORMATION|windows.GROUP_SECURITY_INFORMATION|windows.DACL_SECURITY_INFORMATION)
	if err != nil {
		return err
	}
	request := struct {
		access       uint32
		principal    *windows.SID
		objectTypes  uintptr
		objectCount  uint32
		optionalArgs uintptr
	}{access: required}
	var granted, decision uint32
	reply := struct {
		count      uint32
		access     *uint32
		saclResult *uint32
		errors     *uint32
	}{count: 1, access: &granted, errors: &decision}
	result, _, err := authzCheck.Call(0, scope.authz, uintptr(unsafe.Pointer(&request)), 0,
		uintptr(unsafe.Pointer(descriptor)), 0, 0, uintptr(unsafe.Pointer(&reply)), 0)
	runtime.KeepAlive(scope)
	if result == 0 {
		return err
	}
	if decision != 0 {
		return windows.Errno(decision)
	}
	if granted&required != required {
		return os.ErrPermission
	}
	return nil
}

func readPrivilegedFile(path string) ([]byte, error) {
	scope := privilegedHome.Load()
	if scope == nil {
		return nil, errNotInitialized
	}
	clean, err := localPath(path)
	if err != nil {
		return nil, err
	}
	tree, err := openConfinedDirectory(filepath.Dir(clean), directoryAccess)
	if err != nil {
		return nil, err
	}
	defer tree.close()
	parent, err := finalConfinedPath(tree.handle())
	if err != nil {
		return nil, err
	}
	root := scope.home
	if parent != root && !strictlyBelow(parent, root) {
		tempTree, err := openConfinedDirectory(filepath.Join(scope.profile, "AppData", "Local", "Temp"), directoryAccess)
		if err != nil {
			return nil, fmt.Errorf("file is outside the Core home and owner Temp: %w", os.ErrPermission)
		}
		defer tempTree.close()
		root, err = finalConfinedPath(tempTree.handle())
		if err != nil {
			return nil, err
		}
		if !strictlyBelow(root, scope.profile) || parent != root && !strictlyBelow(parent, root) {
			return nil, fmt.Errorf("file is outside the Core home and owner Temp: %w", os.ErrPermission)
		}
	}
	handle, err := openConfinedChild(tree.handle(), filepath.Base(clean), windows.FILE_GENERIC_READ,
		windows.FILE_OPEN, windows.FILE_NON_DIRECTORY_FILE)
	if err != nil {
		return nil, err
	}
	file := os.NewFile(uintptr(handle), clean)
	defer file.Close()
	final, err := finalConfinedPath(handle)
	if err != nil {
		return nil, err
	}
	if !strictlyBelow(final, root) {
		return nil, os.ErrPermission
	}
	if err := scope.checkAccess(handle, windows.FILE_READ_DATA); err != nil {
		return nil, fmt.Errorf("file access for Helper owner: %w", err)
	}
	return io.ReadAll(file)
}

func validateConfigPath(path string, directory, writable bool) error {
	scope := privilegedHome.Load()
	if scope == nil || !isInit.Load() {
		return errNotInitialized
	}
	if path == "" {
		return os.ErrPermission
	}
	if !filepath.IsAbs(path) {
		if !filepath.IsLocal(path) {
			return os.ErrPermission
		}
		path = scope.home + `\` + path
	}
	clean, err := localPath(path)
	if err != nil {
		return err
	}
	relative, err := filepath.Rel(scope.home, clean)
	if err != nil || relative == "." || !filepath.IsLocal(relative) {
		return os.ErrPermission
	}
	parts := strings.Split(relative, `\`)
	root := clean
	for range parts {
		root = filepath.Dir(root)
	}
	tree, err := openConfinedDirectory(root, directoryAccess|windows.READ_CONTROL)
	if err != nil {
		return err
	}
	defer func() { tree.close() }()
	final, err := finalConfinedPath(tree.handle())
	if err != nil {
		return err
	}
	if final != scope.home {
		return os.ErrPermission
	}
	for i, part := range parts {
		parent := tree.handle()
		if err := scope.checkAccess(parent, windows.FILE_TRAVERSE); err != nil {
			return err
		}
		last := i == len(parts)-1
		options := uint32(windows.FILE_DIRECTORY_FILE)
		openAccess := uint32(directoryAccess | windows.READ_CONTROL)
		if last && !directory {
			options = windows.FILE_NON_DIRECTORY_FILE
			openAccess = windows.FILE_READ_ATTRIBUTES | windows.READ_CONTROL
		}
		child, err := openConfinedChild(parent, part, openAccess, windows.FILE_OPEN, options)
		if errors.Is(err, os.ErrNotExist) {
			if !writable {
				return nil
			}
			if last && !directory {
				return scope.checkAccess(parent, windows.FILE_WRITE_DATA)
			}
			return scope.checkAccess(parent, windows.FILE_APPEND_DATA)
		}
		if err != nil {
			return err
		}
		tree = append(tree, child)
		if !last {
			continue
		}
		access := uint32(windows.FILE_READ_DATA)
		if directory {
			access |= windows.FILE_TRAVERSE
		}
		if writable {
			access |= windows.FILE_WRITE_DATA
			if directory {
				access |= windows.FILE_APPEND_DATA
			} else if err := scope.checkAccess(parent, windows.FILE_WRITE_DATA); err != nil {
				return err
			}
		}
		return scope.checkAccess(child, access)
	}
	return os.ErrPermission
}

func openConfinedWriteDirectory(path string, create bool) (files directoryHandles, err error) {
	scope := privilegedHome.Load()
	if scope == nil {
		return nil, errNotInitialized
	}
	path, err = localPath(path)
	if err != nil {
		return nil, err
	}
	if path != scope.home && !strictlyBelow(path, scope.home) {
		return nil, os.ErrPermission
	}
	const access = directoryAccess | windows.READ_CONTROL | windows.FILE_LIST_DIRECTORY
	tree, err := openConfinedDirectory(scope.home, access)
	if err != nil {
		return nil, err
	}
	defer func() {
		if err != nil {
			tree.close()
		}
	}()
	final, err := finalConfinedPath(tree.handle())
	if err != nil {
		return nil, err
	}
	if final != scope.home {
		return nil, os.ErrPermission
	}
	if err := scope.checkAccess(tree.handle(), ownerHomeAccess); err != nil {
		return nil, err
	}
	if path == scope.home {
		return tree, nil
	}
	disposition := uint32(windows.FILE_OPEN)
	if create {
		disposition = windows.FILE_OPEN_IF
	}
	for part := range strings.SplitSeq(path[len(scope.home)+1:], `\`) {
		handle, err := openConfinedChild(tree.handle(), part, access, disposition, windows.FILE_DIRECTORY_FILE)
		if err != nil {
			return nil, err
		}
		tree = append(tree, handle)
		if err := scope.checkAccess(handle, ownerHomeAccess); err != nil {
			return nil, err
		}
	}
	return tree, nil
}

func ensureConfinedDirectory(path string) error {
	tree, err := openConfinedWriteDirectory(path, true)
	if err == nil {
		tree.close()
	}
	return err
}

func writeConfinedTemp(dir, pattern, destination string, write confinedWrite) (string, error) {
	tree, err := openConfinedWriteDirectory(dir, false)
	if err != nil {
		return "", err
	}
	defer tree.close()
	parent := tree.handle()
	if destination != "" {
		if !validPathComponent(destination) {
			return "", os.ErrPermission
		}
		existing, err := openConfinedChild(parent, destination, windows.READ_CONTROL|windows.FILE_READ_ATTRIBUTES,
			windows.FILE_OPEN, windows.FILE_NON_DIRECTORY_FILE)
		if err == nil {
			err = privilegedHome.Load().checkAccess(existing, windows.DELETE)
			_ = windows.CloseHandle(existing)
		}
		if err != nil && !errors.Is(err, os.ErrNotExist) {
			return "", err
		}
	}
	var random [16]byte
	rand.Read(random[:])
	name := strings.Replace(pattern, "*", hex.EncodeToString(random[:]), 1)
	handle, err := openConfinedChild(parent, name, windows.GENERIC_WRITE|windows.DELETE|windows.FILE_READ_ATTRIBUTES,
		windows.FILE_CREATE, windows.FILE_NON_DIRECTORY_FILE)
	if err != nil {
		return "", err
	}
	path := filepath.Join(dir, name)
	file := os.NewFile(uintptr(handle), path)
	err = write(file)
	if err == nil && destination != "" {
		err = renameConfinedFile(handle, parent, destination)
		path = filepath.Join(dir, destination)
	}
	if err != nil {
		_ = deleteConfinedHandle(handle)
	}
	if closeErr := file.Close(); err == nil {
		err = closeErr
	}
	return path, err
}

func renameConfinedFile(file, parent windows.Handle, name string) error {
	encoded, err := windows.UTF16FromString(name)
	if err != nil {
		return err
	}
	encoded = encoded[:len(encoded)-1]
	var info struct {
		replace uint32
		root    windows.Handle
		length  uint32
		name    [windows.MAX_PATH]uint16
	}
	if len(encoded) > len(info.name) {
		return windows.ERROR_FILENAME_EXCED_RANGE
	}
	info.replace = 1
	info.root = parent
	info.length = uint32(len(encoded) * 2)
	copy(info.name[:], encoded)
	var status windows.IO_STATUS_BLOCK
	return windows.NtSetInformationFile(file, &status, (*byte)(unsafe.Pointer(&info)),
		uint32(unsafe.Sizeof(info)), windows.FileRenameInformation)
}

func deleteConfinedHandle(handle windows.Handle) error {
	deleteFile := byte(1)
	return windows.SetFileInformationByHandle(handle, windows.FileDispositionInfo, &deleteFile, 1)
}

func confinedDirectoryNames(dir windows.Handle) ([]string, error) {
	var handle windows.Handle
	process := windows.CurrentProcess()
	if err := windows.DuplicateHandle(process, dir, process, &handle, 0, false, windows.DUPLICATE_SAME_ACCESS); err != nil {
		return nil, err
	}
	file := os.NewFile(uintptr(handle), "confined directory")
	defer file.Close()
	return file.Readdirnames(-1)
}

func clearConfinedDirectory(path string) {
	tree, err := openConfinedWriteDirectory(path, false)
	if err != nil {
		return
	}
	defer tree.close()
	names, err := confinedDirectoryNames(tree.handle())
	if err != nil {
		return
	}
	scope := privilegedHome.Load()
	for _, name := range names {
		_ = removeConfinedChild(tree.handle(), scope, name, false)
	}
}

func clearConfinedProvider(root, name string) error {
	tree, err := openConfinedWriteDirectory(filepath.Dir(root), false)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	defer tree.close()
	parent := tree.handle()
	handle, err := openConfinedChild(parent, filepath.Base(root), windows.DELETE|windows.READ_CONTROL|
		windows.FILE_READ_ATTRIBUTES|windows.FILE_LIST_DIRECTORY, windows.FILE_OPEN, windows.FILE_DIRECTORY_FILE)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	defer windows.CloseHandle(handle)
	scope := privilegedHome.Load()
	if err := scope.checkAccess(handle, ownerHomeAccess); err != nil {
		return err
	}
	if err := removeConfinedChild(handle, scope, name, true); err != nil {
		return err
	}
	if scope.checkAccess(handle, windows.DELETE) == nil {
		_ = deleteConfinedHandle(handle)
	}
	return nil
}

func removeConfinedChild(parent windows.Handle, scope *confinedHome, name string, recursive bool) error {
	options := uint32(windows.FILE_NON_DIRECTORY_FILE)
	if recursive {
		options = 0
	}
	handle, err := openConfinedChild(parent, name, windows.DELETE|windows.READ_CONTROL|
		windows.FILE_READ_ATTRIBUTES|windows.FILE_LIST_DIRECTORY, windows.FILE_OPEN, options)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	defer windows.CloseHandle(handle)
	if err := scope.checkAccess(handle, windows.DELETE); err != nil {
		return err
	}
	var info windows.ByHandleFileInformation
	if err := windows.GetFileInformationByHandle(handle, &info); err != nil {
		return err
	}
	if recursive && info.FileAttributes&windows.FILE_ATTRIBUTE_DIRECTORY != 0 {
		names, err := confinedDirectoryNames(handle)
		if err != nil {
			return err
		}
		for _, name := range names {
			if err := removeConfinedChild(handle, scope, name, true); err != nil {
				return err
			}
		}
	}
	return deleteConfinedHandle(handle)
}
