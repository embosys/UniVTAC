# UniVTAC Isaac Sim 6.1 / Isaac Lab 3.0 环境配置说明

`isaac61` 分支面向 **Isaac Sim 6.1 / Isaac Lab 3.0.0rc1** 与 **NVIDIA RTX 50 系列（`sm_120`）**，使用 **`uv` + `.venv`（Python 3.12）** 管理环境，不再依赖 Conda。

## 1. 环境规格（已在 RTX 5060 8 GB 上验证 8/8 任务通过）

| 组件 | 版本 | 说明 |
| --- | --- | --- |
| Python | `3.12` | 由 `uv` 托管，根目录 `.python-version` 指定 `3.12` |
| Isaac Sim / Isaac Lab | `6.1.0.0` / `3.0.0rc1` | 通过 `pyproject.toml` 与 `scripts/install_isaac61.sh` 安装 |
| PyTorch / Warp | `2.11.0+cu130` / `1.16.0` | 原生支持 Blackwell (`sm_120`) |
| UIPC 物理后端 | **`pyuipc 0.9.0`（源码编译）** | 由仓库自带 `third_party/TacEx/source/tacex_uipc/libuipc` 按目标架构编译 |
| cuRobo | `v0.7.7`（源码编译） | 检出至 `third_party/curobo` 并按目标架构编译 |
| 依赖声明 | [pyproject.toml](../pyproject.toml) | 记录 Python 运行时与 CUDA 13.0 构建依赖 |

> **为什么必须从仓库源码编译 `libuipc 0.9.0`，而不是直接装 PyPI 的 `pyuipc 0.0.29`？**  
> PyPI 上的新版 `pyuipc 0.0.29` 引入了新的 `contact/adaptive` 机制并将 UniVTAC 请求的 `10 GPa` 接触刚度截断缩小约 286 倍，会导致依赖 `0.2 mm` 浅压入手内转动的 `lift_bottle` / `lift_can` 滑脱，以及高摩擦（`2.5`）的 `insert_HDMI` 在第 1 步 `reset()` 死锁超时。编译仓库自带的 `libuipc 0.9.0` 后，物理行为与官方原版完全对齐，8 个原生任务均可在不改动任何专家逻辑的前提下通过。

## 2. 一键安装

前置主机工具：`git`、`g++`（Ubuntu 22.04 自带 `g++ 11.4` 即可）、`curl`、`zip`、`unzip`、`tar` 以及 [`uv`](https://docs.astral.sh/uv/getting-started/installation/)。

```bash
git checkout isaac61
bash scripts/install_isaac61.sh
```

常用环境变量（可选）：

```bash
# 指定 GPU 架构（默认自动通过 nvidia-smi 检测，RTX 5060/5090 为 120）
UNIVTAC_CUDA_ARCH=120 UNIVTAC_BUILD_JOBS=16 bash scripts/install_isaac61.sh

# 复用已有的 vcpkg 目录，避免重复下载
UNIVTAC_VCPKG_ROOT=/path/to/vcpkg bash scripts/install_isaac61.sh
```

仅校验现有 `.venv` 环境是否完整：

```bash
bash scripts/install_isaac61.sh --check
```

## 3. 运行数据采集与验证

运行任何脚本时无需激活 Conda，直接调用 `.venv/bin/python` 并接受 Omniverse EULA 即可：

```bash
OMNI_KIT_ACCEPT_EULA=YES .venv/bin/python scripts/collect_data.py insert_hole clean.yml \
  --start_seed 0 --max_seed 0 \
  --config-overrides collect_settings.save_root_dir=data_test collect_settings.episode_num=1 collect_settings.use_seed=false
```

8 个原生任务名称：
`insert_hole`、`insert_tube`、`pull_out_key`、`put_bottle_in_shelf`、`grasp_classify`、`lift_bottle`、`lift_can`、`insert_HDMI`。

## 4. `isaac61` 分支主要适配点

- **Isaac Lab 3.0 API 适配**：移除已废弃的 `isaacsim.core.*` 依赖，适配 `PhysxCfg`（`isaaclab_physx.physics`）、Warp `ProxyArray`、全四元数 `xyzw`/`wxyz` 边界转换与 `set_joint_position_target` 2D 张量接口。
- **渲染与相机修复**：为 `sim.reset()` 后动态 spawn 的 `head` 相机补写 `omni:scenePartition`，避免被 Isaac Lab 3.0 的 `enable_scene_partitioning` 剔除场景几何体。
- **8 GB 显存适配**：收缩单环境 `PhysxCfg` GPU 缓冲区，使其在 RTX 5060 8 GB 上可与 RTX 渲染器、UIPC 与 cuRobo 共存。
- **原生专家零改动**：8 个任务文件（`envs/{lift_bottle,lift_can,insert_HDMI,insert_hole,insert_tube,pull_out_key,put_bottle_in_shelf,grasp_classify}.py`）的专家逻辑未做任何修改。
