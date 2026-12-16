# AKM aim-down-sights prototype

The original `scripts/player.gd` already loads the AKM FBX. Attach `scripts/gun_ads.gd` as a child of the Player node to enable right-click aiming. This add-on does not replace the model, shooting or reload systems.

The sight offset is a starting guess and needs visual adjustment against the actual AKM mesh. `sight_offset`, `aim_fov` and `aim_speed` are exported for tuning. The add-on should process after the Player's own `_process` method. This change has not been tested in Godot.
