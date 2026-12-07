# feat/sky-ui-flutter 的 Windows 编译说明

本文供办公室的 Codex 在 Windows x64 上编译本分支使用。先读取当地工作区的 AGENTS.md 和本仓库的 AGENTS.md，保留已有本地修改。

## 源码与子模块

主仓为 https://github.com/ZhuoMneg/FlClash.git，分支为 `feat/sky-ui-flutter`。本轮源码修复提交为 `9de2a194733a71cd569efd2c79b5fd9db0f1c024`，后续编译说明通过普通提交追加。

| 目录 | 来源及用途 |
| --- | --- |
| 主仓 | Flutter、Android、Rust、Helper、打包脚本与测试 |
| `core/Clash.Meta` | `ZhuoMneg/Clash.Meta`，包含 Go Core 修复 |
| `plugins/prism_ui` | `chen08209/prism_ui`，现有 UI 库 |

Core 修复提交为 `ea40b9daca17eb22b1dc848be16c26422da42b80`。主仓的 gitlink 固定了配套子模块提交，按主仓记录检出即可。子模块处于 detached HEAD 是正常状态。分别使用上游最新分支或旧 Core 二进制，会丢失本轮修复。

首次获取源码时，在选好的 E 盘源码父目录运行下面的 PowerShell 命令。URL 重写只作用于该次 Git 命令，便于通过 HTTPS 拉取仍使用 SSH 地址的公共 UI 子模块。

```powershell
git -c core.longpaths=true -c 'url.https://github.com/.insteadOf=git@github.com:' clone --branch feat/sky-ui-flutter --recurse-submodules https://github.com/ZhuoMneg/FlClash.git
if ($LASTEXITCODE) { throw '源码或子模块克隆失败' }
Set-Location FlClash
git config core.longpaths true
```

已有本 fork 的工作副本时，先核对 origin 和本地修改，再更新。若有需要保留的改动，另建检出目录进行编译。

```powershell
git remote get-url origin
git status --short --branch
git fetch origin feat/sky-ui-flutter
if ($LASTEXITCODE) { throw 'fetch 失败' }
git switch feat/sky-ui-flutter
if ($LASTEXITCODE) { throw '切换分支失败' }
git pull --ff-only origin feat/sky-ui-flutter
if ($LASTEXITCODE) { throw '需要先处理本地历史或修改' }
git submodule sync --recursive
if ($LASTEXITCODE) { throw '子模块地址同步失败' }
git -c 'url.https://github.com/.insteadOf=git@github.com:' submodule update --init --recursive
if ($LASTEXITCODE) { throw '子模块检出失败' }
git rev-parse HEAD
git ls-tree HEAD core/Clash.Meta plugins/prism_ui
git submodule status --recursive
```

以 `git ls-tree` 中的 SHA 与实际子模块 HEAD 对照。`git submodule status` 前的空格表示匹配，`-` 表示未初始化，`+` 表示与主仓记录不一致，`U` 表示冲突。

## 工具链与环境

优先复用办公室已有工具，新增工具放在 E 盘，集中目录为 `E:CCCCC`。缓存和当前进程的 TEMP、TMP 按工作区约定放在 `E:BuildCache`。在每个执行构建、测试或安装依赖的 PowerShell 进程中，先加载办公室已有的构建与缓存环境脚本。若随后加载 Visual Studio 开发环境，再加载一次缓存脚本。

| 工具 | 本分支采用的配置 |
| --- | --- |
| Flutter | 正式构建按 Windows CI 使用 3.50.1，Dart 使用该 Flutter 自带版本 |
| Go | Windows CI 使用 1.27.1，源码 go.mod 要求 1.27.0 或更高 |
| Rust | rustup stable，Windows x64 使用 `x86_64-pc-windows-msvc` |
| Visual Studio 2022 / Build Tools | Desktop development with C++、MSVC、Windows SDK 和 C++ CMake 工具 |
| Git for Windows | 支持子模块，Git shell 也用于部分 Windows 测试 |
| Inno Setup 6.3 或更新版本 | 生成安装版 EXE，`ISCC.exe` 所在目录加入 PATH 或设置 `INNO_SETUP_PATH` |

Core 正式构建由 hook 设置 `CGO_ENABLED=0`。Go 的 race 测试另需支持 CGO 的 C 编译器。打包入口使用 Dart 实现，Windows 安装包通过 Inno Setup 生成。

加载环境后核对实际命令来源和版本，避免 PATH 中旧 Flutter 或其他 Dart 抢先。Git、Flutter 和 Cargo 也须能被子进程从 PATH 找到；PowerShell 中单独定义的别名不能替代它们。

```powershell
Get-Command flutter, dart, go, cargo, rustc, git
where.exe git
where.exe flutter
where.exe cargo
flutter --version
dart --version
go version
cargo --version
rustc --version
rustup target list --installed
flutter doctor -v
```

## 获取依赖与 CA 证书包

以下命令在主仓根目录执行。`flutter pub get` 若报告符号链接权限错误，需要使用具备相应权限的 Windows 会话完成插件链接，然后重试。构建依赖需要从 pub、Go modules 和 Cargo registry 下载。

```powershell
flutter pub get
if ($LASTEXITCODE) { throw 'Flutter 依赖解析失败' }
```

Core 仓库中的 CA 文件是空占位文件。正式编译前按 `.github/workflows/flclash-windows.yml` 的固定地址下载并核对 SHA-256。此操作填充构建输入文件，子模块工作区因此会显示该文件有修改。

```powershell
$caFile = 'core/Clash.Meta/component/ca/ca-certificates.crt'
Invoke-WebRequest -Uri 'https://curl.se/ca/cacert-2026-09-25.pem' -OutFile $caFile -ErrorAction Stop
$caSha = (Get-FileHash -LiteralPath $caFile -Algorithm SHA256).Hash.ToLowerInvariant()
if ($caSha -ne 'a41b5d356aea97a529fe27e0f7316d2f9d946d75927476cf9cf1b90637d00505') {
    throw 'CA 证书包校验失败'
}
```

正式打包时，`pubspec.yaml` 中两项 hook 均须为 true。测试中临时关闭过 hook 的工作副本，要先恢复后再打包。

```yaml
hooks:
  user_defines:
    setup:
      build_assets: true
    rust_api:
      build_assets: true
```

setup hook 会编译 Core，再将其 SHA-256 用于 Helper 构建，生成 `libclash/windows/FlClashCore.exe`、`FlClashHelperService.exe` 和 `manifest.json`。rust_api hook 负责 Flutter 所用的 Rust 库。它们在打包过程中自动执行。

## 编译安装版和便携版

下面的命令与本分支 Windows CI 的打包方式一致。使用直接执行 `dart tool/package.dart` 的形式，先打印计划，再执行构建。

```powershell
$version = ((Select-String -LiteralPath pubspec.yaml -Pattern '^version:\s+([^+]+)').Matches[0].Groups[1].Value).Trim()
dart tool/package.dart windows --env stable --tag "v$version" --targets exe,zip --dry-run
if ($LASTEXITCODE) { throw '打包计划检查失败' }
dart tool/package.dart windows --env stable --tag "v$version" --targets exe,zip
if ($LASTEXITCODE) { throw 'Windows 编译或打包失败' }
Get-ChildItem dist
```

该流程构建正常发布版本。完整应用目录位于 `build/windows/x64/runner/Release/`，安装版 EXE、便携 ZIP、发布 manifest 和 SHA256SUMS 位于 `dist/`。版本号来自 `pubspec.yaml`，包名中的 amd64 对应 Windows x64。

Codex 在本任务中只编译和核验产物，安装和正式启动由用户执行。保持正在运行的客户端、Core、Helper、系统代理和网络设置。UI 预览属于单独任务，按仓库 AGENTS.md 的 SAFE_MODE 规则执行。

## 核验与交接

核对 Core 的 manifest 与实际二进制一致，再逐项校验发布 manifest 中的包。

```powershell
$coreManifest = Get-Content libclash/windows/manifest.json -Raw | ConvertFrom-Json
$coreSha = (Get-FileHash libclash/windows/FlClashCore.exe -Algorithm SHA256).Hash.ToLowerInvariant()
if ($coreSha -ne $coreManifest.coreSha256) { throw 'Core manifest 不匹配' }

$release = Get-Content dist/manifest.json -Raw | ConvertFrom-Json
foreach ($artifact in $release.artifacts) {
    $file = Join-Path dist $artifact.name
    $sha = (Get-FileHash -LiteralPath $file -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
    if ($sha -ne $artifact.sha256) { throw "安装包校验失败 $file" }
}
git rev-parse HEAD
git -C core/Clash.Meta rev-parse HEAD
git -C plugins/prism_ui rev-parse HEAD
```

交接时报告主仓与两个子模块的 SHA、实际工具链版本、构建命令、EXE/ZIP 的绝对路径、大小和 SHA-256，以及尚未执行的平台验证。保留完整 Release 目录作为本次构建的对应输出。

前轮 Windows Flutter 全量为 5693 通过、13 项原有条件跳过、0 失败，静态分析无问题，LinkReceiver 另有 150 次立即关闭回归通过。本机测试使用 Flutter 3.50.0，正式编译按上述 CI 的 3.50.1 执行。安装包编译和系统集成应记录办公室的实际结果。需要重跑测试时使用 `flutter test` 或仓库 `dart tool/test.dart -- --reporter expanded --concurrency=4`，测试 hook 配置见 `.agents/commands.md`。

## 给办公室 Codex 的任务文本

> 请先读 AGENTS.md 和 WINDOWS_BUILD.md，从 ZhuoMneg/FlClash 的 feat/sky-ui-flutter 分支获取最新源码，保留本地修改并同步主仓记录的子模块。在 E 盘工具链和缓存环境中，按文档下载并校验 CA，编译 Windows x64 安装版 EXE 和便携 ZIP，核验 Core manifest 与安装包 SHA-256。只编译和核验，保持正在运行的客户端与系统网络设置，安装和正式启动留给我。最后报告源码 SHA、工具链、产物位置和校验值。
