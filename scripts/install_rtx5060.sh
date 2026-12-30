#!/usr/bin/env bash
# UniVTAC isaac51 • Ubuntu 22.04 x86_64 • RTX 5060 (sm_120)
# Run with Bash. No sudo, driver installation, system CUDA, or kernel changes.
set -Eeuo pipefail
die() { printf '错误：%s\n' "$*" >&2; exit 1; }
usage() {
    cat <<'HELP'
用法：bash install_rtx5060.sh [选项]
  无参数     安装 UniVTAC 仿真、触觉和运动规划依赖，运行 GPU 自检
  --plan     只检查主机和仓库，显示安装方案
  --solve    仅模拟求解 Conda 工具链（会访问 conda-forge 并缓存索引）
  --from 阶段 从失败阶段重新执行，依次为 env torch isaac tacex tools uipc curobo check
  --check    检查已装的版本、CUDA 运算和扩展
  --smoke    自检后运行一个无窗口、双传感器 Taxim 场景，首次启动请阅读授权提示
  --root 路径  指定 UniVTAC isaac51 仓库
  -h, --help
默认环境 UniVTAC5060。可用 UNIVTAC_BUILD_JOBS=2 降低编译并行度（默认 4）。
安装失败后可直接重跑。保留 pip、Conda、vcpkg 和 CMake 各自的缓存。
HELP
}
mode=install
start=env
root=${UNIVTAC_ROOT:-"$HOME/Project/UniVTAC"}
env_name=${UNIVTAC_CONDA_ENV:-UniVTAC5060}
jobs=${UNIVTAC_BUILD_JOBS:-4}
while (($#)); do
    case "$1" in
        --plan|--solve|--check|--smoke)
            [[ $mode == install && $start == env ]] || die "请选择一种模式"
            mode=${1#--} ;;
        --root) (($# > 1)) || die "缺少路径"; root=$2; shift ;;
        --from) (($# > 1)) && [[ $mode == install ]] || die "请指定安装阶段"; start=$2; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "未知选项 $1（用 --help 查看）" ;;
    esac
    shift
done
[[ $env_name =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ && $env_name != base ]] || die "环境名无效"
[[ $jobs =~ ^[1-9][0-9]*$ ]] || die "并行度须为正整数"
stages=(env torch isaac tacex tools uipc curobo check)
[[ " ${stages[*]} " == *" $start "* ]] || die "未知阶段 $start"
[[ -d $root ]] || die "找不到 UniVTAC，请用 --root 指定仓库"
cd "$root"
root=$PWD
[[ $root != *[[:space:]]* ]] || die "请使用不含空格的项目路径，避免 CUDA 构建失败"
script=$(realpath "$0" 2>/dev/null || true)
[[ -f $script ]] || script="$root/scripts/install_rtx5060.sh"
source_dir="$root/third_party/TacEx/source"
cache="$root/.cache/rtx5060/$env_name"
vp="$cache/vcpkg"
cu="$cache/curobo"
core="$source_dir/tacex"
uipc="$source_dir/tacex_uipc"
upstream="$root/scripts/install.sh"
conda_exe=${CONDA_EXE:-"$HOME/miniconda3/bin/conda"}
[[ -x $conda_exe ]] || conda_exe=$(type -P conda) || die "找不到 Miniconda，可设置 CONDA_EXE"
for tool in flock git curl zip unzip tar make pkg-config ld g++ nvidia-smi python3; do
    command -v "$tool" >/dev/null || die "缺少 $tool，请先按 docs/Installation.md 安装主机依赖"
done
[[ $(uname -sm) == "Linux x86_64" ]] || die "需要 Linux x86_64"
for f in "$upstream" "$core/setup.py" "$source_dir/tacex_assets/setup.py" "$uipc/setup.py" \
    "$uipc/libuipc/external/muda/CMakeLists.txt" scripts/smoke_isaac51.py; do
    [[ -f $f ]] || die "缺少 $f，请确认是完整的 isaac51 工作树"
done
for f in scripts/toolchains/gcc12-system-ld scripts/toolchains/gxx12-system-ld; do
    [[ -x $f ]] || die "缺少编译器包装脚本或没有执行权限：$f"
done
[[ $(git branch --show-current) == isaac51 ]] || die "请先检查本地改动并切到 isaac51 分支"
# Read only literal revisions. Never source or execute the upstream installer.
pin() {
    local sha
    sha=$(sed -n "s/^$1=\"\\([a-f0-9]\\{40\\}\\)\"$/\\1/p" "$upstream")
    [[ $sha =~ ^[a-f0-9]{40}$ ]] || die "无法识别 $1，请检查脚本版本"
    printf '%s' "$sha"
}
vp_rev=$(pin VCPKG_COMMIT)
cu_rev=$(pin CUROBO_COMMIT)
grep -Fq 'isaaclab[isaacsim,all]==2.3.0' "$upstream" || die "Isaac Lab 版本已变更，请复核"
grep -Fq 'torch==2.7.0' "$upstream" || die "PyTorch 版本已变更，请复核"
grep -Fq 'pt27cu126-cp311' "$core/setup.py" || die "TacEx 依赖已变化，请复核"
gpu=$(nvidia-smi --query-gpu=name,driver_version,memory.total,memory.free --format=csv,noheader) || die "无法读取主机 GPU，请在可运行 nvidia-smi 的终端执行"
printf 'GPU、驱动、总显存、空闲显存：%s\n' "$gpu"
[[ $gpu == *'RTX 5060'* ]] || die "未识别到 RTX 5060"
[[ -r /usr/share/vulkan/icd.d/nvidia_icd.json || -r /etc/vulkan/icd.d/nvidia_icd.json ]] ||
    die "缺少 NVIDIA Vulkan ICD，请先检查显卡驱动的图形组件"
echo "仓库 $root @ $(git rev-parse --short HEAD) | 环境 $env_name | 并行度 $jobs"
echo "Python 3.11 / CUDA 12.8 / sm_120 / torch 2.7.0+cu128 / Isaac Sim 5.1 / Lab 2.3"
echo "vcpkg $vp_rev | cuRobo $cu_rev"
echo "8 GB 显存低于 Isaac Sim 5.1 的 16 GB 最低要求。请先测试单场景。"
df -h "$root" "$HOME" /tmp
spec=(python=3.11 pip cmake=3.26 cuda-toolkit=12.8 gcc_linux-64=12 gxx_linux-64=12 ninja pkgconfig)
channels=(--override-channels -c conda-forge)
case $mode in
    plan) exit 0 ;;
    solve) exec "$conda_exe" create --dry-run -n "$env_name" "${channels[@]}" "${spec[@]}" ;;
esac

export PYTHONNOUSERSITE=1 PIP_DISABLE_PIP_VERSION_CHECK=1 PYTHONOPTIMIZE=0
unset PYTHONHOME PYTHONPATH VIRTUAL_ENV PIP_TARGET PIP_PREFIX PIP_USER PIP_CONSTRAINT
unset CMAKE_TOOLCHAIN_FILE VCPKG_ROOT CUDA_HOME CUDA_PATH CUDACXX
export PIP_RETRIES=8 PIP_TIMEOUT=180 PIP_RESUME_RETRIES=8
export CONDA_REMOTE_MAX_RETRIES=6 CONDA_REMOTE_READ_TIMEOUT_SECS=180
export VCPKG_DISABLE_METRICS=1 VCPKG_MAX_CONCURRENCY=$jobs
export MAX_JOBS=$jobs CMAKE_BUILD_PARALLEL_LEVEL=$jobs
stage=$start
if [[ $mode == install ]]; then
    mkdir -p "$cache/logs"
    exec 9>"$cache/install.lock"
    flock -n 9 || die "这个项目环境已经有安装进程在运行"
    log="$cache/logs/$(date +%Y%m%d-%H%M%S)-$$.log"
    echo "安装日志 $log"
    exec > >(tee -a "$log") 2>&1
    trap 'rc=$?; echo "阶段 $stage 失败（退出码 $rc）。修复后重试：" >&2; printf "UNIVTAC_CONDA_ENV=%q bash %q --root %q --from %q\n" "$env_name" "$script" "$root" "$stage" >&2; exit "$rc"' ERR
fi

activate() {
    local status=0
    set +u
    conda activate "$env_name" || status=$?
    set -u
    return "$status"
}
base=$("$conda_exe" info --base)
# shellcheck disable=SC1091
source "$base/etc/profile.d/conda.sh"
if [[ $mode == install && $start == env ]]; then
    if activate >/dev/null 2>&1; then
        [[ -f $CONDA_PREFIX/.univtac-rtx5060 ]] || die "环境 $env_name 已存在且非本脚本创建，请换一个 UNIVTAC_CONDA_ENV 名称"
        conda install -y -n "$env_name" "${channels[@]}" "${spec[@]}"
    else
        conda create -y -n "$env_name" "${channels[@]}" "${spec[@]}"
        activate
        touch "$CONDA_PREFIX/.univtac-rtx5060"
    fi
fi
activate
[[ -f $CONDA_PREFIX/.univtac-rtx5060 ]] || die "请先用本脚本创建独立环境"
py="$CONDA_PREFIX/bin/python"
"$py" -c 'import sys; assert sys.version_info[:2] == (3,11), sys.version'
export CUDA_HOME="$CONDA_PREFIX" CUDA_PATH="$CONDA_PREFIX" CUDACXX="$CONDA_PREFIX/bin/nvcc"
export PATH="$CONDA_PREFIX/bin:$PATH"
export LD_LIBRARY_PATH="$CONDA_PREFIX/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export UNIVTAC_GCC12="$CONDA_PREFIX/bin/x86_64-conda-linux-gnu-gcc"
export UNIVTAC_GXX12="$CONDA_PREFIX/bin/x86_64-conda-linux-gnu-c++"
export CC="$root/scripts/toolchains/gcc12-system-ld" CXX="$root/scripts/toolchains/gxx12-system-ld"
export CUDAHOSTCXX="$CXX"
export CMAKE_CUDA_ARCHITECTURES=120 TORCH_CUDA_ARCH_LIST=12.0 CUDAARCHS=120
"$CUDACXX" --version | grep 'release 12\.8,' || die "请检查环境内的 CUDA Toolkit 12.8"
"$CUDACXX" --list-gpu-code | grep -x sm_120 || die "nvcc 无法生成 sm_120"
[[ $("$CC" -dumpversion) == 12* && $("$CXX" -dumpversion) == 12* ]] || die "需要 Conda GCC/G++ 12"
pip_cmd=("$py" -m pip)
pins="$cache/constraints.txt"
if [[ $mode == install ]]; then
    cat > "$pins" <<'PINS'
torch==2.7.0+cu128
torchvision==0.22.0+cu128
torchaudio==2.7.0+cu128
isaacsim==5.1.0.0
isaaclab==2.3.0
numpy>=1.26,<2
packaging==23.0
setuptools==75.8.2
setuptools-scm==8.1.0
wheel==0.42.0
torch-scatter==2.1.2
PINS
fi
install_py() {
    "${pip_cmd[@]}" install -c "$pins" "$@"
}

# Only retry downloads into our own private checkout. Never reset a user's tree.
checkout() {
    local dir=$1 repo=$2 rev=$3 attempt
    local fetch_args=(--depth=1)
    if [[ $dir == "$cu" ]]; then fetch_args=(--tags); fi
    if [[ ! -e $dir ]]; then
        mkdir -p "$dir"
        git init -q "$dir"
        git -C "$dir" remote add origin "$repo"
    fi
    [[ -d $dir/.git && $(git -C "$dir" remote get-url origin) == "$repo" ]] || die "$dir 仓库地址异常"
    if ! git -C "$dir" rev-parse --verify -q HEAD >/dev/null; then
        for attempt in 1 2 3; do
            if git -C "$dir" fetch "${fetch_args[@]}" origin "$rev"; then break; fi
            sleep "$((attempt * 3))"
        done
        git -C "$dir" checkout --detach "$rev"
    fi
    [[ $(git -C "$dir" rev-parse HEAD) == "$rev" ]] || die "$dir 版本不符，请检查后另选缓存路径"
}

check_torch() {
    "$py" - <<'PY'
import torch, torchvision
assert torch.__version__ == '2.7.0+cu128', torch.__version__
assert torchvision.__version__ == '0.22.0+cu128', torchvision.__version__
assert torch.version.cuda == '12.8' and torch.cuda.is_available()
assert torch.cuda.get_device_capability(0) == (12, 0), torch.cuda.get_device_name(0)
assert 'sm_120' in torch.cuda.get_arch_list(), torch.cuda.get_arch_list()
a = torch.ones((64, 64), device='cuda')
assert (a @ a)[0, 0].item() == 64
print('PASS PyTorch / CUDA:', torch.cuda.get_device_name(0), torch.__version__)
PY
}
check_scatter() {
    "$py" - <<'PY'
import torch
from torch_scatter import scatter_min
values = torch.tensor([3., 1., 2.], device="cuda")
idx = torch.tensor([0, 0, 1], device="cuda")
result, positions = scatter_min(values, idx, dim=0)
assert result.tolist() == [1., 2.] and positions.tolist() == [1, 2]
print("PASS torch_scatter.scatter_min on GPU")
PY
}

# Create a private source snapshot once. Refuse silent reuse across revisions.
snapshot() {
    local src=$1 dest=$2 sub hash
    sub=${src#"$root/"}
    hash=$(git rev-parse "HEAD:$sub")
    [[ -z $(git status --porcelain -- "$sub") ]] || die "$sub 存在未提交的改动，请核对后再构建"
    if [[ -e $dest ]]; then
        [[ -f $dest/.source-id && $(cat "$dest/.source-id") == "$hash" ]] ||
            die "$dest 来自其他版本，请保留旧目录并使用新的环境名"
        return
    fi
    local scratch
    scratch=$(mktemp -d "$cache/snapshot.XXXXXXXX")
    git archive "HEAD:$sub" | tar -xf - -C "$scratch"
    "$py" - "$scratch" <<'PY'
from pathlib import Path
import re,sys
root = Path(sys.argv[1])
if (root / "tacex").is_dir():
    # Keep the editable metadata consistent with the locally built CUDA wheel.
    setup = root / "setup.py"
    data = setup.read_text()
    data, count = re.subn(
        r'"torch_scatter @"\s*"https://data\.pyg\.org/whl/torch-2\.7\.0%2Bcu126/torch_scatter-2\.1\.2%2Bpt27cu126-cp311-cp311-linux_x86_64\.whl"',
        '"torch_scatter==2.1.2"', data)
    if count != 1:
        sys.exit("TacEx 的 torch_scatter 声明与预期不符")
    setup.write_text(data)
else:
    # This branch already vendors muda. A cache copy has no Git submodules.
    external = root / 'libuipc/external'
    assert (external / 'muda/CMakeLists.txt').is_file()
    cmake = external / 'CMakeLists.txt'
    data = cmake.read_text()
    if data.count("uipc_init_submodule(muda)") != 1:
        sys.exit("请复核 libuipc 的 muda 依赖")
    cmake.write_text(data.replace("uipc_init_submodule(muda)", "# muda already vendored"))
PY
    printf '%s\n' "$hash" > "$scratch/.source-id"
    mv -T "$scratch" "$dest"
}

install_torch() {
    install_py 'pip>=24.3,<26' setuptools setuptools-scm wheel packaging toml
    install_py --no-build-isolation flatdict==4.0.1
    install_py numpy "typing-extensions==4.12.2" "filelock==3.13.1" "fsspec==2024.6.1" "networkx==3.3" "pillow==11.3.0" "sympy==1.13.3" "jinja2==3.1.6"
    install_py torch torchvision torchaudio --index-url https://download.pytorch.org/whl/cu128
    check_torch
    # Test the actual compiler, linker and GPU together before the long C++ build.
    cat > "$cache/test-sm120.cu" <<'CU'
#include <cuda_runtime.h>
#include <cstdio>
__global__ void test(int *p) { *p = 5060; }
int main() {
    int *p = nullptr;
    if (cudaMallocManaged(&p, sizeof(int)) != cudaSuccess) return 1;
    test<<<1,1>>>(p);
    cudaError_t status = cudaDeviceSynchronize();
    if (status != cudaSuccess) { puts(cudaGetErrorString(status)); return 2; }
    int value = *p;
    cudaFree(p);
    return value == 5060 ? 0 : 3;
}
CU
    "$CUDACXX" -ccbin "$CXX" -arch=sm_120 "$cache/test-sm120.cu" -o "$cache/test-sm120"
    "$cache/test-sm120"
}
install_isaac() {
    install_py "isaaclab[isaacsim,all]==2.3.0" --extra-index-url https://pypi.nvidia.com
    check_torch
    "$py" - <<'PY'
from importlib.metadata import version
for name, want in (("isaaclab", "2.3.0"), ("isaacsim", "5.1.0.0")):
    if version(name) != want:
        raise SystemExit(f"{name} {version(name)} != {want}")
    print("PASS", name, version(name))
PY
}
install_tacex() {
    install_py setuptools setuptools-scm wheel packaging toml 'pybind11>=2.13,<3' \
        'mypy==1.15.0' transforms3d 'tetgen==0.6.4' 'polyscope>=2.5,<3' wildmeshing
    # Pin a source build: the published cu128 scatter binary may lack native sm_120.
    local wheels="$cache/wheels"
    mkdir -p "$wheels"
    if [[ ! -f $wheels/scatter-ok ]]; then
        FORCE_CUDA=1 "${pip_cmd[@]}" wheel --no-build-isolation --no-deps --no-cache-dir \
            --no-binary=torch-scatter -w "$wheels" 'torch-scatter==2.1.2'
    fi
    local files=("$wheels"/torch_scatter-2.1.2*cp311*linux_x86_64.whl)
    [[ ${#files[@]} == 1 && -f ${files[0]} ]] || die "找不到唯一的 torch_scatter 本地 wheel"
    install_py --force-reinstall --no-deps "${files[0]}"
    check_scatter
    touch "$wheels/scatter-ok"
    snapshot "$core" "$cache/tacex"
    install_py --no-build-isolation -e "$cache/tacex" -e "$source_dir/tacex_assets"
}
install_tools() {
    checkout "$vp" https://github.com/microsoft/vcpkg.git "$vp_rev"
    if [[ ! -x $vp/vcpkg ]]; then
        "$vp/bootstrap-vcpkg.sh" -disableMetrics
    fi
    "$vp/vcpkg" version
    checkout "$cu" https://github.com/NVlabs/curobo.git "$cu_rev"
}
# tinygltf 2.9.6 is header-only. GitHub changed the archive hash. Pin the
# two files consumed by this port to the verified release commit instead.
prepare_tinygltf() {
    local port="$cache/overlay-ports/tinygltf"
    local original="$vp/ports/tinygltf"
    grep -Eq '"version":[[:space:]]*"2.9.6"' "$original/vcpkg.json" ||
        die "tinygltf 已变更版本，请复核 overlay"
    mkdir -p "$port"
    cp "$original/vcpkg.json" "$port/vcpkg.json"
    cat > "$port/portfile.cmake" <<'PORT'
set(rev "26422192e2908a562b641175dde18489824e609e")
set(src "https://raw.githubusercontent.com/syoyo/tinygltf/${rev}")
vcpkg_download_distfile(header
    URLS "${src}/tiny_gltf.h"
    FILENAME "tinygltf-${rev}-tiny_gltf.h"
    SHA512 3379af11ebb58366d8da091dd1fd9d018aead64b1e2074536be5a299864263cad1cd6d9f5437b8a2bc7af537908e1fc5626a636414d2699af30b10f5b2301887)
vcpkg_download_distfile(license_path
    URLS "${src}/LICENSE"
    FILENAME "tinygltf-${rev}-LICENSE"
    SHA512 bf3e8fea5e178f1268a095c98732b20a51f0d75c217dcdf70a50d8c6aac3f2e4f145aa2dcab720ebe4ba0ba00c1a50d9937fef8b5f13b85fb82479cc72696fcd)
file(INSTALL "${header}" DESTINATION "${CURRENT_PACKAGES_DIR}/include" RENAME tiny_gltf.h)
vcpkg_replace_string("${CURRENT_PACKAGES_DIR}/include/tiny_gltf.h" "#include \"json.hpp\"" "#include <nlohmann/json.hpp>")
vcpkg_install_copyright(FILE_LIST "${license_path}")
PORT
    export VCPKG_OVERLAY_PORTS="$cache/overlay-ports${VCPKG_OVERLAY_PORTS:+:$VCPKG_OVERLAY_PORTS}"
}
install_uipc() {
    [[ -x $vp/vcpkg ]] || die "请用 --from tools 准备 vcpkg"
    prepare_tinygltf
    snapshot "$uipc" "$cache/tacex_uipc"
    # Limit the vcpkg toolchain to CMake builds of libuipc.
    VCPKG_ROOT="$vp" CMAKE_TOOLCHAIN_FILE="$vp/scripts/buildsystems/vcpkg.cmake" \
        install_py --no-build-isolation -v -e "$cache/tacex_uipc"
    if ! "$py" -c 'from uipc import builtin, view; print("PASS pyuipc")'; then
        echo "若上次构建中断，尝试直接安装已生成的 libuipc Python 包。"
        [[ -f $cache/tacex_uipc/build/python/pyproject.toml ]] || return 1
        install_py --no-build-isolation --no-deps --force-reinstall "$cache/tacex_uipc/build/python"
        "$py" -c 'from uipc import builtin, view'
    fi
}
install_curobo() {
    [[ -d $cu/.git && $(git -C "$cu" rev-parse HEAD) == "$cu_rev" ]] || die "请用 --from tools 准备 cuRobo"
    # nvcc already uses eight internal threads in this revision of cuRobo.
    MAX_JOBS=1 install_py --no-build-isolation -v -e "$cu"
}
validate() {
    "${pip_cmd[@]}" check
    check_torch
    check_scatter
    "$py" - <<'PY'
import importlib
from importlib.metadata import version
from packaging.version import Version
import torch
from uipc import builtin, view
import curobo
for name, expected in {
    'isaacsim': '5.1.0.0', 'isaaclab': '2.3.0', 'torch-scatter': '2.1.2',
    'tacex': '0.1.0', 'tacex-assets': '0.1.0', 'tacex-uipc': '0.1.0', 'pyuipc': '0.9.0',
}.items():
    actual = version(name)
    if Version(actual) != Version(expected):
        raise RuntimeError(f'{name}: expected {expected}, got {actual}')
    print('PASS', name, actual)
print('cuRobo', version('nvidia-curobo'))
for ext in ('lbfgs_step_cu','kinematics_fused_cu','line_search_cu','tensor_step_cu','geom_cu'):
    importlib.import_module('curobo.curobolib.' + ext)
    print('PASS cuRobo', ext)
PY
    echo "依赖和 CUDA 自检通过。Isaac 场景需用 --smoke 单独验证。"
}
smoke() {
    local out
    mkdir -p "$cache/logs"
    out=$(mktemp -d "$cache/logs/smoke.XXXXXXXX")
    echo "场景日志：$out/run.log"
    echo "首次启动请在终端阅读 NVIDIA 许可提示后自行选择。"
    "$py" -u scripts/smoke_isaac51.py --backend taxim --headless --output-dir "$out" 2>&1 | tee "$out/run.log"
    grep -Fq 'PASS backend=taxim' "$out/run.log" || die "场景退出但未发现通过标记，请查看日志"
    echo "单场景 Taxim 测试通过。"
}
case $mode in
    check) validate; exit 0 ;;
    smoke) validate; smoke; exit 0 ;;
esac
running=0
for stage in "${stages[@]}"; do
    if [[ $stage == "$start" ]]; then running=1; fi
    ((running)) || continue
    echo "==== $stage ===="
    case $stage in
        env) echo "Conda 工具链就绪：$CONDA_PREFIX" ;;
        torch) install_torch ;;
        isaac) install_isaac ;;
        tacex) install_tacex ;;
        tools) install_tools ;;
        uipc) install_uipc ;;
        curobo) install_curobo ;;
        check) validate ;;
    esac
done
printf '进入环境：conda activate %q\n场景测试：UNIVTAC_CONDA_ENV=%q bash %q --root %q --smoke\n' \
    "$env_name" "$env_name" "$script" "$root"

