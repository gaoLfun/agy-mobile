# 保证在运行时守护进程 cgroup 内派生的所有 bash -c 子 shell
# 均把防自杀护栏目录置顶于 PATH，避免被子进程改写 PATH 顺序。
_AGY_GUARD_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_AGY_RUNTIME_UNIT="${AGY_RUNTIME_UNIT:-agy-acp-runtime}"
_AGY_RUNTIME_UNIT_FULL="${_AGY_RUNTIME_UNIT%.service}.service"

if [ -d "$_AGY_GUARD_DIR" ] && [ -r /proc/self/cgroup ] && grep -Fq "$_AGY_RUNTIME_UNIT_FULL" /proc/self/cgroup; then
  case ":$PATH:" in
    *":$_AGY_GUARD_DIR:"*) ;;
    *) export PATH="$_AGY_GUARD_DIR:$PATH" ;;
  esac
fi
