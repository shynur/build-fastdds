#!/usr/bin/env bash
# scripts/apply-generated-patches.bash - 给 fastddsgen 生成的 urpc2 客户端代码打上
# 仓库内的本地补丁 (见 patches/README.md).
#
# 由 scripts/gen-types.bash 在生成 processor.idl 的产物之后调用.  必须落在「生成之后」:
# CI 的 build 作业会把 generate 作业产出的 src/types/ 覆盖回检出目录, 手改生成文件会被
# 静默冲掉.
#
# 与 apply-patch.bash 的区别: 那里的补丁只为「用 clang 编译测试用例」开的后门, 打不上
# 可以放过; 这里的补丁是正确性修复, 打不上就「失败退出」-- 否则生成物会悄悄退回带
# 竞态的版本, 而 CI 仍然一片绿.
#
# 幂等: 补丁已应用 (反向 dry-run 成功) 时跳过, 便于本地反复跑 gen-types.bash.
source "$(dirname "${BASH_SOURCE[0]}")/lib.bash"

PATCH_DIR="${REPO_ROOT}/patches"
TARGET_DIR="${REPO_ROOT}/projects/urpc2"

# 按顺序施加: 后一个补丁的上下文建立在前一个之上.
PATCHES=(
    urpc2-client-pending-registration.patch
    urpc2-client-unmatched-reply-log.patch
)

for name in "${PATCHES[@]}"; do
    file="${PATCH_DIR}/${name}"
    [ -f "${file}" ] || { echo "缺少补丁 ${file}" >&2; exit 1; }

    # --fuzz=0: 上下文必须逐字匹配.  默认的 fuzz 会容忍生成器输出的轻微漂移, 对正确性
    # 补丁来说太宽松 -- 生成物一旦变了, 应当让人来看一眼, 而不是让补丁"差不多"打上.
    if patch -p1 --forward --fuzz=0 --dry-run --directory="${TARGET_DIR}" < "${file}" >/dev/null 2>&1; then
        echo ">> applying ${name} to projects/urpc2/src/types/processorClient.cxx"
        patch -p1 --forward --fuzz=0 --directory="${TARGET_DIR}" < "${file}" >/dev/null
    elif patch -p1 --reverse --fuzz=0 --dry-run --directory="${TARGET_DIR}" < "${file}" >/dev/null 2>&1; then
        echo ">> ${name} 已应用, 跳过"
    else
        echo ">> 错误: ${name} 无法应用到 ${TARGET_DIR} (fastddsgen 输出可能变了)." >&2
        echo ">> 拒绝继续, 以免生成的 urpc2 客户端静默丢掉该修复; 请核对补丁与生成器版本." >&2
        exit 1
    fi
done

echo ">> 生成代码补丁已就绪"
