# Copyright (c) 2022-2025, The Isaac Lab Project Developers.
# All rights reserved.
#
# SPDX-License-Identifier: BSD-3-Clause

from __future__ import annotations

from typing import Any

from isaaclab.scene import InteractiveScene, InteractiveSceneCfg

from tacex_uipc.objects import UipcObject, UipcObjectCfg


class UipcInteractiveScene(InteractiveScene):
    """InteractiveScene extended with UIPC deformable/rigid objects.

    Inherits from Isaac Lab 3.0's :class:`InteractiveScene` so environment
    cloning, stage handling, and camera/visualizer renderer registration all
    follow the upstream 3.0 lifecycle.
    """

    def __init__(self, cfg: InteractiveSceneCfg):
        self._uipc_objects: dict[str, UipcObject] = {}
        super().__init__(cfg)

    @property
    def uipc_objects(self) -> dict[str, UipcObject]:
        return self._uipc_objects

    def clone_environments(self, copy_from_source: bool = False):
        """Compatibility shim for tasks calling clone_environments() explicitly."""
        parent_fn = getattr(super(), "clone_environments", None)
        if callable(parent_fn):
            return parent_fn(copy_from_source=copy_from_source)
        return None

    def update(self, dt: float) -> None:
        super().update(dt)
        for uipc_object in self._uipc_objects.values():
            uipc_object.update(dt)

    def keys(self) -> list[str]:
        return list(super().keys()) + list(self._uipc_objects.keys())

    def __getitem__(self, key: str) -> Any:
        if key in self._uipc_objects:
            return self._uipc_objects[key]
        return super().__getitem__(key)

    def _add_entities_from_cfg(self):
        """Delegate standard entities to InteractiveScene, handling UipcObjectCfg separately."""
        saved_uipc_cfgs: dict[str, UipcObjectCfg] = {}
        for asset_name, asset_cfg in list(self.cfg.__dict__.items()):
            if isinstance(asset_cfg, UipcObjectCfg):
                saved_uipc_cfgs[asset_name] = asset_cfg
                setattr(self.cfg, asset_name, None)

        try:
            super()._add_entities_from_cfg()
        finally:
            for asset_name, asset_cfg in saved_uipc_cfgs.items():
                setattr(self.cfg, asset_name, asset_cfg)

        for asset_name, asset_cfg in saved_uipc_cfgs.items():
            if hasattr(asset_cfg, "prim_path"):
                asset_cfg.prim_path = asset_cfg.prim_path.format(ENV_REGEX_NS=self.env_regex_ns)
            self._uipc_objects[asset_name] = asset_cfg.class_type(asset_cfg)
