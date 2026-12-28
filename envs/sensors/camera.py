import re
from isaaclab.sensors import TiledCameraCfg, TiledCamera
from isaaclab.utils import configclass

import torch
import torchvision.transforms.functional as F
from typing import TYPE_CHECKING
if TYPE_CHECKING:
    from .._base_task import BaseTask
    from tacex_uipc import UipcInteractiveScene


def _as_torch(value) -> torch.Tensor:
    return value.torch if hasattr(value, "torch") else value


def _ensure_camera_scene_partition(camera: TiledCamera, prim_path: str) -> None:
    """Author omni:scenePartition on cameras spawned after prepare_stage()."""
    match = re.match(r"^(/World/envs/(env_\d+))/", prim_path)
    if not match:
        return
    env_root_path, token = match.group(1), match.group(2)
    stage = getattr(camera, "stage", None)
    if stage is None:
        try:
            import omni.usd
            stage = omni.usd.get_context().get_stage()
        except Exception:
            return
    if stage is None:
        return
    env_prim = stage.GetPrimAtPath(env_root_path)
    if not env_prim.IsValid():
        return
    env_attr = env_prim.GetAttribute("primvars:omni:scenePartition")
    if not env_attr or not env_attr.IsValid() or not env_attr.Get():
        return
    cam_prim = stage.GetPrimAtPath(prim_path)
    if not cam_prim.IsValid():
        return
    from pxr import Sdf
    root_layer = stage.GetRootLayer()
    attr_path = cam_prim.GetPath().AppendProperty("omni:scenePartition")
    with Sdf.ChangeBlock():
        attr_spec = root_layer.GetAttributeAtPath(attr_path)
        if attr_spec is None:
            Sdf.JustCreatePrimAttributeInLayer(
                root_layer, attr_path, Sdf.ValueTypeNames.Token, Sdf.VariabilityUniform, True
            )
            attr_spec = root_layer.GetAttributeAtPath(attr_path)
        attr_spec.default = str(env_attr.Get())


@configclass
class CameraCfg(TiledCameraCfg):
    name: str = 'camera'

class CameraManager:
    def __init__(self, cfg_list: list[CameraCfg], task:'BaseTask'):
        self.scene = task.scene
        self.cfg_list = cfg_list
        self.cameras = {}

    def setup(self): 
        self.cameras = {
            cam_cfg.name: self.add_camera(cam_cfg) for cam_cfg in self.cfg_list
        }

    def add_camera(self, cam_cfg: CameraCfg):
        if isinstance(cam_cfg.prim_path, str):
            cam_cfg.prim_path = cam_cfg.prim_path.replace("/World/envs/env_.*/", "/World/envs/env_0/")
        if getattr(cam_cfg, "offset", None) is not None and not getattr(cam_cfg, "_rot_converted_xyzw", False):
            w, x, y, z = cam_cfg.offset.rot
            cam_cfg.offset.rot = (x, y, z, w)
            cam_cfg._rot_converted_xyzw = True
        camera = TiledCamera(cam_cfg)
        if isinstance(cam_cfg.prim_path, str):
            _ensure_camera_scene_partition(camera, cam_cfg.prim_path)
        if not getattr(camera, "_is_initialized", False):
            camera._initialize_impl()
            camera._is_initialized = True
        self.scene.sensors[f'camera_{cam_cfg.name}'] = camera
        return camera
    
    def get_observations(self, data_types: list[str] = None):
        obs = {}
        if data_types is None:
            data_types = ['rgb', 'rgba']
        for name, cam in self.cameras.items():
            obs[name] = {}
            for data_type in data_types:
                if data_type == 'rgb':
                    obs[name]['rgb'] = _as_torch(cam.data.output['rgb']).squeeze(0)
                elif data_type == 'rgba':
                    obs[name]['rgba'] = _as_torch(cam.data.output['rgba']).squeeze(0)
                elif data_type == 'depth':
                    obs[name]['depth'] = _as_torch(cam.data.output['depth']).squeeze(0)
        return obs
