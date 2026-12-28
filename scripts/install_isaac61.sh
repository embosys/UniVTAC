#!/usr/bin/env bash
set -Eeuo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"
VENV_DIR="${UNIVTAC_VENV:-${PROJECT_ROOT}/.venv}"
CUDA_ARCH_INPUT="${UNIVTAC_CUDA_ARCH:-}"
BUILD_JOBS="${UNIVTAC_BUILD_JOBS:-16}"
VCPKG_ROOT="${UNIVTAC_VCPKG_ROOT:-${PROJECT_ROOT}/.cache/toolchains/vcpkg}"
VCPKG_COMMIT="dd3097e305afa53f7b4312371f62058d2e665320"
OVERLAY_PORTS_DIR="${PROJECT_ROOT}/.cache/toolchains/overlay-ports"
UIPC_SRC_DIR="${PROJECT_ROOT}/third_party/TacEx/source/tacex_uipc/libuipc"
UIPC_BUILD_DIR="${UNIVTAC_UIPC_BUILD_DIR:-${PROJECT_ROOT}/.cache/build/libuipc090_cp312}"
CUROBO_DIR="${PROJECT_ROOT}/third_party/curobo"
CUROBO_TAG="v0.7.7"
SKIP_UIPC_BUILD="${UNIVTAC_SKIP_UIPC_BUILD:-0}"
CHECK_ONLY=0

usage() {
    cat <<EOF
Usage: $(basename "$0") [--check]

Create or update the uv Python 3.12 virtual environment (.venv) for UniVTAC on
Isaac Sim 6.1 / Isaac Lab 3.0.0rc1, and compile vendored libuipc 0.9.0 and
cuRobo v0.7.7 for the local NVIDIA GPU.

Options:
  --check  Validate an existing .venv without installing or building anything.
  -h, --help

Environment variables:
  UNIVTAC_VENV             Virtualenv path (default: <repo>/.venv)
  UNIVTAC_CUDA_ARCH        CUDA compute capability, e.g. 120 or 12.0 (default: auto-detect)
  UNIVTAC_BUILD_JOBS       Parallel build jobs for libuipc (default: 16)
  UNIVTAC_VCPKG_ROOT       Existing or project-local vcpkg path
  UNIVTAC_UIPC_BUILD_DIR   Out-of-tree CMake build dir for libuipc 0.9.0
  UNIVTAC_SKIP_UIPC_BUILD  Set to 1 to install PyPI pyuipc instead of building libuipc 0.9.0
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --check)
            CHECK_ONLY=1
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
    shift
done

die() {
    echo "[ERROR] $*" >&2
    exit 1
}

resolve_uv() {
    if command -v uv >/dev/null 2>&1; then
        command -v uv
    elif [[ -x "${HOME}/.local/bin/uv" ]]; then
        echo "${HOME}/.local/bin/uv"
    else
        die "uv is required. Install it from https://docs.astral.sh/uv/getting-started/installation/"
    fi
}

normalize_cuda_arch() {
    local raw="$1"
    if [[ -z "${raw}" ]]; then
        if command -v nvidia-smi >/dev/null 2>&1; then
            raw="$(nvidia-smi --query-gpu=compute_cap --format=csv,noheader | head -n 1 | tr -d '[:space:]')"
        fi
    fi
    [[ -n "${raw}" ]] || die "Could not detect GPU compute capability. Set UNIVTAC_CUDA_ARCH (e.g. 120 or 12.0)."

    if [[ "${raw}" =~ ^([0-9]+)\.([0-9]+)$ ]]; then
        CUDA_ARCH_NUM="${BASH_REMATCH[1]}${BASH_REMATCH[2]}"
        CUDA_ARCH_DOT="${raw}"
    elif [[ "${raw}" =~ ^([0-9]+)([0-9])$ ]]; then
        CUDA_ARCH_NUM="${raw}"
        CUDA_ARCH_DOT="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}"
    else
        die "Invalid UNIVTAC_CUDA_ARCH='${raw}' (expected e.g. 120 or 12.0)."
    fi
}

validate_env() {
    local py="${VENV_DIR}/bin/python"
    [[ -x "${py}" ]] || die "Python executable not found: ${py}"

    "${py}" - <<'PY'
import importlib
from importlib.metadata import version
import torch
import warp as wp
import uipc
import curobo

print("Python / PyTorch:", torch.__version__, "CUDA available:", torch.cuda.is_available())
if torch.cuda.is_available():
    print("GPU:", torch.cuda.get_device_name(0), "capability:", torch.cuda.get_device_capability(0))

for pkg in ("isaacsim", "isaaclab", "warp-lang", "tacex", "tacex-assets", "tacex-uipc", "pyuipc", "nvidia-curobo"):
    print(f"  {pkg}: {version(pkg)}")

eng = uipc.Engine("cuda", "/tmp/univtac_check_uipc_ws")
print("  uipc.Engine('cuda'): OK", eng)
del eng

for ext in ("lbfgs_step_cu", "kinematics_fused_cu", "line_search_cu", "tensor_step_cu", "geom_cu"):
    importlib.import_module("curobo.curobolib." + ext)
print("  cuRobo CUDA extensions: OK")
PY
}

prepare_cu13_layout() {
    local cu13="$1"
    [[ -d "${cu13}" ]] || die "Expected CUDA 13 package directory not found: ${cu13}"

    ln -sfn lib "${cu13}/lib64"
    for pair in \
        "libcudart.so.13:libcudart.so" \
        "libcublas.so.13:libcublas.so" \
        "libcublasLt.so.13:libcublasLt.so" \
        "libcusparse.so.12:libcusparse.so" \
        "libcusolver.so.12:libcusolver.so" \
        "libcurand.so.10:libcurand.so" \
        "libcufft.so.12:libcufft.so"
    do
        local src="${pair%%:*}"
        local dst="${pair##*:}"
        if [[ -e "${cu13}/lib/${src}" ]]; then
            ln -sfn "${src}" "${cu13}/lib/${dst}"
        fi
    done

    # CUDA 13 pip wheels omit cuda_profiler_api.h which muda includes.
    if [[ ! -f "${cu13}/include/cuda_profiler_api.h" ]]; then
        cat > "${cu13}/include/cuda_profiler_api.h" <<'HDR'
#ifndef __CUDA_PROFILER_API_H__
#define __CUDA_PROFILER_API_H__
#include "driver_types.h"
#ifdef __cplusplus
extern "C" {
#endif
extern __host__ cudaError_t CUDARTAPI cudaProfilerStart(void);
extern __host__ cudaError_t CUDARTAPI cudaProfilerStop(void);
#ifdef __cplusplus
}
#endif
#endif
HDR
    fi
}

prepare_vcpkg_and_overlays() {
    if [[ ! -d "${VCPKG_ROOT}/.git" ]]; then
        mkdir -p "$(dirname "${VCPKG_ROOT}")"
        git clone https://github.com/microsoft/vcpkg.git "${VCPKG_ROOT}"
    fi
    if [[ "$(git -C "${VCPKG_ROOT}" rev-parse HEAD)" != "${VCPKG_COMMIT}" ]]; then
        git -C "${VCPKG_ROOT}" fetch --depth 1 origin "${VCPKG_COMMIT}"
        git -C "${VCPKG_ROOT}" checkout "${VCPKG_COMMIT}"
    fi
    if [[ ! -x "${VCPKG_ROOT}/vcpkg" ]]; then
        "${VCPKG_ROOT}/bootstrap-vcpkg.sh" -disableMetrics
    fi

    # tinygltf 2.9.6 archive hash changed upstream; pin the two consumed files.
    local port="${OVERLAY_PORTS_DIR}/tinygltf"
    local orig="${VCPKG_ROOT}/ports/tinygltf"
    mkdir -p "${port}"
    cp "${orig}/vcpkg.json" "${port}/vcpkg.json"
    cat > "${port}/portfile.cmake" <<'PORT'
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
}

if [[ "${CHECK_ONLY}" -eq 1 ]]; then
    validate_env
    exit 0
fi

for tool in git g++ curl zip unzip tar; do
    command -v "${tool}" >/dev/null 2>&1 || die "Missing required host tool: ${tool}"
done

UV_BIN="$(resolve_uv)"
normalize_cuda_arch "${CUDA_ARCH_INPUT}"
echo "[INFO] Project root : ${PROJECT_ROOT}"
echo "[INFO] Virtualenv   : ${VENV_DIR}"
echo "[INFO] CUDA arch    : sm_${CUDA_ARCH_NUM} (${CUDA_ARCH_DOT})"
echo "[INFO] Build jobs   : ${BUILD_JOBS}"

# 1. Create Python 3.12 virtualenv
if [[ ! -x "${VENV_DIR}/bin/python" ]]; then
    "${UV_BIN}" venv --python 3.12 "${VENV_DIR}"
fi
PY="${VENV_DIR}/bin/python"

# 2. Install PyTorch cu130, Isaac Sim 6.1, Isaac Lab 3.0.0rc1, runtime & build deps
echo "[INFO] Installing PyTorch 2.11+cu130, Isaac Sim 6.1, Isaac Lab 3.0.0rc1, and build tools..."
"${UV_BIN}" pip install --python "${PY}" \
    --index-url https://download.pytorch.org/whl/cu130 \
    torch==2.11.0 torchvision==0.26.0 torchaudio==2.11.0

"${UV_BIN}" pip install --python "${PY}" \
    --prerelease=allow \
    --extra-index-url https://pypi.nvidia.com \
    "isaacsim[all,extscache]==6.1.0.0" \
    "isaaclab==3.0.0rc1" \
    "warp-lang==1.16.0" \
    h5py imageio imageio-ffmpeg omegaconf "polyscope>=2.5,<3" pyyaml \
    scikit-image scipy toml tqdm transforms3d trimesh \
    cmake ninja "pybind11>=2.13,<3" mypy setuptools wheel \
    "nvidia-cuda-nvcc==13.0.88" \
    "nvidia-nvvm==13.0.88" \
    "nvidia-cuda-crt==13.0.88" \
    "nvidia-cuda-cccl==13.0.85" \
    "nvidia-cuda-runtime==13.0.96"

CU13_DIR="$("${PY}" -c 'import pathlib, nvidia.cu13 as m; print(pathlib.Path(m.__file__).parent)')"
prepare_cu13_layout "${CU13_DIR}"

export PATH="${VENV_DIR}/bin:${CU13_DIR}/bin:${PATH}"
export CUDA_HOME="${CU13_DIR}"
export CUDA_PATH="${CU13_DIR}"
export CUDACXX="${CU13_DIR}/bin/nvcc"
export CUDAToolkit_ROOT="${CU13_DIR}"
export NVCC_APPEND_FLAGS="-I${CU13_DIR}/include/cccl"

# 3. Build and install vendored libuipc 0.9.0 (or fallback to PyPI pyuipc)
if [[ "${SKIP_UIPC_BUILD}" == "1" ]]; then
    echo "[WARN] UNIVTAC_SKIP_UIPC_BUILD=1: installing PyPI pyuipc instead of vendored libuipc 0.9.0."
    "${UV_BIN}" pip install --python "${PY}" pyuipc
else
    echo "[INFO] Building vendored libuipc 0.9.0 for sm_${CUDA_ARCH_NUM}..."
    prepare_vcpkg_and_overlays
    mkdir -p "${UIPC_BUILD_DIR}"
    VCPKG_ROOT="${VCPKG_ROOT}" \
    VCPKG_OVERLAY_PORTS="${OVERLAY_PORTS_DIR}" \
    CMAKE_CUDA_ARCHITECTURES="${CUDA_ARCH_NUM}" \
        cmake -G Ninja -S "${UIPC_SRC_DIR}" -B "${UIPC_BUILD_DIR}" \
            -DCMAKE_BUILD_TYPE=Release \
            -DCMAKE_TOOLCHAIN_FILE="${VCPKG_ROOT}/scripts/buildsystems/vcpkg.cmake" \
            -DCMAKE_CUDA_COMPILER="${CU13_DIR}/bin/nvcc" \
            -DCUDAToolkit_ROOT="${CU13_DIR}" \
            -DCMAKE_CUDA_ARCHITECTURES="${CUDA_ARCH_NUM}" \
            -DUIPC_BUILD_PYBIND=1 \
            -DUIPC_DEV_MODE=0 \
            -DUIPC_BUILD_GUI=0 \
            -DUIPC_BUILD_EXAMPLES=0 \
            -DUIPC_BUILD_TESTS=0 \
            -DUIPC_BUILD_BENCHMARKS=0 \
            -DMUDA_BUILD_EXAMPLE=0 \
            -DMUDA_BUILD_TEST=0 \
            -DUIPC_PYTHON_EXECUTABLE_PATH="${PY}"

    # libuipc's post-build hook invokes `python -m pip`, which uv venvs omit;
    # run the build and install the generated python package via `uv pip`.
    cmake --build "${UIPC_BUILD_DIR}" -j"${BUILD_JOBS}" || [[ -f "${UIPC_BUILD_DIR}/python/pyproject.toml" ]]
    [[ -f "${UIPC_BUILD_DIR}/python/pyproject.toml" ]] || die "libuipc 0.9.0 build did not produce ${UIPC_BUILD_DIR}/python/pyproject.toml"

    "${UV_BIN}" pip uninstall --python "${PY}" pyuipc >/dev/null 2>&1 || true
    "${UV_BIN}" pip install --python "${PY}" --no-build-isolation --no-deps "${UIPC_BUILD_DIR}/python"
fi

# 4. Editable-install local TacEx packages
echo "[INFO] Installing local TacEx packages..."
TACEX_UIPC_SKIP_LIBUIPC_BUILD=1 "${UV_BIN}" pip install --python "${PY}" --no-build-isolation --no-deps \
    -e "${PROJECT_ROOT}/third_party/TacEx/source/tacex" \
    -e "${PROJECT_ROOT}/third_party/TacEx/source/tacex_assets" \
    -e "${PROJECT_ROOT}/third_party/TacEx/source/tacex_uipc"

# 5. Clone & build cuRobo v0.7.7
echo "[INFO] Installing cuRobo ${CUROBO_TAG} for sm_${CUDA_ARCH_NUM}..."
if [[ ! -d "${CUROBO_DIR}/.git" ]]; then
    git clone https://github.com/NVlabs/curobo.git "${CUROBO_DIR}"
fi
git -C "${CUROBO_DIR}" fetch --tags origin
git -C "${CUROBO_DIR}" checkout "${CUROBO_TAG}"

TORCH_CUDA_ARCH_LIST="${CUDA_ARCH_DOT}" MAX_JOBS=1 \
    "${UV_BIN}" pip install --python "${PY}" --no-build-isolation -e "${CUROBO_DIR}"

# 6. Validate installation
echo "[INFO] Validating UniVTAC Isaac Sim 6.1 environment..."
validate_env
echo "[INFO] Installation complete."
