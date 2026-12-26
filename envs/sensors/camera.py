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
