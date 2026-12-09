//go:build windows

package core

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/netip"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"

	"github.com/metacubex/mihomo/constant"
	"golang.org/x/sys/windows"
)

func testHelperOwnerSID(t *testing.T) string {
	t.Helper()
	user, err := windows.GetCurrentProcessToken().GetTokenUser()
	if err != nil {
		t.Fatal(err)
	}
	return user.User.Sid.String()
}

func pathGuardACL(t *testing.T, path, entries string) {
	t.Helper()
	sd, err := windows.SecurityDescriptorFromString("D:P" + entries)
	if err != nil {
		t.Fatal(err)
	}
	acl, _, err := sd.DACL()
	if err != nil {
		t.Fatal(err)
	}
	if err := windows.SetNamedSecurityInfo(path, windows.SE_FILE_OBJECT,
		windows.DACL_SECURITY_INFORMATION|windows.PROTECTED_DACL_SECURITY_INFORMATION,
		nil, nil, acl, nil); err != nil {
		t.Fatal(err)
	}
}

func pathGuardFixture(t *testing.T) (profile, home, temp string) {
	t.Helper()
	profile = t.TempDir()
	owner := testHelperOwnerSID(t)
	pathGuardACL(t, profile, "(A;OICI;FA;;;"+owner+")")
	home = filepath.Join(profile, "FlClash")
	temp = filepath.Join(profile, "AppData", "Local", "Temp")
	for _, directory := range []string{home, temp} {
		if err := os.MkdirAll(directory, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	previousHome, previousVersion := constant.Path.HomeDir(), sdkVersion.Load()
	previousInit, previousGuard := isInit.Load(), privilegedHome.Load()
	t.Cleanup(func() {
		constant.SetHomeDir(previousHome)
		sdkVersion.Store(previousVersion)
		isInit.Store(previousInit)
		privilegedHome.Store(previousGuard)
	})
	t.Setenv(helperOwnerSIDEnv, owner)
	t.Setenv(helperUserProfileEnv, profile)
	isInit.Store(false)
	return profile, home, temp
}

func writePathGuardFixture(t *testing.T, path string) string {
	t.Helper()
	if err := os.WriteFile(path, []byte("fixture"), 0o600); err != nil {
		t.Fatal(err)
	}
	return path
}

func TestHelperPathGuardReadAndInit(t *testing.T) {
	profile, home, temp := pathGuardFixture(t)
	homeFile := writePathGuardFixture(t, filepath.Join(home, "profile.yaml"))
	tempFile := writePathGuardFixture(t, filepath.Join(temp, "import.yaml"))
	if _, err := readConfinedFile(homeFile); !errors.Is(err, errNotInitialized) {
		t.Fatalf("read before init error = %v", err)
	}
	for _, path := range []string{"", "relative", profile, t.TempDir(),
		`\\server\share\Home`, `\\?\` + home, home + `\..\FlClash`} {
		if err := handleInit(&InitParams{HomeDir: path}); err == nil || handleInitialized() {
			t.Fatalf("init accepted %q or changed state: %v", path, err)
		}
	}
	t.Setenv(helperUserProfileEnv, "")
	if err := handleInit(&InitParams{HomeDir: home}); err == nil {
		t.Fatal("init accepted an empty Helper profile")
	}
	t.Setenv(helperUserProfileEnv, profile)
	if err := handleInit(&InitParams{HomeDir: home}); err != nil {
		t.Fatal(err)
	}
	if err := handleInit(&InitParams{HomeDir: profile}); err == nil {
		t.Fatal("re-init accepted the profile root")
	}
	for _, path := range []string{homeFile, tempFile} {
		if data, err := readConfinedFile(path); err != nil || string(data) != "fixture" {
			t.Fatalf("read %q = %q, %v", path, data, err)
		}
	}
	for _, path := range []string{`C:\Windows\System32\not-a-profile.yaml`,
		writePathGuardFixture(t, filepath.Join(profile, "outside.yaml")),
		home + `\..\FlClash\profile.yaml`, homeFile + `:alternate`, `\\?\` + homeFile} {
		if _, err := readConfinedFile(path); err == nil {
			t.Errorf("read accepted %q", path)
		}
	}
}

func TestHelperPathGuardEffectiveOwnerAccess(t *testing.T) {
	_, home, _ := pathGuardFixture(t)
	var inherited windows.Handle
	process := windows.CurrentProcess()
	var token windows.Token
	if err := windows.OpenProcessToken(process, windows.TOKEN_QUERY, &token); err != nil {
		t.Fatal(err)
	}
	defer token.Close()
	if err := windows.DuplicateHandle(process, windows.Handle(token), process, &inherited, windows.TOKEN_QUERY, true, 0); err != nil {
		t.Fatal(err)
	}
	t.Setenv(helperTokenEnv, strconv.FormatUint(uint64(inherited), 10))
	if err := handleInit(&InitParams{HomeDir: home}); err != nil {
		t.Fatal(err)
	}
	if _, err := windows.Token(inherited).GetTokenUser(); !errors.Is(err, windows.ERROR_INVALID_HANDLE) {
		t.Fatalf("inherited owner token is still open: %v", err)
	}
	if err := handleInit(&InitParams{HomeDir: home}); err != nil {
		t.Fatalf("init did not reuse the owner authorization context: %v", err)
	}
	owner := testHelperOwnerSID(t)
	type accessTest struct {
		name    string
		acl     string
		allowed bool
	}
	tests := []accessTest{
		{"group-only", "(A;;FR;;;AU)", true},
		{"builtin-users-only", "(A;;FR;;;BU)", true},
		{"unrelated-deny", "(D;;FR;;;S-1-5-21-100-200-300-400)(A;;FR;;;" + owner + ")", true},
		{"system-only", "(A;;FA;;;SY)", false},
		{"owner-deny", "(D;;0x1;;;" + owner + ")(A;;FR;;;AU)", false},
	}
	admins, err := windows.CreateWellKnownSid(windows.WinBuiltinAdministratorsSid)
	if err != nil {
		t.Fatal(err)
	}
	if member, err := windows.Token(0).IsMember(admins); err != nil {
		t.Fatal(err)
	} else if !member {
		tests = append(tests, accessTest{"administrators-only", "(A;;FA;;;SY)(A;;FA;;;BA)", false})
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			file := writePathGuardFixture(t, filepath.Join(home, test.name+".yaml"))
			name, err := windows.UTF16PtrFromString(file)
			if err != nil {
				t.Fatal(err)
			}
			handle, err := windows.CreateFile(name, windows.READ_CONTROL, confinedShare, nil, windows.OPEN_EXISTING,
				windows.FILE_FLAG_OPEN_REPARSE_POINT, 0)
			if err != nil {
				t.Fatal(err)
			}
			defer windows.CloseHandle(handle)
			pathGuardACL(t, file, test.acl)
			t.Cleanup(func() { pathGuardACL(t, file, "(A;;FA;;;"+owner+")") })
			err = privilegedHome.Load().checkAccess(handle, windows.FILE_READ_DATA)
			if test.allowed && err != nil || !test.allowed && !errors.Is(err, os.ErrPermission) {
				t.Fatalf("Authz file read check: %v", err)
			}
			if test.name == "builtin-users-only" {
				if err := validateConfigPath(file, false, false); err != nil {
					t.Fatalf("preflight rejected a BUILTIN\\Users grant: %v", err)
				}
			}
			if data, err := readConfinedFile(file); test.allowed && (err != nil || string(data) != "fixture") ||
				!test.allowed && !errors.Is(err, os.ErrPermission) {
				t.Fatalf("confined read: %q, %v", data, err)
			}
		})
	}
}

func TestHelperRejectsOutboundTLSFileOutsideHome(t *testing.T) {
	profile, home, _ := pathGuardFixture(t)
	if err := handleInit(&InitParams{HomeDir: home}); err != nil {
		t.Fatal(err)
	}
	outside := writePathGuardFixture(t, filepath.Join(profile, "outside.pem"))
	inside := writePathGuardFixture(t, filepath.Join(home, "client.pem"))
	for _, kind := range []string{"hysteria2", "tuic"} {
		proxies := []map[string]any{{"type": kind, "name": "test", "certificate": outside}}
		if err := validateConfigProxyPaths(proxies); !errors.Is(err, os.ErrPermission) {
			t.Fatalf("%s config preflight: %v", kind, err)
		}
		issues := handleValidateProxies(ProxiesParams{Proxies: proxies})
		if len(issues) != 1 || issues[0].Index != 0 || !strings.Contains(issues[0].Message, ".certificate") {
			t.Fatalf("%s proxy validation did not reject the path before parsing: %+v", kind, issues)
		}
		proxies[0]["certificate"] = filepath.Base(inside)
		if err := validateConfigProxyPaths(proxies); err != nil {
			t.Fatalf("%s preflight rejected local TLS file: %v", kind, err)
		}
	}
}

func TestHelperConfigProviderPaths(t *testing.T) {
	profile, home, _ := pathGuardFixture(t)
	if err := handleInit(&InitParams{HomeDir: home}); err != nil {
		t.Fatal(err)
	}
	outside := writePathGuardFixture(t, filepath.Join(profile, "outside.yaml"))
	valid := writePathGuardFixture(t, filepath.Join(home, "inside.yaml"))
	junction := filepath.Join(home, "linked")
	if output, err := exec.Command("cmd.exe", "/d", "/c", "mklink", "/J", junction, profile).CombinedOutput(); err != nil {
		t.Fatalf("create test junction: %v %s", err, output)
	}
	link := filepath.Join(home, "linked.yaml")
	if err := os.Symlink(outside, link); err != nil {
		t.Logf("file symlink unavailable: %v", err)
		link = ""
	}
	for _, section := range []string{"proxy-providers", "rule-providers"} {
		for _, test := range []struct {
			name, kind, path string
			allowed          bool
		}{
			{"local", "file", filepath.Base(valid), true},
			{"relative dot", "file", `.\` + filepath.Base(valid), true},
			{"missing cache", "http", `new\nested\cache.yaml`, true},
			{"outside", "file", outside, false},
			{"traversal", "file", `..\outside.yaml`, false},
			{"junction", "file", filepath.Join("linked", "outside.yaml"), false},
			{"junction missing cache", "http", filepath.Join("linked", "missing", "cache.yaml"), false},
			{"symlink", "file", link, false},
		} {
			if test.path == "" {
				continue
			}
			t.Run(section+"/"+test.name, func(t *testing.T) {
				path, err := json.Marshal(test.path)
				if err != nil {
					t.Fatal(err)
				}
				document := fmt.Sprintf("%s:\n  guarded:\n    type: %s\n    Path: %s\n    behavior: domain\n    url: https://example.invalid/provider\n", section, test.kind, path)
				err = validateEffectiveConfig(document, nil)
				if test.allowed && err != nil || !test.allowed && err == nil {
					t.Fatalf("validate %q: %v", test.path, err)
				}
			})
		}
	}
}

func TestHelperPathGuardRejectsReparsePoints(t *testing.T) {
	profile, home, _ := pathGuardFixture(t)
	outside := filepath.Join(profile, "Outside")
	if err := os.Mkdir(outside, 0o755); err != nil {
		t.Fatal(err)
	}
	file := writePathGuardFixture(t, filepath.Join(outside, "sentinel.json"))
	if err := handleInit(&InitParams{HomeDir: home}); err != nil {
		t.Fatal(err)
	}
	junction := filepath.Join(home, spilledResponseDirName)
	if output, err := exec.Command("cmd.exe", "/d", "/c", "mklink", "/J", junction, outside).CombinedOutput(); err != nil {
		t.Fatalf("create test junction: %v %s", err, output)
	}
	if err := handleInit(&InitParams{HomeDir: junction}); err == nil {
		t.Fatal("init accepted a junction")
	}
	if _, err := readConfinedFile(filepath.Join(junction, filepath.Base(file))); err == nil {
		t.Fatal("read followed a junction")
	}
	clearSpilledResponses()
	if _, err := writeSpilledResponse([]byte("response")); err == nil {
		t.Fatal("response write followed a junction")
	}
	if data, err := os.ReadFile(file); err != nil || string(data) != "fixture" {
		t.Fatalf("file beyond junction changed: %q, %v", data, err)
	}
	t.Run("file symlink", func(t *testing.T) {
		link := filepath.Join(home, "link.yaml")
		if err := os.Symlink(file, link); err != nil {
			t.Skipf("file symlink unavailable: %v", err)
		}
		if _, err := readConfinedFile(link); err == nil {
			t.Fatal("read followed a file symlink")
		}
	})
}

func TestHelperPathGuardWritesAndClearsConfinedFiles(t *testing.T) {
	_, home, _ := pathGuardFixture(t)
	if err := handleInit(&InitParams{HomeDir: home}); err != nil {
		t.Fatal(err)
	}
	path, err := writeSpilledResponse([]byte("response"))
	if err != nil {
		t.Fatal(err)
	}
	if data, err := readConfinedFile(path); err != nil || string(data) != "response" {
		t.Fatalf("spilled response = %q, %v", data, err)
	}
	clearSpilledResponses()
	if _, err := os.Stat(path); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("response was not removed: %v", err)
	}
	rules := filepath.Join(constant.Path.HomeDir(), "providers", "rules", "rules.yaml")
	for _, document := range []string{"old", "new"} {
		if err := writeRuleSetFile(rules, []byte(document)); err != nil {
			t.Fatal(err)
		}
		if data, err := readConfinedFile(rules); err != nil || string(data) != document {
			t.Fatalf("rules = %q, %v", data, err)
		}
	}
	session := &networkTunnelSession{}
	endpoint := netip.MustParseAddrPort("192.0.2.1:443")
	session.saveCache(endpoint)
	session.loadCache()
	if session.home != endpoint {
		t.Fatalf("cached endpoint = %v", session.home)
	}
	providerDir := filepath.Join(constant.Path.HomeDir(), "profiles", "providers", "42")
	if err := os.MkdirAll(providerDir, 0o755); err != nil {
		t.Fatal(err)
	}
	writePathGuardFixture(t, filepath.Join(providerDir, "provider.yaml"))
	if err := handleClearEffect(ClearEffectParams{ProfileID: 42}); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(providerDir); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("provider directory was not removed: %v", err)
	}
}

func TestDirectWindowsCoreReadsBeforeInit(t *testing.T) {
	t.Setenv(helperOwnerSIDEnv, "")
	file := writePathGuardFixture(t, filepath.Join(t.TempDir(), "profile.yaml"))
	if data, err := readConfinedFile(file); err != nil || string(data) != "fixture" {
		t.Fatalf("direct Core read = %q, %v", data, err)
	}
}
