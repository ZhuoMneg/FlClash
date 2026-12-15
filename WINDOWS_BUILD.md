# main 的 Windows x64 构建说明

## 源码和工具链

在本分支的独立检出目录执行。使用当前提交锁定的 Concord 和 Prism UI。0.9.6 由 Concord 处理 WireGuard，目录发现和 UDP 转发随 Rust 插件一起构建。保留仓库已经提交的应用图标和托盘图标，打包无需运行上游的图标生成器。

按 `.github/workflows/flclash-windows.yml` 准备 Flutter 3.50.2、Go 1.27.3、Rust 1.100.0 MSVC、Visual Studio 2022 C++ 桌面工具和 Windows SDK、NASM、LLVM 及 Inno Setup 6.3 或更新的 6.x。将 NASM 加入 PATH，LIBCLANG_PATH 指向包含 libclang.dll 的目录，INNO_SETUP_PATH 指向 ISCC.exe 所在目录。

```powershell
git.exe status --short --branch
git.exe -c core.longpaths=true -c 'url.https://github.com/.insteadOf=git@github.com:' submodule update --init --recursive
if ($LASTEXITCODE) { throw '子模块检出失败' }
git.exe submodule status --recursive
flutter.bat pub get
if ($LASTEXITCODE) { throw '依赖解析失败' }
dart.bat analyze lib test tool
if ($LASTEXITCODE) { throw '静态检查失败' }
```

## 发布构建

确认子模块与主仓记录一致，`pubspec.yaml` 中 `setup` 和 `rust_api` 的 `build_assets` 都为 `true`。测试时可以临时关闭前者以跳过内核构建。正式构建前必须恢复。以下命令使用与 Windows 工作流一致的证书包和校验值，后续升级时一并核对。

```powershell
$bundle = 'concord/assets/ca-certificates.crt'
curl.exe -fsSL -o $bundle 'https://curl.se/ca/cacert-2026-09-25.pem'
if ($LASTEXITCODE) { throw '证书包下载失败' }
if ((Get-FileHash -LiteralPath $bundle -Algorithm SHA256).Hash -ne 'a41b5d356aea97a529fe27e0f7316d2f9d946d75927476cf9cf1b90637d00505') { throw '证书包校验失败' }
$version = (Select-String '^version: ([^+]+)' pubspec.yaml).Matches.Groups[1].Value
dart.bat tool/package.dart windows --env stable --tag "v$version" --targets exe,zip
if ($LASTEXITCODE) { throw 'Windows 打包失败' }
Get-ChildItem -LiteralPath dist -File | Get-FileHash -Algorithm SHA256
```

安装版和便携版分别为 EXE 和 ZIP。两套界面沿用相同应用标识和默认服务，分别在独立目录构建和保存，避免覆盖。核对产物时无需安装或启动，真实联网验证需另行安排。
