# CI

`build.yaml` 经 GitHub Actions: 先生成测试类型代码, 再为 **x64** 与 **arm64** 各构建一次,
跑通 DDS 与 RPC 测试后, 把安装目录打包成 `install-<arch>.tar.gz` 发布为 release.

## 作业

1. **meta**: `checkout` (含子模块), `git describe` 从 submodule 动态取出 Fast DDS 版本号,
   生成 release tag `<版本号>+<北京时间 yyyymmddHHMM>`.
2. **generate** (架构无关, 只跑一次, `ubuntu-latest`): `checkout` (`submodules: true`) →
   `setup-java` (JDK 11) → `scripts/build-fastddsgen.bash` 按 `Fast-DDS/fastdds.repos` 固定的版本
   构建 `fastddsgen` → `scripts/gen-types.bash` 由各 IDL 生成 `tests/*/src/types/` 与
   `projects/urpc2/src/types/` 下的类型/RPC 代码, 并对 urpc2 生成客户端施加
   `source/patches/urpc2-client-*.patch` (打不上则失败) → 打包成 `generated-types.tar.gz` 上传为 artifact.  (`fastddsgen` 是 Java 工具, 刻意与
   只装 `g++`/clang 的 build 容器分离.)
3. **build** (x64 / arm64 各一, `needs: [meta, generate]`, 分别跑在 `ubuntu-latest` 与
   `ubuntu-24.04-arm` runner 上):
   1. `checkout` (含子模块).
   2. 下载并解包 `generated-types.tar.gz`, 把生成物还原到 `source/tests/*/src/types/` 和
      `source/projects/urpc2/src/types/`.
   3. 依 `source/config.ini` 的 `Ubuntu-<arch>` 起 `ubuntu:<VER>` 容器, 挂载 `source/`, 运行
      `scripts/ci-build.bash`: 装工具链 → 按需打补丁 → 用 `g++` 编译三件套到 `install-<arch>/`
      → 校验 `libstdc++` 一致性 → 用 clang 编译并运行 DDS / RPC 测试 (容器内不生成代码, 已就位).
   4. 打包 `install-<arch>.tar.gz` 并上传为 artifact.
4. **release** (仅 `push`): 下载两份 `install-*` artifact, 以上面的 tag 建 release, 附件为两个 `.tar.gz`.

## 触发条件

- `push` 事件仅在 `source/**` 有改动时才跑, 且排除 `*.md` (见 workflow 的
  `on.push.paths`); 纯文档 / README 改动不构建.
- 也可在 Actions 页面用 `workflow_dispatch` 手动触发.
